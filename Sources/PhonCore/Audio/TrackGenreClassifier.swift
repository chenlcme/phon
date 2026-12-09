import Foundation

public struct TrackGenreMatch: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Equatable, Sendable {
        case itunes
        case metadata
        case audio
    }

    public let genre: String
    public let preset: StylePresetID
    public let source: Source

    public init(genre: String, preset: StylePresetID, source: Source) {
        self.genre = genre
        self.preset = preset
        self.source = source
    }
}

public struct ITunesTrackCandidate: Decodable, Equatable, Sendable {
    public let trackName: String?
    public let artistName: String?
    public let collectionName: String?
    public let primaryGenreName: String?

    public init(trackName: String?, artistName: String?, collectionName: String?, primaryGenreName: String?) {
        self.trackName = trackName
        self.artistName = artistName
        self.collectionName = collectionName
        self.primaryGenreName = primaryGenreName
    }
}

public struct ITunesSearchResponse: Decodable, Sendable {
    public let results: [ITunesTrackCandidate]

    public init(results: [ITunesTrackCandidate]) {
        self.results = results
    }
}

public enum TrackGenreClassifier {
    private static let noisePatterns: [String] = [
        #"\s*[\(\[【（][^)\]}】）]*(?:official|music\s*video|lyric|lyrics|audio|mv|hd|4k|hq|remaster(?:ed)?|explicit|clean|version|ver\.|topic|官方|完整版|高音质|无损|纯享版|歌词版|动态歌词|中字)[^)\]}】）]*[\)\]】）]"#,
        #"\s*[\(\[【（]\s*(?:feat\.?|ft\.?|featuring)\s+[^)\]}】）]*[\)\]】）]"#,
        #"\s+(?:feat\.?|ft\.?|featuring)\s+.+$"#,
        #"\s*[-–—]\s*topic$"#
    ]

    private static let livePatterns: [String] = [
        #"(?:^|[\s\(\[【（\-–—])live(?:\s+(?:at|from|in|version|ver\.?|recording|performance|session)|[\s\)\]】）]|$)"#,
        #"演唱会|现场版|现场演出|音乐节现场"#
    ]

    private static let acousticPatterns: [String] = [
        #"(?:^|[\s\(\[【（\-–—])(?:unplugged|acoustic)(?:[\s\)\]】）]|$)"#,
        #"不插电|吉他弹唱|木吉他"#
    ]

