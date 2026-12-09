import Foundation
import PhonCore
import Testing

@Suite("Track Genre Classifier & Smart Preset")
struct TrackGenreClassifierTests {
    @Test("Cleans video suffixes, featured artists, and Topic channels")
    func cleanMetadata() {
        #expect(TrackGenreClassifier.cleanTitle("Aurora (Official Music Video) [4K]") == "Aurora")
        #expect(TrackGenreClassifier.cleanTitle("晴天 (官方MV)") == "晴天")
        #expect(TrackGenreClassifier.cleanTitle("Stay (feat. Justin Bieber)") == "Stay")
        #expect(TrackGenreClassifier.cleanArtist("Coldplay - Topic") == "Coldplay")
        #expect(TrackGenreClassifier.cleanArtist("Jay Chou, aMEI") == "Jay Chou")
        #expect(TrackGenreClassifier.searchTerm(title: "歐若拉 (Official Audio)", artist: "張韶涵 - Topic") == "歐若拉 張韶涵")
    }

    @Test("Matches Traditional and Simplified Chinese iTunes candidates accurately")
    func traditionalSimplifiedMatching() {
        let candidates = [
            ITunesTrackCandidate(trackName: "无关歌曲", artistName: "其他歌手", collectionName: "合集", primaryGenreName: "Rock"),
            ITunesTrackCandidate(trackName: "欧若拉", artistName: "张韶涵", collectionName: "欧若拉", primaryGenreName: "Mandopop")
        ]
        let match = TrackGenreClassifier.bestMatch(from: candidates, title: "歐若拉", artist: "張韶涵")
        #expect(match == TrackGenreMatch(genre: "Mandopop", preset: .pop, source: .itunes))
    }

    @Test("Rejects unrelated iTunes search results")
    func rejectsUnrelatedCandidates() {
        let candidates = [
            ITunesTrackCandidate(trackName: "Completely Different Song", artistName: "Another Band",
                                 collectionName: nil, primaryGenreName: "Metal")
        ]
        let match = TrackGenreClassifier.bestMatch(from: candidates, title: "Bohemian Rhapsody", artist: "Queen")
        #expect(match == nil)
    }

    @Test("Maps all 25 genre presets, category partitions, and live/acoustic overrides")
    func genreToPresetMapping() throws {
        #expect(StylePresetID.allCases.count == 25)
        let categorized = StylePresetCategory.allCases.flatMap(\.presets)
        #expect(categorized.count == StylePresetID.allCases.count)
        #expect(Set(categorized) == Set(StylePresetID.allCases))
        #expect(try JSONDecoder().decode(StylePresetID.self, from: Data("\"bassBoost\"".utf8)) == .bassBoost)

        #expect(TrackGenreClassifier.mapGenreToPreset("Rock") == .rock)
        #expect(TrackGenreClassifier.mapGenreToPreset("Alternative") == .alternative)
        #expect(TrackGenreClassifier.mapGenreToPreset("Indie Rock") == .alternative)
        #expect(TrackGenreClassifier.mapGenreToPreset("Heavy Metal") == .metal)
        #expect(TrackGenreClassifier.mapGenreToPreset("Punk") == .metal)
        #expect(TrackGenreClassifier.mapGenreToPreset("Electronic") == .electronic)
        #expect(TrackGenreClassifier.mapGenreToPreset("Dance") == .dance)
        #expect(TrackGenreClassifier.mapGenreToPreset("House") == .dance)
        #expect(TrackGenreClassifier.mapGenreToPreset("Hip-Hop/Rap") == .hipHop)
        #expect(TrackGenreClassifier.mapGenreToPreset("Reggae") == .reggae)
        #expect(TrackGenreClassifier.mapGenreToPreset("R&B/Soul") == .rnb)
        #expect(TrackGenreClassifier.mapGenreToPreset("Funk") == .funk)
        #expect(TrackGenreClassifier.mapGenreToPreset("Jazz") == .jazz)
        #expect(TrackGenreClassifier.mapGenreToPreset("Blues") == .blues)
        #expect(TrackGenreClassifier.mapGenreToPreset("Folk") == .acoustic)
        #expect(TrackGenreClassifier.mapGenreToPreset("Country") == .acoustic)
        #expect(TrackGenreClassifier.mapGenreToPreset("Classical") == .classical)
        #expect(TrackGenreClassifier.mapGenreToPreset("Soundtrack") == .soundtrack)
        #expect(TrackGenreClassifier.mapGenreToPreset("New Age") == .ambient)
        #expect(TrackGenreClassifier.mapGenreToPreset("Ambient") == .ambient)
        #expect(TrackGenreClassifier.mapGenreToPreset("Anime") == .anime)
        #expect(TrackGenreClassifier.mapGenreToPreset("Latin") == .latin)
        #expect(TrackGenreClassifier.mapGenreToPreset("Singer/Songwriter") == .ballad)
        #expect(TrackGenreClassifier.mapGenreToPreset("Vocal") == .vocal)
        #expect(TrackGenreClassifier.mapGenreToPreset("Spoken Word") == .spokenWord)
        #expect(TrackGenreClassifier.mapGenreToPreset("Mandopop") == .pop)
        #expect(TrackGenreClassifier.mapGenreToPreset("Pop") == .pop)
        #expect(TrackGenreClassifier.mapGenreToPreset("Rock", title: "Hotel California (Live at MTV)") == .liveStage)
        #expect(TrackGenreClassifier.mapGenreToPreset("Pop", title: "晴天 (演唱会现场版)") == .liveStage)
        #expect(TrackGenreClassifier.mapGenreToPreset("Pop", title: "Take On Me (Acoustic)") == .acoustic)
    }

