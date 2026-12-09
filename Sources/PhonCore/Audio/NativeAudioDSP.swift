import Darwin

/// Control-thread settings with no reference storage or copy-on-write buffers.
public struct NativeDSPParameters: Equatable, Sendable {
    public let effectsEnabled: Bool
    public let preampDB: Double
    public let layer1Count: Int
    public let layer1Revision: UInt64
    public let stereoWidth: Double
    public let loudnessGainDB: Double
    public let usesSmartPreset: Bool

    let layer1Filters: Twelve<ParametricFilter>
    let layer2Gains: Ten<Double>
    let layer2TimeConstant: Double

    public init(config: AudioConfiguration, headphone: HeadphoneProfile?, adaptiveBands: [Double],
                extraStereoWidth: Double, loudnessGainDB: Double, layer1Revision: UInt64,
                smartPreset: StylePresetID? = nil) {
        let profile = config.layer1Enabled ? headphone : nil
        let usesSmartPreset = config.layer2Mode == .smart
        let activeSmartPreset = usesSmartPreset ? (smartPreset ?? .flat) : nil
        let bands: [Double] = switch config.layer2Mode {
        case .smart: activeSmartPreset?.preset.gains ?? AudioConfiguration.flatBands
        case .preset(let id): id.preset.gains
        case .custom: config.customBands
        }
        let presetWidthOffset = activeSmartPreset.map { $0.preset.stereoWidth - 1.0 } ?? 0
        var filters = Twelve(repeating: ParametricFilter(type: .peaking, frequency: 1000, gain: 0, q: 1))
        let count = min(profile?.filters.count ?? 0, 12)
        if let profile {
            for index in 0..<count { filters[index] = profile.filters[index] }
        }
        let layer2Headroom = Self.layer2HeadroomDB(for: bands)
        self.init(effectsEnabled: config.masterEnabled && !config.bypassCompare,
                  preampDB: audioClamp((profile?.preampDB ?? 0) + layer2Headroom, -120, 24),
                  layer1Count: count, layer1Filters: filters, layer1Revision: layer1Revision,
                  layer2Gains: Ten { audioClamp($0 < bands.count ? bands[$0] : 0, -12, 12) },
                  layer2TimeConstant: config.layer2Mode == .custom ? 0.025 : 0.060,
                  stereoWidth: audioClamp(config.stereoWidth + presetWidthOffset + extraStereoWidth, 0.6, 1.5, fallback: 1),
                  loudnessGainDB: config.loudnessEnabled ? audioClamp(loudnessGainDB, -4, 4) : 0,
                  usesSmartPreset: usesSmartPreset)
    }

    /// Protective headroom for Stage 2 positive EQ boosts above +2.5 dB so presets stay full
    /// without slamming the output limiter and squashing dynamics.
    public static func layer2HeadroomDB(for gains: [Double]) -> Double {
        guard gains.contains(where: { $0 > 0 }) else { return 0 }
        let filters = zip(StylePreset.frequencies, gains).map {
            ParametricFilter(type: .peaking, frequency: $0.0, gain: audioClamp($0.1, -12, 12), q: StylePreset.q)
        }
        let peak = BiquadMath.combinedResponseDB(filters: filters, frequencies: StylePreset.frequencies).max() ?? 0
        guard peak > 2.5 else { return 0 }
        return -min(6.0, (peak - 2.5) * 0.55)
    }

    private init(effectsEnabled: Bool, preampDB: Double, layer1Count: Int,
                 layer1Filters: Twelve<ParametricFilter>, layer1Revision: UInt64, layer2Gains: Ten<Double>,
                 layer2TimeConstant: Double, stereoWidth: Double, loudnessGainDB: Double,
                 usesSmartPreset: Bool) {
        self.effectsEnabled = effectsEnabled
        self.preampDB = preampDB
        self.layer1Count = layer1Count
        self.layer1Filters = layer1Filters
        self.layer1Revision = layer1Revision
        self.layer2Gains = layer2Gains
        self.layer2TimeConstant = layer2TimeConstant
        self.stereoWidth = stereoWidth
        self.loudnessGainDB = loudnessGainDB
        self.usesSmartPreset = usesSmartPreset
    }

    /// Apply an analysis frame using only its inline values.
    public func applying(_ analysis: AnalysisOutput) -> Self {
        let applyAdaptive = analysis.isSmart && !usesSmartPreset
        return Self(effectsEnabled: effectsEnabled, preampDB: preampDB, layer1Count: layer1Count,
                    layer1Filters: layer1Filters, layer1Revision: layer1Revision,
                    layer2Gains: applyAdaptive ? analysis.bands : layer2Gains,
                    layer2TimeConstant: layer2TimeConstant,
                    stereoWidth: audioClamp(stereoWidth + (applyAdaptive ? analysis.extraStereoWidth : 0),
                                            0.6, 1.5, fallback: 1),
                    loudnessGainDB: analysis.loudnessGainDB,
                    usesSmartPreset: usesSmartPreset)
    }
}