    public static func cleanTitle(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for pattern in noisePatterns {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func cleanArtist(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: #"\s*[-–—]\s*topic$"#, with: "",
                                               options: [.regularExpression, .caseInsensitive])
        if let primary = cleaned.split(whereSeparator: { $0 == "," || $0 == "&" || $0 == "、" }).first {
            let trimmed = primary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { cleaned = trimmed }
        }
        return cleaned
    }

    public static func searchTerm(title: String, artist: String) -> String {
        let t = cleanTitle(title)
        let a = cleanArtist(artist)
        if t.isEmpty { return a }
        if a.isEmpty { return t }
        return "\(t) \(a)"
    }

    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value)
                || (0xAC00...0xD7AF).contains(scalar.value)
        }
    }

    public static func cacheKey(videoId: String?, title: String, artist: String) -> String? {
        if let videoId, !videoId.isEmpty { return "v:\(videoId)" }
        let normalizedTitle = normalize(cleanTitle(title))
        let normalizedArtist = normalize(cleanArtist(artist))
        guard !normalizedTitle.isEmpty else { return nil }
        return "m:\(normalizedArtist)|\(normalizedTitle)"
    }

    public static func isLiveRecording(title: String, album: String = "") -> Bool {
        let combined = "\(title) \(album)"
        return livePatterns.contains {
            combined.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    public static func isAcousticVersion(title: String, album: String = "") -> Bool {
        let combined = "\(title) \(album)"
        return acousticPatterns.contains {
            combined.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// High-confidence recording-format overrides known immediately from track title/album.
    public static func immediateOverrideMatch(title: String, album: String = "") -> TrackGenreMatch? {
        if isLiveRecording(title: title, album: album) {
            return TrackGenreMatch(genre: "Live", preset: .liveStage, source: .metadata)
        }
        if isAcousticVersion(title: title, album: album) {
            return TrackGenreMatch(genre: "Acoustic", preset: .acoustic, source: .metadata)
        }
        return nil
    }

    /// Fallback keyword classification when iTunes Search returns no match or is offline.
    public static func metadataFallbackMatch(title: String, artist: String = "", album: String = "") -> TrackGenreMatch? {
        if let override = immediateOverrideMatch(title: title, album: album) { return override }
        let lower = normalize("\(title) \(artist) \(album)")
        if matchesAny(lower, ["podcast", "audiobook", "talk show", "interview", "播客", "有声书", "电台"]) {
            return TrackGenreMatch(genre: "Spoken Word", preset: .spokenWord, source: .metadata)
        }
        if matchesAny(lower, ["lofi", "lo fi", "sleep", "ambient", "meditation", "rain", "助眠", "白噪音", "冥想", "轻音乐"]) {
            return TrackGenreMatch(genre: "Ambient", preset: .ambient, source: .metadata)
        }
        if matchesAny(lower, ["ost", "soundtrack", "original score", "影视原声", "电影原声", "主题曲配乐"]) {
            return TrackGenreMatch(genre: "Soundtrack", preset: .soundtrack, source: .metadata)
        }
        if matchesAny(lower, ["symphony", "concerto", "sonata", "philharmonic", "orchestra", "chopin", "mozart",
                              "beethoven", "debussy", "bach", "交响", "协奏曲", "奏鸣曲", "钢琴曲"]) {
            return TrackGenreMatch(genre: "Classical", preset: .classical, source: .metadata)
        }
        if matchesAny(lower, ["metal", "punk", "hardcore", "重金属", "朋克"]) {
            return TrackGenreMatch(genre: "Metal", preset: .metal, source: .metadata)
        }
        if matchesAny(lower, ["indie", "alternative", "britpop", "独立摇滚", "另类"]) {
            return TrackGenreMatch(genre: "Alternative", preset: .alternative, source: .metadata)
        }
        if matchesAny(lower, ["rock", "摇滚"]) {
            return TrackGenreMatch(genre: "Rock", preset: .rock, source: .metadata)
        }
        if matchesAny(lower, ["house", "edm", "club", "disco", "dance", "舞曲"]) {
            return TrackGenreMatch(genre: "Dance", preset: .dance, source: .metadata)
        }
        if matchesAny(lower, ["remix", "dj", "techno", "trance", "dubstep", "synthwave", "electronic", "电音"]) {
            return TrackGenreMatch(genre: "Electronic", preset: .electronic, source: .metadata)
        }
        if matchesAny(lower, ["reggae", "dub", "afrobeat", "雷鬼"]) {
            return TrackGenreMatch(genre: "Reggae", preset: .reggae, source: .metadata)
        }
        if matchesAny(lower, ["hip hop", "rap", "trap", "cypher", "freestyle", "说唱", "嘻哈"]) {
            return TrackGenreMatch(genre: "Hip-Hop", preset: .hipHop, source: .metadata)
        }
        if matchesAny(lower, ["funk", "放克"]) {
            return TrackGenreMatch(genre: "Funk", preset: .funk, source: .metadata)
        }
        if matchesAny(lower, ["r&b", "rnb", "soul", "灵魂乐"]) {
            return TrackGenreMatch(genre: "R&B", preset: .rnb, source: .metadata)
        }
        if matchesAny(lower, ["blues", "蓝调"]) {
            return TrackGenreMatch(genre: "Blues", preset: .blues, source: .metadata)
        }
        if matchesAny(lower, ["jazz", "bossa nova", "saxophone", "爵士"]) {
            return TrackGenreMatch(genre: "Jazz", preset: .jazz, source: .metadata)
        }
        if matchesAny(lower, ["anime", "vocaloid", "动漫", "二次元"]) {
            return TrackGenreMatch(genre: "Anime", preset: .anime, source: .metadata)
        }
        if matchesAny(lower, ["latin", "salsa", "reggaeton", "拉丁"]) {
            return TrackGenreMatch(genre: "Latin", preset: .latin, source: .metadata)
        }
        if matchesAny(lower, ["folk", "country", "民谣", "乡村"]) {
            return TrackGenreMatch(genre: "Folk", preset: .acoustic, source: .metadata)
        }
        if matchesAny(lower, ["ballad", "抒情"]) {
            return TrackGenreMatch(genre: "Ballad", preset: .ballad, source: .metadata)
        }
        return nil
    }

    /// One-shot fallback mapping from local spectral vibe analysis to a single concrete preset.
    public static func preset(forAudioVibe vibeKey: String) -> StylePresetID {
        switch vibeKey {
        case "pop_vocal": .vocal
        case "electronic_bass": .electronic
        case "acoustic_jazz": .acoustic
        case "rock_dense": .rock
        default: .pop
        }
    }

    public static func bestMatch(from candidates: [ITunesTrackCandidate], title: String, artist: String,
                                 album: String = "") -> TrackGenreMatch? {
        let targetTitle = normalize(cleanTitle(title))
        let targetArtist = normalize(cleanArtist(artist))
        guard !targetTitle.isEmpty else { return nil }

        var bestCandidate: (candidate: ITunesTrackCandidate, score: Double)?
        for candidate in candidates {
            guard let rawGenre = candidate.primaryGenreName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawGenre.isEmpty else { continue }
            let candidateTitle = normalize(cleanTitle(candidate.trackName ?? ""))
            let candidateArtist = normalize(cleanArtist(candidate.artistName ?? ""))
            let titleScore = similarity(targetTitle, candidateTitle)
            let artistScore = targetArtist.isEmpty ? 0.5 : similarity(targetArtist, candidateArtist)
            let total = titleScore * 0.65 + artistScore * 0.35

            guard titleScore >= 0.6 || (titleScore >= 0.4 && artistScore >= 0.75) else { continue }
            if bestCandidate == nil || total > bestCandidate!.score {
                bestCandidate = (candidate, total)
            }
        }

        guard let winner = bestCandidate?.candidate,
              let genre = winner.primaryGenreName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !genre.isEmpty else { return nil }

        let preset = mapGenreToPreset(genre, title: title, album: album)
        return TrackGenreMatch(genre: genre, preset: preset, source: .itunes)
    }

    public static func mapGenreToPreset(_ genre: String, title: String = "", album: String = "") -> StylePresetID {
        if isLiveRecording(title: title, album: album) { return .liveStage }
        if isAcousticVersion(title: title, album: album) { return .acoustic }
        let g = normalize(genre)

        // Most specific sub-genres first so they map to dedicated curves rather than broad fallbacks.
        if matchesAny(g, ["spoken", "podcast", "audiobook", "comedy", "standup", "播客", "有声书"]) {
            return .spokenWord
        }
        if matchesAny(g, ["metal", "punk", "hardcore", "emo", "screamo", "金属", "朋克"]) {
            return .metal
        }
        if matchesAny(g, ["alternative", "indie", "britpop", "shoegaze", "post rock", "grunge", "另类", "独立"]) {
            return .alternative
        }
        if matchesAny(g, ["rock", "摇滚"]) {
            return .rock
        }
        if matchesAny(g, ["dance", "house", "edm", "club", "disco", "garage", "舞曲"]) {
            return .dance
        }
        if matchesAny(g, ["electronic", "techno", "trance", "dubstep", "drum and bass", "drum & bass",
                          "electronica", "synth", "breakbeat", "idm", "电子"]) {
            return .electronic
        }
        if matchesAny(g, ["reggae", "dub", "afrobeat", "ska", "dancehall", "雷鬼"]) {
            return .reggae
        }
        if matchesAny(g, ["hip hop", "hip-hop", "rap", "trap", "drill", "嘻哈", "说唱"]) {
            return .hipHop
        }
        if matchesAny(g, ["funk", "放克"]) {
            return .funk
        }
        if matchesAny(g, ["r&b", "rnb", "soul", "motown", "neo soul", "灵魂"]) {
            return .rnb
        }
        if matchesAny(g, ["blues", "蓝调"]) {
            return .blues
        }
        if matchesAny(g, ["jazz", "bossa", "swing", "fusion", "爵士"]) {
            return .jazz
        }
        if matchesAny(g, ["folk", "acoustic", "country", "bluegrass", "americana", "民谣", "乡村", "原声吉他"]) {
            return .acoustic
        }
        if matchesAny(g, ["soundtrack", "score", "musical", "tv soundtrack", "原声带", "影视原声"]) {
            return .soundtrack
        }
        if matchesAny(g, ["classical", "orchestra", "opera", "symphony", "chamber", "baroque", "piano", "古典", "器乐"]) {
            return .classical
        }
        if matchesAny(g, ["ambient", "new age", "chill", "lofi", "lo fi", "meditation", "sleep", "downtempo",
                          "relaxation", "lullaby", "instrumental", "新世纪", "氛围", "轻音乐", "纯音乐"]) {
            return .ambient
        }
        if matchesAny(g, ["anime", "kayokyoku", "vocaloid", "动漫", "二次元"]) {
            return .anime
        }
        if matchesAny(g, ["latin", "salsa", "reggaeton", "bachata", "flamenco", "拉丁"]) {
            return .latin
        }
        if matchesAny(g, ["singer", "songwriter", "ballad", "easy listening", "adult contemporary", "抒情", "唱作"]) {
            return .ballad
        }
        if matchesAny(g, ["vocal", "gospel", "a cappella", "christian", "人声", "福音"]) {
            return .vocal
        }
        if matchesAny(g, ["pop", "mandopop", "cantopop", "kpop", "k pop", "jpop", "j pop", "cpop", "c pop",
                          "world", "holiday", "流行", "国语", "粤语", "华语"]) {
            return .pop
        }
        return .pop
    }

    static func normalize(_ input: String) -> String {
        let simplified = input.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? input
        let folded = simplified.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let scalars = folded.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "&" {
                return Character(scalar)
            }
            return " "
        }
        return String(scalars)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func similarity(_ lhs: String, _ rhs: String) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        if lhs == rhs { return 1 }
        if lhs.contains(rhs) || rhs.contains(lhs) {
            return min(1, 0.75 + 0.25 * Double(min(lhs.count, rhs.count)) / Double(max(lhs.count, rhs.count)))
        }
        let lhsTokens = Set(lhs.split(separator: " ").map(String.init))
        let rhsTokens = Set(rhs.split(separator: " ").map(String.init))
        let union = lhsTokens.union(rhsTokens).count
        guard union > 0 else { return 0 }
        let jaccard = Double(lhsTokens.intersection(rhsTokens).count) / Double(union)

        let lhsChars = Array(lhs.replacingOccurrences(of: " ", with: ""))
        let rhsChars = Array(rhs.replacingOccurrences(of: " ", with: ""))
        if lhsChars.count >= 2, rhsChars.count >= 2 {
            let lhsBigrams = Set(zip(lhsChars, lhsChars.dropFirst()).map { "\($0)\($1)" })
            let rhsBigrams = Set(zip(rhsChars, rhsChars.dropFirst()).map { "\($0)\($1)" })
            let bigramUnion = lhsBigrams.union(rhsBigrams).count
            if bigramUnion > 0 {
                let dice = Double(lhsBigrams.intersection(rhsBigrams).count) / Double(bigramUnion)
                return max(jaccard, dice)
            }
        }
        return jaccard
    }

    private static func matchesAny(_ text: String, _ keywords: [String]) -> Bool {
        keywords.contains { text.contains($0) }
    }
}
