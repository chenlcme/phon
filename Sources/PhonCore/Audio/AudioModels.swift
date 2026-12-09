import Foundation

public enum ParametricFilterType: String, Codable, Equatable, Sendable {
    case peaking = "PK"
    case lowShelf = "LSC"
    case highShelf = "HSC"
}

public struct ParametricFilter: Codable, Equatable, Sendable {
    public let type: ParametricFilterType
    public let frequency: Double
    public let gain: Double
    public let q: Double

    public init(type: ParametricFilterType, frequency: Double, gain: Double, q: Double) {
        self.type = type
        self.frequency = frequency
        self.gain = gain
        self.q = q
    }
}

public struct HeadphoneProfile: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let brand: String
    public let model: String
    public let shortName: String
    public let targetCurve: String
    public let preampDB: Double
    public let filters: [ParametricFilter]
    public let isBuiltIn: Bool
    public let matchKeywords: [String]

    public init(id: String, brand: String, model: String, shortName: String, targetCurve: String,
                preampDB: Double, filters: [ParametricFilter], isBuiltIn: Bool, matchKeywords: [String]) {
        self.id = id
        self.brand = brand
        self.model = model
        self.shortName = shortName
        self.targetCurve = targetCurve
        self.preampDB = preampDB
        self.filters = filters
        self.isBuiltIn = isBuiltIn
        self.matchKeywords = matchKeywords
    }

    public var displayName: String {
        brand.isEmpty ? model : "\(brand) \(model)"
    }
}

public enum StylePresetCategory: String, CaseIterable, Sendable {
    case essentials
    case popAndVocal
    case rockAndIndie
    case electronicAndBeats
    case soulAndJazz
    case acousticAndInstrumental

    public var presets: [StylePresetID] {
        switch self {
        case .essentials: [.flat, .vocal, .bassBoost, .liveStage, .lateNight]
        case .popAndVocal: [.pop, .ballad, .anime, .latin]
        case .rockAndIndie: [.rock, .alternative, .metal]
        case .electronicAndBeats: [.electronic, .dance, .hipHop, .reggae]
        case .soulAndJazz: [.rnb, .funk, .jazz, .blues]
        case .acousticAndInstrumental: [.acoustic, .classical, .soundtrack, .ambient, .spokenWord]
        }
    }
}

public enum StylePresetID: String, CaseIterable, Codable, Equatable, Sendable {
    case flat, vocal, bassBoost, liveStage, lateNight
    case pop, ballad, anime, latin
    case rock, alternative, metal
    case electronic, dance, hipHop, reggae
    case rnb, funk, jazz, blues
    case acoustic, classical, soundtrack, ambient, spokenWord

