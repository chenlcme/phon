import Foundation
import PhonCore
import Testing

@Suite("Native Audio Studio DSP")
struct NativeAudioDSPTests {
    private let rate = 48000.0

    @Test("The chart and stereo impulse processing use the same normalized biquads", arguments: [
        ParametricFilterType.peaking, .lowShelf, .highShelf
    ])
    func impulse(type: ParametricFilterType) {
        let filter = ParametricFilter(type: type, frequency: 1200, gain: 6, q: 1.41)
        let c = BiquadCoefficients(filter: filter, sampleRate: rate)
        var dsp = NativeAudioDSP(sampleRate: rate, parameters: settings(profile: profile([filter])))
        let first = dsp.processFrame(left: 0.01, right: 0)
        let second = dsp.processFrame(left: 0, right: 0)
        #expect(abs(first.0 - 0.01 * c.b0) < 1e-14)
        #expect(abs(second.0 - 0.01 * (c.b1 - c.a1 * c.b0)) < 1e-14)
        #expect(first.1 == 0)
        #expect(second.1 == 0)
        #expect(BiquadCoefficients(filter: .init(type: type, frequency: 1200, gain: 0, q: 1),
                                   sampleRate: rate) == .identity)

        dsp.resetStates()
        let actual = sineGain(&dsp, frequency: 1200)
        #expect(abs(actual - BiquadMath.magnitudeDB(filter: filter, at: 1200, sampleRate: rate)) < 0.01)
    }

    @Test("Hip-Hop and Vocal presets match the graphic EQ response with protective headroom", arguments: [
        StylePresetID.hipHop, .vocal
    ])
    func preset(id: StylePresetID) {
        var config = flatConfig()
        config.layer2Mode = .preset(id)
        let params = settings(config)
        var dsp = NativeAudioDSP(parameters: params)
        let filters = zip(StylePreset.frequencies, id.preset.gains).map {
            ParametricFilter(type: .peaking, frequency: $0.0, gain: $0.1, q: StylePreset.q)
        }
        for frequency in id == .hipHop ? [32.0, 64] : [2000.0, 4000] {
            dsp.resetStates()
            let actual = sineGain(&dsp, frequency: frequency)
            let expected = BiquadMath.combinedResponseDB(filters: filters, frequencies: [frequency])[0] + params.preampDB
            #expect(abs(actual - expected) < 0.01)
        }
    }

    @Test("Switching style presets smoothly converges to the new target curve and headroom")
    func switchPresets() {
        var config = flatConfig()
        var dsp = NativeAudioDSP(parameters: settings(config))
        #expect(abs(sineGain(&dsp, frequency: 64)) < 0.01)

        config.layer2Mode = .preset(.hipHop)
        let hipHopParams = settings(config)
        dsp.setParameters(hipHopParams)
        for _ in 0..<24000 { _ = dsp.processFrame(left: 0, right: 0) }
        let bassFilters = zip(StylePreset.frequencies, StylePresetID.hipHop.preset.gains).map {
            ParametricFilter(type: .peaking, frequency: $0.0, gain: $0.1, q: StylePreset.q)
        }
        let bassExpected = BiquadMath.combinedResponseDB(filters: bassFilters, frequencies: [64])[0] + hipHopParams.preampDB
        #expect(abs(sineGain(&dsp, frequency: 64) - bassExpected) < 0.05)

        config.layer2Mode = .preset(.lateNight)
        let nightParams = settings(config)
        dsp.setParameters(nightParams)
        for _ in 0..<24000 { _ = dsp.processFrame(left: 0, right: 0) }
        let nightFilters = zip(StylePreset.frequencies, StylePresetID.lateNight.preset.gains).map {
            ParametricFilter(type: .peaking, frequency: $0.0, gain: $0.1, q: StylePreset.q)
        }
        let nightExpected = BiquadMath.combinedResponseDB(filters: nightFilters, frequencies: [64])[0] + nightParams.preampDB
        #expect(abs(sineGain(&dsp, frequency: 64) - nightExpected) < 0.05)
    }

    @Test("Loudness leveling targets -14 dBFS without attenuating normal streaming tracks")
    func loudnessTarget() {
        let analyzer = AudioSpectralAnalyzer()
        var config = flatConfig()
        config.loudnessEnabled = true
        // 1 kHz sine at amplitude 0.28 has RMS ≈ -14.1 dBFS, close to YouTube Music loudness.
        let streamingLevel = tone(1000, amplitude: 0.28)
        var result = analyze(analyzer, dry: streamingLevel, wet: streamingLevel, config: config)
        for _ in 0..<40 { result = analyze(analyzer, dry: streamingLevel, wet: streamingLevel, config: config) }
        #expect(abs(result.loudnessGainDB) < 1.5)
    }

    @Test("Bose QC45 calibration matches the chart after sample-rate changes")
    func headphoneProfile() throws {
        let sourceURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Phon/Resources/Audio/headphone_profiles.json")
        let library = try HeadphoneLibrary(builtInData: Data(contentsOf: sourceURL))
        let qc45 = try #require(library.builtInProfiles.first { $0.id == "bose-qc45" })
        let snapshot = settings(profile: qc45)
        #expect(snapshot.layer1Count == qc45.filters.count)
        var dsp = NativeAudioDSP(parameters: snapshot)
        for sampleRate in [44100.0, 48000, 96000] {
            dsp.setSampleRate(sampleRate)
            #expect(dsp.sampleRate == sampleRate)
            for frequency in [64.0, 1000, 8000] {
                dsp.resetStates()
                let actual = sineGain(&dsp, frequency: frequency)
                let response = BiquadMath.combinedResponseDB(filters: qc45.filters, frequencies: [frequency],
                                                              sampleRate: sampleRate)[0]
                #expect(abs(actual - (response + qc45.preampDB)) < 0.02)
            }
        }
    }

    @Test("Stereo width scales the side while preserving the mid", arguments: [0.6, 1.0, 1.5])
    func width(factor: Double) {
        var config = flatConfig()
        config.stereoWidth = factor
        var dsp = NativeAudioDSP(parameters: settings(config))
        let (left, right) = dsp.processFrame(left: 0.2, right: 0)
        #expect(abs((left + right) - 0.2) < 1e-12)
        #expect(abs((left - right) - 0.2 * factor) < 1e-12)
        let correlated = dsp.processFrame(left: 0.2, right: 0.2)
        #expect(correlated.0 == 0.2)
        #expect(correlated.1 == 0.2)
    }

    @Test("Linked limiting holds hot audio below 0.995 and resets its peak meter")
    func limiter() {
        var config = flatConfig()
        config.layer2Mode = .custom
        config.customBands[5] = 12
        var dsp = NativeAudioDSP(parameters: settings(config))
        var peak = 0.0
        var stereoError = 0.0
        for index in 0..<12000 {
            let sample = sin(2 * .pi * 1000 * Double(index) / rate)
            let (left, right) = dsp.processFrame(left: sample, right: sample * 0.5)
            peak = max(peak, abs(left), abs(right))
            stereoError = max(stereoError, abs(right - 0.5 * left))
        }
        #expect(peak <= 0.995)
        #expect(peak > 0.85)
        #expect(stereoError < 1e-12)
        #expect(dsp.headroomClipped)
        #expect(dsp.takeMinGainReductionDB() < -0.75)
        #expect(!dsp.headroomClipped)
        #expect(dsp.takeMinGainReductionDB() == 0)
    }

    @Test("Non-finite input is equivalent to zero throughout the filter state")
    func sanitize() {
        let filter = ParametricFilter(type: .highShelf, frequency: 2500, gain: 7, q: 0.7)
        let snapshot = settings(profile: profile([filter]))
        var actual = NativeAudioDSP(parameters: snapshot)
        var reference = NativeAudioDSP(parameters: snapshot)
        let invalid = actual.processFrame(left: .nan, right: .infinity)
        #expect(invalid.0 == 0 && invalid.1 == 0)
        _ = reference.processFrame(left: 0, right: 0)
        for index in 0..<512 {
            let sample = sin(Double(index) * 0.3) * 0.12
            let output = actual.processFrame(left: sample, right: index == 24 ? -.infinity : -sample)
            let expected = reference.processFrame(left: sample, right: index == 24 ? 0 : -sample)
            #expect(output.0 == expected.0 && output.1 == expected.1)
        }
    }

    @Test("A/B fade reaches bit-exact dry playback in 20 ms")
    func bypass() {
        let calibration = profile([], preamp: 6)
        var config = flatConfig()
        var dsp = NativeAudioDSP(parameters: settings(config, profile: calibration))
        var previous = dsp.processFrame(left: 0.1, right: -0.1).0
        #expect(previous > 0.19)
        config.bypassCompare = true
        dsp.setParameters(settings(config, profile: calibration))
        var largestStep = 0.0
        for _ in 0..<960 {
            let next = dsp.processFrame(left: 0.1, right: -0.1).0
            largestStep = max(largestStep, abs(next - previous))
            previous = next
        }
        #expect(largestStep < 0.0002)
        #expect(previous.bitPattern == Double(0.1).bitPattern)
        let hotDry = dsp.processFrame(left: 1, right: -0.0)
        #expect(hotDry.0.bitPattern == Double(1).bitPattern)
        #expect(hotDry.1.bitPattern == (-0.0 as Double).bitPattern)
    }

    @Test("Profile changes crossfade from a peak to shelves and settle on the new curve")
    func changeCalibration() {
        let peak = ParametricFilter(type: .peaking, frequency: 240, gain: 5, q: 1.2)
        let low = ParametricFilter(type: .lowShelf, frequency: 500, gain: -4, q: 1)
        let high = ParametricFilter(type: .highShelf, frequency: 4300, gain: 6, q: 1)
        var dsp = NativeAudioDSP(parameters: settings(profile: profile([peak]), revision: 1))
        var oldBank = NativeAudioDSP(parameters: settings(profile: profile([peak]), revision: 1))
        var largestStep = 0.0
        var previous = 0.0
        for index in 0..<14000 {
            if index == 8000 { dsp.setParameters(settings(profile: profile([low, high]), revision: 2)) }
            let sample = 0.08 * sin(2 * .pi * 240 * Double(index) / rate)
            let output = dsp.processFrame(left: sample, right: sample)
            if index <= 8000 {
                let old = oldBank.processFrame(left: sample, right: sample)
                #expect(output.0 == old.0 && output.1 == old.1)
            } else {
                largestStep = max(largestStep, abs(output.0 - previous))
            }
            previous = output.0
        }
        #expect(largestStep > 0)
        #expect(largestStep < 0.006)
        let settled = sineGain(&dsp, frequency: 240)
        let expected = BiquadMath.combinedResponseDB(filters: [low, high], frequencies: [240])[0]
        #expect(abs(settled - expected) < 0.01)
    }

    @Test("Wet spectrum finds the tone independently of the dry signal")
    func spectrum() throws {
        let analyzer = AudioSpectralAnalyzer()
        let dry = tone(440, amplitude: 0.2)
        let wet = tone(1000, amplitude: 0.5)
        let output = analyze(analyzer, dry: dry, wet: wet, config: flatConfig())
        let bars = output.telemetry.spectrum
        let bar = try #require(bars.indices.max { bars[$0] < bars[$1] })
        let expected = Int(32 * log(1000.0 / 20) / log(20000.0 / 20))
        #expect(abs(bar - expected) <= 1)
        #expect(bars[bar] > 0.65)
        #expect(bars[4] < 0.02 && bars[29] < 0.02)
    }

    @Test("Smart Sound uses dry bands and loudness stays bounded")
    func adaptation() {
        let analyzer = AudioSpectralAnalyzer()
        var config = AudioConfiguration()
        config.smartIntensity = .vivid
        config.loudnessEnabled = true
        let bass = tone(55, amplitude: 0.20)
        let vocals = zip(tone(440, amplitude: 0.08), tone(1500, amplitude: 0.17)).map(+)
        let silent = tone(0, amplitude: 0)
        var first = analyze(analyzer, dry: bass, wet: silent, config: config)
        for _ in 0..<30 { first = analyze(analyzer, dry: bass, wet: silent, config: config) }
        analyzer.notifyTrackChanged()
        var result = first
        for signal in [vocals, silent] {
            for _ in 0..<15 { result = analyze(analyzer, dry: signal, wet: bass, config: config) }
            #expect(result.adaptiveBands.count == 10)
            #expect(result.adaptiveBands.allSatisfy { $0.isFinite && (-3.5...4.5).contains($0) })
            #expect(result.loudnessGainDB.isFinite && (-4...4).contains(result.loudnessGainDB))
        }
        #expect(result.adaptiveBands != first.adaptiveBands)
        #expect(result.loudnessGainDB != first.loudnessGainDB)

        config.loudnessEnabled = false
        let disabled = analyze(analyzer, dry: vocals, wet: bass, config: config)
        #expect(disabled.loudnessGainDB == 0)
        analyzer.reset()
        let reset = analyze(analyzer, dry: silent, wet: silent, config: config)
        #expect(reset.adaptiveBands == AudioConfiguration.flatBands)
        #expect(reset.telemetry.spectrum.allSatisfy { $0 == 0 })
    }

    private func flatConfig() -> AudioConfiguration {
        var config = AudioConfiguration()
        config.layer2Mode = .preset(.flat)
        return config
    }

    private func profile(_ filters: [ParametricFilter], preamp: Double = 0) -> HeadphoneProfile {
        HeadphoneProfile(id: "test", brand: "", model: "Test EQ", shortName: "Test EQ", targetCurve: "",
                         preampDB: preamp, filters: filters, isBuiltIn: false, matchKeywords: [])
    }

    private func settings(_ configuration: AudioConfiguration? = nil, profile: HeadphoneProfile? = nil,
                          revision: UInt64 = 0) -> NativeDSPParameters {
        var config = configuration ?? flatConfig()
        config.layer1Enabled = profile != nil
        return NativeDSPParameters(config: config, headphone: profile, adaptiveBands: [], extraStereoWidth: 0,
                                   loudnessGainDB: 0, layer1Revision: revision)
    }

    private func sineGain(_ dsp: inout NativeAudioDSP, frequency: Double) -> Double {
        let count = Int(dsp.sampleRate / 2)
        let step = 2 * Double.pi * frequency / dsp.sampleRate
        var dryPower = 0.0
        var wetPower = 0.0
        for index in 0..<(2 * count) {
            let sample = 0.03 * sin(Double(index) * step)
            let frame = dsp.processFrame(left: sample, right: sample)
            if index >= count {
                dryPower += sample * sample
                wetPower += frame.0 * frame.0
            }
        }
        return 10 * log10(wetPower / dryPower)
    }

    private func tone(_ frequency: Double, amplitude: Double) -> [Float] {
        (0..<AudioSpectralAnalyzer.fftSize).map { Float(amplitude * sin(2 * .pi * frequency * Double($0) / rate)) }
    }

    private func analyze(_ analyzer: AudioSpectralAnalyzer, dry: [Float], wet: [Float],
                         config: AudioConfiguration) -> AnalysisOutput {
        dry.withUnsafeBufferPointer { input in
            wet.withUnsafeBufferPointer { output in
                analyzer.analyze(drySamples: input, wetSamples: output, sampleRate: rate, dt: 0.1,
                                 config: config, headroomClipped: false, isPlaying: true)
            }
        }
    }
}