public struct NativeAudioDSP {
    private var parameters: NativeDSPParameters
    public private(set) var sampleRate: Double
    public private(set) var minGainReductionDB = 0.0
    public var headroomClipped: Bool { minGainReductionDB < -0.75 }

    private let frequencies: Ten<Double>
    private var activeBank = CalibrationBank()
    private var fadingOutBank = CalibrationBank()
    private var activeRevision: UInt64 = 0
    private var fadeFrames = 0
    private var fadeLength = 1

    private var graphic = Ten(repeating: GraphicBand())
    private var graphicGains = Ten(repeating: 0.0)
    private var framesUntilEQUpdate = 0
    private var graphicStep = 0.0
    private var preampStep = 0.0
    private var width = 1.0
    private var widthStep = 0.0
    private var loudness = 1.0
    private var loudnessTarget = 1.0
    private var loudnessStep = 0.0
    private var wetMix = 0.0
    private var wetStep = 0.0
    private var envelope = 0.0
    private var attack = 0.0
    private var release = 0.0

    public init(sampleRate: Double = 48000, parameters: NativeDSPParameters) {
        self.parameters = parameters
        self.sampleRate = Self.validRate(sampleRate)
        frequencies = Ten { StylePreset.frequencies[$0] }
        setSampleRate(sampleRate)
    }

    public mutating func setParameters(_ parameters: NativeDSPParameters) {
        if self.parameters.layer2TimeConstant != parameters.layer2TimeConstant {
            graphicStep = Self.smoothing(frames: 32, rate: sampleRate, tau: parameters.layer2TimeConstant)
        }
        if self.parameters.loudnessGainDB != parameters.loudnessGainDB {
            loudnessTarget = pow(10, parameters.loudnessGainDB / 20)
        }
        if self.parameters.preampDB != parameters.preampDB {
            activeBank.setPreampDB(parameters.preampDB)
        }
        self.parameters = parameters
        beginCalibrationFadeIfNeeded()
    }

    public mutating func setSampleRate(_ sampleRate: Double) {
        self.sampleRate = Self.validRate(sampleRate)
        let rate = self.sampleRate
        preampStep = Self.smoothing(rate: rate, tau: 0.020)
        widthStep = Self.smoothing(rate: rate, tau: 0.025)
        loudnessStep = Self.smoothing(rate: rate, tau: 0.100)
        graphicStep = Self.smoothing(frames: 32, rate: rate, tau: parameters.layer2TimeConstant)
        wetStep = 1 / (rate * 0.020).rounded(.up)
        fadeLength = Int((rate * 0.040).rounded(.up))
        attack = Self.smoothing(rate: rate, tau: 0.001)
        release = Self.smoothing(rate: rate, tau: 0.080)
        resetStates()
    }

    public mutating func resetStates() {
        activeBank = CalibrationBank(parameters, sampleRate: sampleRate)
        fadingOutBank = CalibrationBank()
        activeRevision = parameters.layer1Revision
        fadeFrames = 0

        graphic = Ten(repeating: GraphicBand())
        for index in 0..<10 {
            let gain = parameters.layer2Gains[index]
            graphicGains[index] = gain
            graphic[index].setCoefficients(graphicCoefficients(index, gain: gain))
        }
        framesUntilEQUpdate = 0
        width = parameters.stereoWidth
        loudnessTarget = pow(10, parameters.loudnessGainDB / 20)
        loudness = loudnessTarget
        wetMix = parameters.effectsEnabled ? 1 : 0
        envelope = 0
        minGainReductionDB = 0
    }

    @discardableResult
    public mutating func takeMinGainReductionDB() -> Double {
        let reduction = minGainReductionDB
        minGainReductionDB = 0
        return reduction
    }