    @Test("Smart Sound DSP holds the locked preset without adaptive drift")
    func smartPresetDSPBehavior() {
        var config = AudioConfiguration()
        config.layer2Mode = .smart
        config.loudnessEnabled = true

        let params = NativeDSPParameters(
            config: config, headphone: nil, adaptiveBands: AudioConfiguration.flatBands,
            extraStereoWidth: 0, loudnessGainDB: 0, layer1Revision: 0, smartPreset: .jazz
        )
        #expect(params.usesSmartPreset)
        #expect(abs(params.stereoWidth - StylePresetID.jazz.preset.stereoWidth) < 1e-9)

        let analyzer = AudioSpectralAnalyzer()
        let tone = (0..<AudioSpectralAnalyzer.fftSize).map { Float(0.2 * sin(2 * .pi * 60 * Double($0) / 48000)) }
        let analysis = tone.withUnsafeBufferPointer { buf in
            analyzer.analyze(drySamples: buf, wetSamples: buf, sampleRate: 48000, dt: 0.1,
                             config: config, headroomClipped: false, isPlaying: true)
        }
        let applied = params.applying(analysis)
        #expect(applied.usesSmartPreset)
        #expect(abs(applied.stereoWidth - StylePresetID.jazz.preset.stereoWidth) < 1e-9)
        #expect(applied.loudnessGainDB == analysis.loudnessGainDB)

        var dsp = NativeAudioDSP(sampleRate: 48000, parameters: applied)
        let filters = zip(StylePreset.frequencies, StylePresetID.jazz.preset.gains).map {
            ParametricFilter(type: .peaking, frequency: $0.0, gain: $0.1, q: StylePreset.q)
        }
        let expected2k = BiquadMath.combinedResponseDB(filters: filters, frequencies: [2000])[0] + applied.preampDB
        let count = 24000
        let step = 2 * Double.pi * 2000 / 48000
        var dryPower = 0.0
        var wetPower = 0.0
        for index in 0..<(2 * count) {
            let sample = 0.03 * sin(Double(index) * step)
            let out = dsp.processFrame(left: sample, right: sample)
            if index >= count {
                dryPower += sample * sample
                wetPower += out.0 * out.0
            }
        }
        let actualDB = 10 * log10(wetPower / dryPower) - applied.loudnessGainDB
        #expect(abs(actualDB - expected2k) < 0.05)
    }
}
