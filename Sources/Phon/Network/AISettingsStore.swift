import Foundation
import PhonCore
import Observation

typealias ModelTestResult = ConnectionTestResult

@MainActor @Observable
final class AISettingsStore {
    private static let configKey = "llmEndpointConfiguration"
    private static let keyAccount = "llm-api-key"

    private(set) var config: LLMEndpointConfig
    private let defaults: UserDefaults
    private let keychain = KeychainStore()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        config = defaults.data(forKey: Self.configKey)
            .flatMap { try? JSONDecoder().decode(LLMEndpointConfig.self, from: $0) } ?? LLMEndpointConfig()
    }

    func save(config candidate: LLMEndpointConfig, apiKey: String?) throws {
        var candidate = candidate
        candidate.baseURL = candidate.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try candidate.resolvedEndpointURL()
        candidate.modelName = try Self.validatedModelName(candidate.modelName)
        let data = try JSONEncoder().encode(candidate)

        if let apiKey, !apiKey.isEmpty {
            try keychain.save(apiKey, account: Self.keyAccount)
        } else if apiKey != nil || (defaults.data(forKey: Self.configKey) != nil && !canReuseAPIKey(for: candidate)) {
            guard keychain.delete(account: Self.keyAccount) else { throw SettingsError.keychain }
        }
        defaults.set(data, forKey: Self.configKey)
        config = candidate
    }

    func loadAPIKey() -> String {
        keychain.load(account: Self.keyAccount) ?? ""
    }

    func canReuseAPIKey(for candidate: LLMEndpointConfig) -> Bool {
        guard candidate.protocolType == config.protocolType,
              let saved = try? config.resolvedEndpointURL(), let draft = try? candidate.resolvedEndpointURL() else {
            return false
        }
        return saved.scheme == draft.scheme && saved.host?.lowercased() == draft.host?.lowercased()
            && (saved.port ?? (saved.scheme == "https" ? 443 : 80))
                == (draft.port ?? (draft.scheme == "https" ? 443 : 80))
    }

    func testModelConnection(candidate: LLMEndpointConfig, apiKey: String,
                             proxyStore: ProxySettingsStore) async -> ModelTestResult {
        do {
            let endpoint = try candidate.resolvedEndpointURL()
            let model = try Self.validatedModelName(candidate.modelName)
            var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let payload: [String: Any]
            switch candidate.protocolType {
            case .openAICompatible:
                if !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
                payload = ["model": model, "max_output_tokens": 16, "input": "hi"]
            case .claudeCompatible:
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                if !apiKey.isEmpty { request.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
                payload = ["model": model, "max_tokens": 1, "messages": [["role": "user", "content": "hi"]]]
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let configuration = try proxyStore.urlSessionConfiguration(reuseAppProxy: candidate.useAppProxy)
            return try await ConnectionProbe.run(request, configuration: configuration)
        } catch {
            return .failed(L10n.settingsError(error))
        }
    }

    private static func validatedModelName(_ name: String) throws -> String {
        let model = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw SettingsError.missingModel }
        return model
    }
}