    public mutating func processFrame(left: Double, right: Double) -> (Double, Double) {
        let dry = (finiteSample(left), finiteSample(right))
        if parameters.effectsEnabled {
            wetMix = min(1, wetMix + wetStep)
            if 1 - wetMix < 1e-12 { wetMix = 1 }
        } else {
            wetMix = max(0, wetMix - wetStep)
            if wetMix < 1e-12 { wetMix = 0 }
        }

        var wet = activeBank.process(dry, preampStep: preampStep)
        if fadeFrames > 0 {
            let old = fadingOutBank.process(dry, preampStep: preampStep)
            let progress = Double(fadeLength - fadeFrames) / Double(fadeLength)
            let blend = progress * progress * (3 - 2 * progress)
            wet = (old.0 + (wet.0 - old.0) * blend, old.1 + (wet.1 - old.1) * blend)
            fadeFrames -= 1
            if fadeFrames == 0 { beginCalibrationFadeIfNeeded() }
        }

        if framesUntilEQUpdate == 0 {
            updateGraphicEQ()
            framesUntilEQUpdate = 32
        }
        framesUntilEQUpdate -= 1
        for index in 0..<10 {
            wet = graphic.withElement(at: index) { $0.process(wet) }
        }

        width += (parameters.stereoWidth - width) * widthStep
        let mid = 0.5 * (wet.0 + wet.1)
        let side = 0.5 * (wet.0 - wet.1) * width
        loudness += (loudnessTarget - loudness) * loudnessStep
        wet = limit(finiteSample((mid + side) * loudness), finiteSample((mid - side) * loudness))

        if wetMix == 0 { return dry }
        return (finiteSample(dry.0 * (1 - wetMix) + wet.0 * wetMix),
                finiteSample(dry.1 * (1 - wetMix) + wet.1 * wetMix))
    }

    private mutating func beginCalibrationFadeIfNeeded() {
        // Coalesce rapid edits while both banks are audible.
        guard fadeFrames == 0, activeRevision != parameters.layer1Revision else { return }
        fadingOutBank = activeBank
        activeBank = CalibrationBank(parameters, sampleRate: sampleRate, initialGain: activeBank.preampLinear)
        activeRevision = parameters.layer1Revision
        fadeFrames = fadeLength
    }

    private mutating func updateGraphicEQ() {
        for index in 0..<10 {
            let gain = graphicGains[index]
            let target = parameters.layer2Gains[index]
            guard gain != target else { continue }
            let next = abs(target - gain) < 1e-4 ? target : gain + (target - gain) * graphicStep
            graphicGains[index] = next
            graphic[index].setCoefficients(graphicCoefficients(index, gain: next), over: 32)
        }
    }

    private func graphicCoefficients(_ index: Int, gain: Double) -> BiquadCoefficients {
        BiquadCoefficients(filter: ParametricFilter(type: .peaking, frequency: frequencies[index],
                                                   gain: gain, q: StylePreset.q), sampleRate: sampleRate)
    }

    private mutating func limit(_ left: Double, _ right: Double) -> (Double, Double) {
        let peak = max(abs(left), abs(right))
        envelope += (peak - envelope) * (peak > envelope ? attack : release)
        if envelope < 1e-30 { envelope = 0 }
        let threshold = 0.8912509381337456
        var gain = 1.0
        if envelope > threshold {
            let aboveDB = 20 * log10(envelope / threshold)
            let knee = 6.0
            let compression = aboveDB < knee ? aboveDB * aboveDB / (2 * knee) : aboveDB - knee / 2
            gain = pow(10, -0.95 * compression / 20)
        }
        // Catch peaks that outrun the envelope and keep the stereo image linked.
        let compressedPeak = peak * gain
        if compressedPeak > threshold {
            let room = 0.995 - threshold
            let excess = compressedPeak - threshold
            gain = (threshold + room * (excess / (room + excess))) / peak
        }
        if wetMix > 0, gain < 1 {
            minGainReductionDB = min(minGainReductionDB, 20 * log10(1 - wetMix + wetMix * gain))
        }
        return (left * gain, right * gain)
    }

    private static func validRate(_ rate: Double) -> Double {
        rate.isFinite && (1000...1_000_000).contains(rate) ? rate : 48000
    }

    private static func smoothing(frames: Double = 1, rate: Double, tau: Double) -> Double {
        -expm1(-frames / (rate * tau))
    }
}

private struct CalibrationBank {
    var preampLinear = 1.0
    private var targetGain = 1.0
    private var count = 0
    private var filters = Twelve(repeating: StereoBiquad())

    init() {}

    init(_ parameters: NativeDSPParameters, sampleRate: Double, initialGain: Double? = nil) {
        count = parameters.layer1Count
        targetGain = pow(10, parameters.preampDB / 20)
        preampLinear = initialGain ?? targetGain
        for index in 0..<count {
            filters[index].coefficients = BiquadCoefficients(filter: parameters.layer1Filters[index],
                                                              sampleRate: sampleRate)
        }
    }

    mutating func setPreampDB(_ preampDB: Double) {
        targetGain = pow(10, preampDB / 20)
    }

    mutating func process(_ frame: (Double, Double), preampStep: Double) -> (Double, Double) {
        preampLinear += (targetGain - preampLinear) * preampStep
        var result = (frame.0 * preampLinear, frame.1 * preampLinear)
        for index in 0..<count {
            result = filters.withElement(at: index) { $0.process(result) }
        }
        return result
    }
}

