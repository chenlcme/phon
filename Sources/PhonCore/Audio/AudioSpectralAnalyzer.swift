import Accelerate
import Foundation

/// Inline analysis frame. Array-backed UI models are materialized only by consumers.
public struct AnalysisOutput: Sendable {
    fileprivate let spectrum: SIMD32<Double>
    fileprivate let vibe: SoundVibe
    fileprivate let headroomClipped: Bool
    let bands: Ten<Double>
    let isSmart: Bool
    public let loudnessGainDB: Double
    public let extraStereoWidth: Double

    public var adaptiveBands: [Double] { (0..<10).map { bands[$0] } }

    public var telemetry: AudioTelemetry {
        var frame = AudioTelemetry()
        frame.spectrum = (0..<32).map { spectrum[$0] }
        frame.adaptiveBands = adaptiveBands
        frame.vibeKey = vibe.rawValue
        frame.loudnessDeltaDB = loudnessGainDB
        frame.headroomClipped = headroomClipped
        return frame
    }
}

/// Confine an instance to one analysis queue. FFT setup, windows, and scratch
/// storage are created once, and analyze returns an inline frame.
public final class AudioSpectralAnalyzer {
    public static let fftSize = 2048
    private static let bins = fftSize / 2
    private static let logSize: vDSP_Length = 11
    private static let edges = SIMD8<Double>(20, 80, 250, 800, 4000, 16000, 0, 0)
    private static let weights = SIMD8<Double>(0.32, 0.83, 1, 1.35, 2.35, 0, 0, 0)
    private static let targetTilt = SIMD8<Double>(3, 3, 0, -4, -12, 0, 0, 0)
    private static let bandGroups = Ten(0, 0, 1, 2, 2, 3, 3, 4, 4, 4)

    private let setup: FFTSetup
    private let window: UnsafeMutablePointer<Float>
    private let real: UnsafeMutablePointer<Float>
    private let imaginary: UnsafeMutablePointer<Float>
    private let powers: UnsafeMutablePointer<Float>

    private var analysisRate = 0.0
    private var dryEdges = SIMD8<Int32>.zero
    private var spectrumStarts = SIMD32<Int32>.zero
    private var spectrumEnds = SIMD32<Int32>.zero
    private var spectrum = SIMD32<Double>.zero
    private var fast = SIMD8<Double>.zero
    private var slow = SIMD8<Double>.zero
    private var hasBands = false
    private var remixRemaining = 0.0
    private var vibe = SoundVibe.balanced
    private var correction = Ten(repeating: 0.0)
    private var loudnessDB = 0.0