    public var preset: StylePreset {
        switch self {
        // 25 genre-specific 10-band ISO octave curves (32..16k Hz, Q=1.41) tuned for full,
        // natural playback without harsh 2-4 kHz spikes or loudness drop on A/B comparison.
        case .flat:        .init(id: self, gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], stereoWidth: 1.00)
        case .vocal:       .init(id: self, gains: [-2, -2, -1.5, -1, 1.5, 2.5, 2.8, 1.8, 0.5, -0.5], stereoWidth: 0.96)
        case .bassBoost:   .init(id: self, gains: [4.2, 3.8, 2, -0.5, -1.5, -1.5, -1, -0.5, 0.5, 0.5], stereoWidth: 1.02)
        case .liveStage:   .init(id: self, gains: [0.5, 2, 1.5, -2, -1.5, 0.5, 2, 1.8, 2.5, 1.5], stereoWidth: 1.26)
        case .lateNight:   .init(id: self, gains: [-3, -1.5, 0, 1.2, 1.8, 1.5, 0.5, -1.5, -3, -3.5], stereoWidth: 0.88)

        case .pop:         .init(id: self, gains: [1.2, 2.2, 1, -1.5, -1.2, 0.5, 1.8, 1.5, 1.8, 1.2], stereoWidth: 1.06)
        case .ballad:      .init(id: self, gains: [0, 0.8, 0.5, -0.8, 0.8, 1.8, 2.2, 1.2, 1, 0.5], stereoWidth: 1.04)
        case .anime:       .init(id: self, gains: [1.2, 2, 0.5, -1.8, -1.2, 0.8, 2.2, 2.2, 2, 1.5], stereoWidth: 1.08)
        case .latin:       .init(id: self, gains: [2.5, 2.2, 0.5, -1.5, -1.2, 0.2, 1.5, 1.8, 2.2, 1.5], stereoWidth: 1.08)

        case .rock:        .init(id: self, gains: [3, 2.2, 0.5, -2.8, -2.2, 0.2, 2, 2.6, 2.5, 1.8], stereoWidth: 1.08)
        case .alternative: .init(id: self, gains: [1.8, 1.5, 0.2, -1.8, -1.2, 0.8, 1.8, 2, 1.8, 1.2], stereoWidth: 1.08)
        case .metal:       .init(id: self, gains: [3.5, 2.8, -0.5, -3.5, -2.5, 0.8, 2.5, 3, 2.2, 1.5], stereoWidth: 1.06)

        case .electronic:  .init(id: self, gains: [3.8, 3, 0.5, -2.2, -2.5, -0.2, 1.2, 2.2, 2.8, 2.2], stereoWidth: 1.16)
        case .dance:       .init(id: self, gains: [3.2, 3.8, 1.5, -2, -2, -0.2, 1.5, 2, 2.5, 2], stereoWidth: 1.14)
        case .hipHop:      .init(id: self, gains: [4.2, 3.8, 1.8, -0.5, -2, -1.8, 0, 1.2, 1.8, 1.2], stereoWidth: 1.04)
        case .reggae:      .init(id: self, gains: [3.2, 3.8, 2.2, -1.2, -1.8, 0.2, 1.5, 1.2, 1, 0.5], stereoWidth: 1.08)

        case .rnb:         .init(id: self, gains: [2.8, 3.5, 1.8, -0.5, -1.8, 0.2, 1.5, 0.8, 0.8, 0.5], stereoWidth: 1.08)
        case .funk:        .init(id: self, gains: [2.5, 3, 0.8, -2, -1.2, 1, 2, 1.8, 2.2, 1.2], stereoWidth: 1.10)
        case .jazz:        .init(id: self, gains: [1.8, 1.5, -0.8, -2, 0, 1.5, 2, 1.8, 1.8, 1.2], stereoWidth: 1.12)
        case .blues:       .init(id: self, gains: [1.2, 2, 1, -1.2, 0.8, 1.5, 1.8, 1, 0.5, 0], stereoWidth: 1.06)

        case .acoustic:    .init(id: self, gains: [1, 1.5, 0.5, -1.5, -1, 0.8, 1.8, 2, 2.2, 1.5], stereoWidth: 1.10)
        case .classical:   .init(id: self, gains: [2.2, 1.8, 1, 0, -1.2, -1.2, 0.2, 1.5, 2.5, 2.8], stereoWidth: 1.16)
        case .soundtrack:  .init(id: self, gains: [3.2, 2.8, 1.2, -1, -1.2, 0, 1.2, 1.8, 2.2, 2.2], stereoWidth: 1.22)
        case .ambient:     .init(id: self, gains: [-1, 0, 0.8, 0.8, 0.8, 0.5, 0.2, -0.8, -1.2, -1.5], stereoWidth: 1.18)
        case .spokenWord:  .init(id: self, gains: [-5, -4.5, -2.5, -1, 1.5, 3.2, 3.5, 2, -1.5, -3.5], stereoWidth: 0.86)
        }
    }
}

public struct StylePreset: Codable, Equatable, Sendable {
    public static let frequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let q = 1.41

    public let id: StylePresetID
    public let gains: [Double]
    public let stereoWidth: Double
}

public enum SmartIntensity: String, CaseIterable, Codable, Equatable, Sendable {
    case subtle, balanced, vivid

    public var scaleFactor: Double {
        switch self {
        case .subtle: 0.6
        case .balanced: 1.0
        case .vivid: 1.35
        }
    }
}

public enum Layer2Mode: Codable, Equatable, Sendable {
    case smart
    case preset(StylePresetID)
    case custom
}

public struct AudioConfiguration: Codable, Equatable, Sendable {
    public static let widthRange = 0.6...1.5
    public static let bandRange = -12.0...12.0
    public static let flatBands = Array(repeating: 0.0, count: StylePreset.frequencies.count)

    public var masterEnabled = true
    public var bypassCompare = false
    public var layer1Enabled = false
    public var selectedHeadphoneID: String?
    public var layer2Mode: Layer2Mode = .smart
    public var smartIntensity: SmartIntensity = .balanced
    public var customBands = flatBands
    public var stereoWidth = 1.0
    public var loudnessEnabled = false
    public var microFadeEnabled = true

    public init() {}
}

public struct DeviceCalibrationBinding: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var headphoneProfileID: String?

    public init(enabled: Bool, headphoneProfileID: String?) {
        self.enabled = enabled
        self.headphoneProfileID = headphoneProfileID
    }
}

public struct AudioTelemetry: Codable, Equatable, Sendable {
    public var spectrum = Array(repeating: 0.0, count: 32)
    public var adaptiveBands = AudioConfiguration.flatBands
    public var vibeKey = "balanced"
    public var loudnessDeltaDB = 0.0
    public var headroomClipped = false

    public init() {}
}

public struct AudioOutputDevice: Codable, Equatable, Sendable {
    public let uid: String
    public let name: String
    public let isBuiltInSpeaker: Bool
    public let isHeadphoneOrExternal: Bool

    public init(uid: String, name: String, isBuiltInSpeaker: Bool, isHeadphoneOrExternal: Bool) {
        self.uid = uid
        self.name = name
        self.isBuiltInSpeaker = isBuiltInSpeaker
        self.isHeadphoneOrExternal = isHeadphoneOrExternal
    }
}