private struct GraphicBand {
    private var filter = StereoBiquad()
    private var target = BiquadCoefficients.identity
    private var framesRemaining = 0

    mutating func setCoefficients(_ coefficients: BiquadCoefficients, over frames: Int = 0) {
        target = coefficients
        framesRemaining = frames
        if frames == 0 { filter.coefficients = coefficients }
    }

    mutating func process(_ frame: (Double, Double)) -> (Double, Double) {
        if framesRemaining > 0 {
            if framesRemaining == 1 {
                // Clear obsolete delay state when the band returns to unity.
                if target == .identity { filter = StereoBiquad() }
                filter.coefficients = target
            } else {
                filter.coefficients = filter.coefficients.interpolated(toward: target,
                                                                       fraction: 1 / Double(framesRemaining))
            }
            framesRemaining -= 1
        }
        return filter.process(frame)
    }
}

private struct StereoBiquad {
    var coefficients = BiquadCoefficients.identity
    private var left = BiquadDelay()
    private var right = BiquadDelay()

    mutating func process(_ frame: (Double, Double)) -> (Double, Double) {
        if coefficients == .identity { return frame }
        return (left.process(frame.0, coefficients), right.process(frame.1, coefficients))
    }
}

private struct BiquadDelay {
    private var z1 = 0.0
    private var z2 = 0.0

    mutating func process(_ input: Double, _ c: BiquadCoefficients) -> Double {
        let output = c.b0 * input + z1
        z1 = cleanDelay(c.b1 * input - c.a1 * output + z2)
        z2 = cleanDelay(c.b2 * input - c.a2 * output)
        return finiteSample(output)
    }

    private func cleanDelay(_ value: Double) -> Double {
        // Avoid denormals after a sustained silence.
        value.isFinite && abs(value) >= 1e-30 ? value : 0
    }
}

@inline(__always)
func finiteSample(_ value: Double) -> Double {
    value.isFinite ? value : 0
}

func audioClamp(_ value: Double, _ lower: Double, _ upper: Double, fallback: Double = 0) -> Double {
    value.isNaN ? fallback : min(upper, max(lower, value))
}


// Homogeneous tuples keep every element inline. Indexed access is scoped to
// the tuple's storage and the mutable accessor yields the actual element.
struct Ten<T: Sendable>: Sendable {
    private var storage: (T, T, T, T, T, T, T, T, T, T)

    init(repeating value: T) {
        storage = (value, value, value, value, value, value, value, value, value, value)
    }

    init(_ v0: T, _ v1: T, _ v2: T, _ v3: T, _ v4: T, _ v5: T, _ v6: T, _ v7: T, _ v8: T, _ v9: T) {
        storage = (v0, v1, v2, v3, v4, v5, v6, v7, v8, v9)
    }

    init(_ element: (Int) -> T) {
        storage = (element(0), element(1), element(2), element(3), element(4), element(5), element(6), element(7), element(8), element(9))
    }

    mutating func withElement<Result>(at index: Int, _ body: (inout T) -> Result) -> Result {
        withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: T.self, capacity: 10) { body(&$0[index]) }
        }
    }

    subscript(index: Int) -> T {
        get {
            withUnsafePointer(to: storage) {
                $0.withMemoryRebound(to: T.self, capacity: 10) { $0[index] }
            }
        }
        set {
            withUnsafeMutablePointer(to: &storage) {
                $0.withMemoryRebound(to: T.self, capacity: 10) { $0[index] = newValue }
            }
        }
    }
}

extension Ten: Equatable where T: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        for index in 0..<10 where lhs[index] != rhs[index] { return false }
        return true
    }
}
struct Twelve<T: Sendable>: Sendable {
    private var storage: (T, T, T, T, T, T, T, T, T, T, T, T)

    init(repeating value: T) {
        storage = (value, value, value, value, value, value, value, value, value, value, value, value)
    }

    mutating func withElement<Result>(at index: Int, _ body: (inout T) -> Result) -> Result {
        withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: T.self, capacity: 12) { body(&$0[index]) }
        }
    }

    subscript(index: Int) -> T {
        get {
            withUnsafePointer(to: storage) {
                $0.withMemoryRebound(to: T.self, capacity: 12) { $0[index] }
            }
        }
        set {
            withUnsafeMutablePointer(to: &storage) {
                $0.withMemoryRebound(to: T.self, capacity: 12) { $0[index] = newValue }
            }
        }
    }
}

extension Twelve: Equatable where T: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        for index in 0..<12 where lhs[index] != rhs[index] { return false }
        return true
    }
}