    public init() {
        guard let setup = vDSP_create_fftsetup(Self.logSize, FFTRadix(kFFTRadix2)) else {
            preconditionFailure("Cannot create the Audio Studio FFT setup")
        }
        self.setup = setup
        window = .allocate(capacity: Self.fftSize)
        real = .allocate(capacity: Self.bins)
        imaginary = .allocate(capacity: Self.bins)
        powers = .allocate(capacity: Self.bins)
        window.initialize(repeating: 0, count: Self.fftSize)
        real.initialize(repeating: 0, count: Self.bins)
        imaginary.initialize(repeating: 0, count: Self.bins)
        powers.initialize(repeating: 0, count: Self.bins)
        vDSP_hann_window(window, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_DENORM))
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
        window.deallocate()
        real.deallocate()
        imaginary.deallocate()
        powers.deallocate()
    }

    public func notifyTrackChanged() { remixRemaining = 1.5 }

    public func reset() {
        spectrum = .zero
        fast = .zero
        slow = .zero
        hasBands = false
        remixRemaining = 0
        vibe = .balanced
        correction = Ten(repeating: 0)
        loudnessDB = 0
    }

    public func analyze(drySamples: UnsafeBufferPointer<Float>, wetSamples: UnsafeBufferPointer<Float>,
                        sampleRate: Double, dt: Double, config: AudioConfiguration, headroomClipped: Bool,
                        isPlaying: Bool, includeSpectrum: Bool = true) -> AnalysisOutput {
        let elapsed = audioClamp(dt, 0, 0.2)
        let smart = config.layer2Mode == .smart
        let effectsEnabled = config.masterEnabled && !config.bypassCompare
        if sampleRate.isFinite, (1000...1_000_000).contains(sampleRate), isPlaying {
            if analysisRate != sampleRate { configureBins(sampleRate) }
            if effectsEnabled && (smart || config.loudnessEnabled) {
                analyzeDry(drySamples, dt: elapsed, smart: smart, loudnessEnabled: config.loudnessEnabled)
            }
            if includeSpectrum { analyzeWet(wetSamples) }
        }
        remixRemaining = max(0, remixRemaining - elapsed)
        return currentOutput(config: config, includeSpectrum: includeSpectrum && isPlaying,
                             headroomClipped: isPlaying && headroomClipped)
    }

    public func currentOutput(config: AudioConfiguration, includeSpectrum: Bool,
                              headroomClipped: Bool = false) -> AnalysisOutput {
        if !config.loudnessEnabled { loudnessDB = 0 }
        if !includeSpectrum { spectrum = .zero }
        let smart = config.layer2Mode == .smart
        let intensity = config.smartIntensity.scaleFactor
        let width = smart && vibe == .electronicBass ? 0.12 * intensity : 0
        return AnalysisOutput(spectrum: spectrum, vibe: smart ? vibe : .balanced,
                              headroomClipped: headroomClipped,
                              bands: Ten { smart ? audioClamp(correction[$0] * intensity, -3.5, 4.5) : 0 },
                              isSmart: smart, loudnessGainDB: loudnessDB, extraStereoWidth: width)
    }

    private func configureBins(_ sampleRate: Double) {
        analysisRate = sampleRate
        let step = sampleRate / Double(Self.fftSize)
        for index in 0..<6 {
            dryEdges[index] = Int32(min(Self.bins, max(1, Int(ceil(Self.edges[index] / step)))))
        }
        let ratio = min(20000, sampleRate / 2) / 20
        for index in 0..<32 {
            let start = max(1, Int(floor(20 * pow(ratio, Double(index) / 32) / step)))
            let end = Int(ceil(20 * pow(ratio, Double(index + 1) / 32) / step))
            spectrumStarts[index] = Int32(min(Self.bins - 1, start))
            spectrumEnds[index] = Int32(min(Self.bins, max(start + 1, end)))
        }
    }

    private func transform(_ samples: UnsafeBufferPointer<Float>) {
        for index in 0..<Self.bins {
            let even = 2 * index
            real[index] = (samples[even].isFinite ? samples[even] : 0) * window[even]
            imaginary[index] = (samples[even + 1].isFinite ? samples[even + 1] : 0) * window[even + 1]
        }
        var split = DSPSplitComplex(realp: real, imagp: imaginary)
        vDSP_fft_zrip(setup, &split, 1, Self.logSize, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, powers, 1, vDSP_Length(Self.bins))
        // Element zero contains packed DC and Nyquist. Neither is used.
        var scale = 1 / Float(Self.fftSize * Self.fftSize)
        vDSP_vsmul(powers, 1, &scale, powers, 1, vDSP_Length(Self.bins))
    }

    private func analyzeDry(_ samples: UnsafeBufferPointer<Float>, dt: Double,
                            smart: Bool, loudnessEnabled: Bool) {
        guard samples.count == Self.fftSize else { return }
        var squareSum = 0.0
        var peak = 0.0
        for sample in samples {
            let value = finiteSample(Double(sample))
            squareSum += value * value
            peak = max(peak, abs(value))
        }
        let rmsDB = 10 * log10(squareSum / Double(Self.fftSize))
        guard rmsDB >= -52 else { return }

        transform(samples)
        var total = 0.0
        var weighted = 0.0
        var bandDB = SIMD8<Double>.zero
        for index in 0..<5 {
            var power = 0.0
            for bin in Int(dryEdges[index])..<Int(dryEdges[index + 1]) {
                power += finiteSample(Double(powers[bin]))
            }
            bandDB[index] = 10 * log10(max(1e-10, power))
            total += power
            weighted += power * Self.weights[index]
        }

        if loudnessEnabled && total > 0 {
            // Target -14 dBFS to match YouTube Music's loudness normalization so normal tracks
            // are not attenuated by -4 dB while quieter tracks still get lifted cleanly.
            let target = audioClamp(-14 - (rmsDB + 10 * log10(weighted / total)), -4, 4)
            loudnessDB += (target - loudnessDB) * -expm1(-dt / 3)
        }

        guard smart else { return }
        if hasBands {
            fast += (bandDB - fast) * -expm1(-dt / 0.8)
            slow += (bandDB - slow) * -expm1(-dt / (remixRemaining > 0 ? 0.50 : 4.0))
        } else {
            fast = bandDB
            slow = bandDB
            hasBands = true
        }

        vibe = SoundVibe.classify(slow, crest: 20 * log10(peak) - rmsDB, pulse: abs(fast[0] - slow[0]))
        let average = slow.sum() / 5
        let curve = vibe.curve
        for index in 0..<10 {
            let group = Self.bandGroups[index]
            correction[index] = audioClamp((Self.targetTilt[group] - (slow[group] - average)) * 0.16, -2.8, 3)
                + curve[index]
        }
    }

    private func analyzeWet(_ samples: UnsafeBufferPointer<Float>) {
        guard samples.count == Self.fftSize else { return }
        transform(samples)
        for index in 0..<32 {
            var peak = 0.0
            for bin in Int(spectrumStarts[index])..<Int(spectrumEnds[index]) {
                peak = max(peak, finiteSample(Double(powers[bin])))
            }
            let target = audioClamp((10 * log10(peak) + 82) / 62, 0, 1)
            let level = spectrum[index]
            spectrum[index] += (target - level) * (target > level ? 0.72 : 0.35)
        }
    }
}

