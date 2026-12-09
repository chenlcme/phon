import Foundation
import PhonCore
import Testing

@Suite("Audio EQ frequency responses")
struct BiquadMathTests {
    @Test("Zero gain is unity for all filter types", arguments: [
        ParametricFilterType.peaking, .lowShelf, .highShelf,
    ])
    func unity(type: ParametricFilterType) {
        let filter = ParametricFilter(type: type, frequency: 860, gain: 0, q: 2)
        let frequencies = BiquadMath.logarithmicFrequencies(count: 32)
        #expect(frequencies.first == 20)
        #expect(frequencies.last == 20000)
        #expect(frequencies.allSatisfy { abs(BiquadMath.magnitudeDB(filter: filter, at: $0)) < 1e-8 })
    }

    @Test("A peaking filter reaches its specified gain at Fc", arguments: [-8.0, 6.0])
    func peakAtCenter(gain: Double) {
        let filter = ParametricFilter(type: .peaking, frequency: 3212, gain: gain, q: 3.8)
        #expect(abs(BiquadMath.magnitudeDB(filter: filter, at: 3212, sampleRate: 44100) - gain) < 1e-8)
    }

    @Test("Low shelf reaches its boost at low frequencies and unity at high frequencies")
    func lowShelf() {
        let filter = ParametricFilter(type: .lowShelf, frequency: 1000, gain: 8, q: 0.707)
        #expect(abs(BiquadMath.magnitudeDB(filter: filter, at: 20) - 8) < 0.001)
        #expect(abs(BiquadMath.magnitudeDB(filter: filter, at: 1000) - 4) < 1e-8)
        #expect(abs(BiquadMath.magnitudeDB(filter: filter, at: 20000)) < 0.001)
    }

    @Test("High shelf mirrors a low shelf with a fixed Web Audio slope")
    func highShelf() {
        let high = ParametricFilter(type: .highShelf, frequency: 1000, gain: 8, q: 3)
        let low = ParametricFilter(type: .lowShelf, frequency: 1000, gain: 8, q: 0.707)
        #expect(abs(BiquadMath.magnitudeDB(filter: high, at: 20)) < 0.001)
        #expect(abs(BiquadMath.magnitudeDB(filter: high, at: 20000) - 8) < 0.001)
        for frequency in [20.0, 500, 1000, 3500, 20000] {
            let total = BiquadMath.magnitudeDB(filter: high, at: frequency)
                + BiquadMath.magnitudeDB(filter: low, at: frequency)
            #expect(abs(total - 8) < 1e-8)
        }
    }

    @Test("Cascaded responses add in decibels")
    func additivity() {
        let filters = [
            ParametricFilter(type: .lowShelf, frequency: 105, gain: 4, q: 0.7),
            ParametricFilter(type: .peaking, frequency: 1000, gain: -3, q: 1),
            ParametricFilter(type: .highShelf, frequency: 8000, gain: 2, q: 0.7),
        ]
        let frequencies = [20.0, 100, 1000, 10000, 20000]
        let combined = BiquadMath.combinedResponseDB(filters: filters, frequencies: frequencies)
        #expect(combined.count == frequencies.count)
        for (frequency, gain) in zip(frequencies, combined) {
            let sum = filters.reduce(0) { $0 + BiquadMath.magnitudeDB(filter: $1, at: frequency) }
            #expect(abs(gain - sum) < 1e-8)
        }
        #expect(BiquadMath.combinedResponseDB(filters: [], frequencies: frequencies) == [0, 0, 0, 0, 0])
    }

    @Test("Filters at Nyquist reduce to a constant response")
    func nyquist() {
        let cases: [(ParametricFilterType, Double)] = [(.peaking, 0), (.highShelf, 0), (.lowShelf, 6)]
        for (type, expected) in cases {
            let filter = ParametricFilter(type: type, frequency: 16000, gain: 6, q: 1.41)
            for frequency in [20.0, 7900, 8000] {
                #expect(abs(BiquadMath.magnitudeDB(filter: filter, at: frequency, sampleRate: 16000) - expected) < 1e-8)
            }
        }
    }

    @Test("Device matching folds punctuation and case, prefers specific aliases, and merges imports")
    func deviceMatching() throws {
        let builtIn = [
            profile("bose-qc45", ["QC45", "QuietComfort 45"]),
            profile("airpods-pro-2", ["AirPods Pro"]),
            profile("airpods-pro-1", ["AirPods Pro 1"]),
            profile("sony-xm5", ["WH-1000XM5"]),
            profile("mbp-speakers", ["MacBook Pro Speakers"]),
        ]
        let custom = profile("custom-usb", ["My USB DAC"], builtIn: false)
        let library = try HeadphoneLibrary(builtInData: JSONEncoder().encode(builtIn), customProfiles: [custom])
        #expect(library.bestMatch(forDeviceName: "Chris’s Bose QC45")?.id == "bose-qc45")
        #expect(library.bestMatch(forDeviceName: "Bose QUIETCOMFORT-45")?.id == "bose-qc45")
        #expect(library.bestMatch(forDeviceName: "AirPods Pro")?.id == "airpods-pro-2")
        #expect(library.bestMatch(forDeviceName: "AirPods Pro 1")?.id == "airpods-pro-1")
        #expect(library.bestMatch(forDeviceName: "wh 1000xm5")?.id == "sony-xm5")
        #expect(library.bestMatch(forDeviceName: "MacBook Pro Speakers")?.id == "mbp-speakers")
        #expect(library.bestMatch(forDeviceName: "My USB DAC") == custom)
        #expect(library.bestMatch(forDeviceName: "External Speaker") == nil)
    }

    private func profile(_ id: String, _ keywords: [String], builtIn: Bool = true) -> HeadphoneProfile {
        .init(id: id, brand: "", model: id, shortName: id, targetCurve: "", preampDB: 0,
              filters: [], isBuiltIn: builtIn, matchKeywords: keywords)
    }
}
