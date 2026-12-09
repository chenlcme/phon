import Foundation
import PhonCore
import Network
import Observation
import WebKit

typealias ProxyTestResult = ConnectionTestResult

@MainActor @Observable
final class ProxySettingsStore {
    private static let configKey = "proxyConfiguration"
    private static let passwordAccount = "proxy-password"
    private static let probeURL = URL(string: "https://music.youtube.com/generate_204")!

    private(set) var config: ProxyConfigurationModel
    private let defaults: UserDefaults
    private let keychain = KeychainStore()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        config = defaults.data(forKey: Self.configKey)
            .flatMap { try? JSONDecoder().decode(ProxyConfigurationModel.self, from: $0) } ?? ProxyConfigurationModel()
    }

    func applyToWebKit(dataStore: WKWebsiteDataStore = .default()) throws {
        dataStore.proxyConfigurations = try networkProxies(for: config, password: savedPassword(for: config))
    }

    func saveAndApply(config candidate: ProxyConfigurationModel, password: String?,
                      dataStore: WKWebsiteDataStore = .default()) throws {
        var candidate = candidate
        if candidate.mode == .system {
            candidate.authEnabled = false
        } else {
            candidate.host = try candidate.validatedEndpoint().host
            candidate.username = candidate.credentialUsername
        }
        let resolvedPassword = password ?? savedPassword(for: candidate)
        let proxies = try networkProxies(for: candidate, password: resolvedPassword)
        let data = try JSONEncoder().encode(candidate)

        if candidate.authEnabled, let password, !password.isEmpty {
            try keychain.save(password, account: Self.passwordAccount)
        } else if config.authEnabled, (password == "" || !canReusePassword(for: candidate)) {
            guard keychain.delete(account: Self.passwordAccount) else { throw SettingsError.keychain }
        }

        defaults.set(data, forKey: Self.configKey)
        config = candidate
        dataStore.proxyConfigurations = proxies
    }

    func urlSessionConfiguration(for candidate: ProxyConfigurationModel? = nil, password: String? = nil,
                                 reuseAppProxy: Bool = true) throws -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        let candidate = candidate ?? config
        guard reuseAppProxy, candidate.mode != .system else { return configuration }

        let password = password ?? savedPassword(for: candidate)
        configuration.connectionProxyDictionary = try candidate.urlSessionProxyDictionary(password: password)
        // Network.framework supplies proxy credentials to the transport for both CONNECT and SOCKS5.
        configuration.proxyConfigurations = try networkProxies(for: candidate, password: password)
        return configuration
    }

    func testConnection(candidate: ProxyConfigurationModel, password: String?) async -> ProxyTestResult {
        do {
            let configuration = try urlSessionConfiguration(for: candidate, password: password)
            let request = URLRequest(url: Self.probeURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
            return try await ConnectionProbe.run(request, configuration: configuration, expectedStatus: 204)
        } catch {
            return .failed(L10n.settingsError(error))
        }
    }

    private func savedPassword(for candidate: ProxyConfigurationModel) -> String? {
        guard canReusePassword(for: candidate) else { return nil }
        return keychain.load(account: Self.passwordAccount)
    }

    private func canReusePassword(for candidate: ProxyConfigurationModel) -> Bool {
        guard candidate.mode != .system, candidate.mode == config.mode, candidate.authEnabled, config.authEnabled,
              let candidateEndpoint = try? candidate.validatedEndpoint(), let savedEndpoint = try? config.validatedEndpoint()
        else { return false }
        return candidateEndpoint.host.lowercased() == savedEndpoint.host.lowercased()
            && candidateEndpoint.port == savedEndpoint.port && candidate.credentialUsername == config.credentialUsername
    }

    private func networkProxies(for candidate: ProxyConfigurationModel, password: String?) throws -> [ProxyConfiguration] {
        guard candidate.mode != .system else { return [] }
        let (host, port) = try candidate.validatedEndpoint()
        let endpoint = NWEndpoint.hostPort(host: .init(host), port: .init(rawValue: port)!)
        let proxy = candidate.mode == .http ? ProxyConfiguration(httpCONNECTProxy: endpoint)
            : ProxyConfiguration(socksv5Proxy: endpoint)
        if candidate.authEnabled {
            proxy.applyCredential(username: candidate.credentialUsername, password: password ?? "")
        }
        return [proxy]
    }
}

enum ConnectionTestResult: Equatable, Sendable {
    case connected(latencyMs: Int)
    case failed(String)
}

enum SettingsError: Error {
    case keychain, missingModel, invalidResponse
    case httpStatus(Int)
}

enum ConnectionProbe {
    static func run(_ request: URLRequest, configuration: URLSessionConfiguration,
                    expectedStatus: Int? = nil) async throws -> ConnectionTestResult {
        configuration.timeoutIntervalForRequest = request.timeoutInterval
        configuration.timeoutIntervalForResource = request.timeoutInterval
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let start = ContinuousClock.now
        let (_, response) = try await session.data(for: request)
        let elapsed = start.duration(to: .now).components
        guard let response = response as? HTTPURLResponse else { throw SettingsError.invalidResponse }
        let status = response.statusCode
        guard expectedStatus.map({ $0 == status }) ?? (200..<300).contains(status) else {
            throw SettingsError.httpStatus(status)
        }
        return .connected(latencyMs: Int(elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000))
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