fileprivate enum SoundVibe: String, Sendable {
    case balanced
    case popVocal = "pop_vocal"
    case electronicBass = "electronic_bass"
    case acousticJazz = "acoustic_jazz"
    case rockDense = "rock_dense"

    private static let balancedCurve = Ten(repeating: 0.0)
    private static let vocalCurve = Ten(0, 0, 0, -0.7, -0.3, 0.2, 1, 0.8, 0.5, 0.3)
    private static let bassCurve = Ten(0.3, 0.8, 0, -0.8, -0.4, 0, 0, 0.2, 0.3, 0)
    private static let jazzCurve = Ten(0, 0.1, 0.3, 0, 0, 0.3, 0.5, 0, 0.6, 0.7)
    private static let rockCurve = Ten(0, 0.2, 0.3, -0.2, 0, 0, -0.3, -1.5, -0.6, 0)

    var curve: Ten<Double> {
        switch self {
        case .balanced: Self.balancedCurve
        case .popVocal: Self.vocalCurve
        case .electronicBass: Self.bassCurve
        case .acousticJazz: Self.jazzCurve
        case .rockDense: Self.rockCurve
        }
    }

    static func classify(_ bands: SIMD8<Double>, crest: Double, pulse: Double) -> Self {
        let (sub, bass, lowMid, presence, air) = (bands[0], bands[1], bands[2], bands[3], bands[4])
        if sub > lowMid + 5 && (pulse > 1.4 || crest > 10) { return .electronicBass }
        if crest < 9 && presence > lowMid - 8 && air > presence - 14 { return .rockDense }
        if presence > bass - 5 && sub < bass + 2 { return .popVocal }
        if crest > 12 && lowMid > sub + 1 && air > presence - 23 { return .acousticJazz }
        return .balanced
    }
}
