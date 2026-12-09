import Foundation

public enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public var stringValue: String? { if case .string(let value) = self { value } else { nil } }
    public var intValue: Int? { if case .int(let value) = self { value } else { nil } }
    public var boolValue: Bool? { if case .bool(let value) = self { value } else { nil } }
    public var arrayValue: [JSONValue]? { if case .array(let value) = self { value } else { nil } }
    public var objectValue: [String: JSONValue]? { if case .object(let value) = self { value } else { nil } }

    public subscript(key: String) -> JSONValue? { objectValue?[key] }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Int.self) { self = .int(value) }
        else if let value = try? container.decode(Double.self) { self = .double(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

public struct LLMToolDefinition: Codable, Equatable, Sendable {
    public let name: String
    public let description: String
    public let parameters: JSONValue

    public init(name: String, description: String, parameters: JSONValue) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }
}

public struct LLMToolCall: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let arguments: JSONValue

    public init(id: String, name: String, arguments: JSONValue) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

public enum LLMMessage: Codable, Equatable, Sendable {
    case system(String)
    case user(String)
    case assistant(text: String, toolCalls: [LLMToolCall])
    case toolResult(toolCallId: String, name: String, content: String)
}

public struct LLMResponse: Codable, Equatable, Sendable {
    public let text: String
    public let toolCalls: [LLMToolCall]
    public let stopReason: String?

    public init(text: String, toolCalls: [LLMToolCall], stopReason: String?) {
        self.text = text
        self.toolCalls = toolCalls
        self.stopReason = stopReason
    }
}

public struct YTMPlaylistSummary: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let trackCountText: String?
    public let thumbnailURL: URL?

    public init(id: String, title: String, trackCountText: String? = nil, thumbnailURL: URL? = nil) {
        self.id = id
        self.title = title
        self.trackCountText = trackCountText
        self.thumbnailURL = thumbnailURL
    }
}

public struct YTMTrackItem: Codable, Equatable, Sendable {
    public let videoId: String
    public let setVideoId: String?
    public let title: String
    public let artist: String
    public let album: String
    public let durationText: String
    public let thumbnailURL: URL?
    public var reason: String?

    public init(videoId: String, setVideoId: String? = nil, title: String, artist: String = "",
                album: String = "", durationText: String = "", thumbnailURL: URL? = nil, reason: String? = nil) {
        self.videoId = videoId
        self.setVideoId = setVideoId
        self.title = title
        self.artist = artist
        self.album = album
        self.durationText = durationText
        self.thumbnailURL = thumbnailURL
        self.reason = reason
    }
}

public enum PlaylistDiffOperation: Codable, Equatable, Sendable {
    case add(track: YTMTrackItem)
    case remove(videoId: String, setVideoId: String, title: String, artist: String, reason: String)
    case move(videoId: String, setVideoId: String, beforeSetVideoId: String?, title: String, artist: String, reason: String)
}

public struct PlaylistDiffEntry: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let operation: PlaylistDiffOperation
    public var isSelected: Bool

    public init(id: UUID = UUID(), operation: PlaylistDiffOperation, isSelected: Bool = true) {
        self.id = id
        self.operation = operation
        self.isSelected = isSelected
    }
}

public struct PlaylistDiffProposal: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let playlistId: String?
    public let newPlaylistTitle: String?
    public let newPlaylistDescription: String?
    public let summary: String
    public var entries: [PlaylistDiffEntry]

    public init(id: UUID = UUID(), playlistId: String?, newPlaylistTitle: String?,
                newPlaylistDescription: String?, summary: String, entries: [PlaylistDiffEntry]) {
        self.id = id
        self.playlistId = playlistId
        self.newPlaylistTitle = newPlaylistTitle
        self.newPlaylistDescription = newPlaylistDescription
        self.summary = summary
        self.entries = entries
    }
}

public struct AIChatMessage: Codable, Equatable, Sendable, Identifiable {
    public enum Role: String, Codable, Equatable, Sendable { case user, assistant }

    public let id: UUID
    public let role: Role
    public let text: String
    public let toolBadges: [String]
    public let tracks: [YTMTrackItem]
    public var diffProposal: PlaylistDiffProposal?
    public var diffApplied: Bool
    public let isError: Bool

    public init(id: UUID = UUID(), role: Role, text: String, toolBadges: [String] = [], tracks: [YTMTrackItem] = [],
                diffProposal: PlaylistDiffProposal? = nil, diffApplied: Bool = false, isError: Bool = false) {
        self.id = id
        self.role = role
        self.text = text
        self.toolBadges = toolBadges
        self.tracks = tracks
        self.diffProposal = diffProposal
        self.diffApplied = diffApplied
        self.isError = isError
    }
}
