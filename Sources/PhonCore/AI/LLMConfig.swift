import Foundation

public enum LLMProtocol: String, CaseIterable, Codable, Equatable, Sendable {
    case openAICompatible, claudeCompatible
}

public enum LLMEndpointError: Error, Codable, Equatable, Sendable {
    case invalidBaseURL
}

public struct LLMEndpointConfig: Codable, Equatable, Sendable {
    public var protocolType: LLMProtocol
    public var baseURL: String
    public var modelName: String
    public var useAppProxy: Bool

    public init(protocolType: LLMProtocol = .openAICompatible, baseURL: String = "https://api.openai.com/v1",
                modelName: String = "gpt-4.1-mini", useAppProxy: Bool = true) {
        self.protocolType = protocolType
        self.baseURL = baseURL
        self.modelName = modelName
        self.useAppProxy = useAppProxy
    }

    public func resolvedEndpointURL() throws -> URL {
        let address = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalidHostCharacters = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
            .union(CharacterSet(charactersIn: "/\\?#@"))
        guard var components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty, host.rangeOfCharacter(from: invalidHostCharacters) == nil,
              components.port.map({ (1...65535).contains($0) }) ?? true,
              components.user == nil, components.password == nil else {
            throw LLMEndpointError.invalidBaseURL
        }

        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        switch protocolType {
        case .openAICompatible:
            if path.hasSuffix("/chat/completions") {
                path.removeLast("/chat/completions".count)
            }
            if !path.hasSuffix("/responses") {
                path += path.isEmpty ? "/v1/responses" : "/responses"
            }
        case .claudeCompatible:
            if !path.hasSuffix("/messages") {
                path += path.hasSuffix("/v1") ? "/messages" : "/v1/messages"
            }
        }
        components.scheme = scheme
        components.percentEncodedPath = path
        components.fragment = nil
        guard let url = components.url else { throw LLMEndpointError.invalidBaseURL }
        return url
    }
}

public enum LLMQuickPreset: String, CaseIterable, Codable, Equatable, Sendable {
    case openAI, claude, deepseek, ollama

    public var config: LLMEndpointConfig {
        switch self {
        case .openAI:
            LLMEndpointConfig()
        case .claude:
            LLMEndpointConfig(protocolType: .claudeCompatible, baseURL: "https://api.anthropic.com",
                              modelName: "claude-sonnet-5-5")
        case .deepseek:
            LLMEndpointConfig(baseURL: "https://api.deepseek.com", modelName: "deepseek-flash")
        case .ollama:
            LLMEndpointConfig(baseURL: "http://localhost:11434/v1", modelName: "llama3.2", useAppProxy: false)
        }
    }
}
