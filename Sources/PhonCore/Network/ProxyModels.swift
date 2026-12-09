import CFNetwork
import Foundation
import Network

public enum ProxyMode: String, CaseIterable, Codable, Equatable, Sendable {
    case system, http, socks5
}

public enum ProxyValidationError: Error, Codable, Equatable, Sendable {
    case invalidHost, invalidPort, missingUsername
}

public struct ProxyConfigurationModel: Codable, Equatable, Sendable {
    public var mode: ProxyMode
    public var host: String
    public var port: Int
    public var authEnabled: Bool
    public var username: String

    public init(mode: ProxyMode = .system, host: String = "127.0.0.1", port: Int = 7890,
                authEnabled: Bool = false, username: String = "") {
        self.mode = mode
        self.host = host
        self.port = port
        self.authEnabled = authEnabled
        self.username = username
    }

    public var credentialUsername: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var endpointDisplay: String {
        guard let (host, port) = try? validatedEndpoint() else { return "—" }
        return host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    public func validatedEndpoint() throws -> (host: String, port: UInt16) {
        var host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = ["http://", "https://", "socks5://"].first(where: { host.lowercased().hasPrefix($0) }) {
            host.removeFirst(scheme.count)
        }
        let bracketed = host.hasPrefix("[") && host.hasSuffix("]")
        if bracketed { host = String(host.dropFirst().dropLast()) }
        let disallowed = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
            .union(CharacterSet(charactersIn: "/\\?#@"))
        guard host.rangeOfCharacter(from: disallowed) == nil,
              IPv6Address(host) != nil || (!bracketed && Self.isHostnameOrIPv4(host)) else {
            throw ProxyValidationError.invalidHost
        }
        guard let port = UInt16(exactly: port), port > 0 else { throw ProxyValidationError.invalidPort }
        guard !authEnabled || !credentialUsername.isEmpty else { throw ProxyValidationError.missingUsername }
        return (host, port)
    }

    public func urlSessionProxyDictionary(password: String?) throws -> [AnyHashable: Any] {
        guard mode != .system else { return [:] }
        let (host, port) = try validatedEndpoint()
        var settings: [AnyHashable: Any]
        switch mode {
        case .system:
            return [:]
        case .http:
            settings = [
                kCFNetworkProxiesHTTPEnable as String: 1,
                kCFNetworkProxiesHTTPProxy as String: host,
                kCFNetworkProxiesHTTPPort as String: Int(port),
                kCFNetworkProxiesHTTPSEnable as String: 1,
                kCFNetworkProxiesHTTPSProxy as String: host,
                kCFNetworkProxiesHTTPSPort as String: Int(port),
            ]
        case .socks5:
            settings = [
                kCFNetworkProxiesSOCKSEnable as String: 1,
                kCFNetworkProxiesSOCKSProxy as String: host,
                kCFNetworkProxiesSOCKSPort as String: Int(port),
            ]
        }
        if authEnabled {
            settings[kCFProxyUsernameKey as String] = credentialUsername
            settings[kCFProxyPasswordKey as String] = password
        }
        return settings
    }

    private static func isHostnameOrIPv4(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 254 else { return false }
        if IPv4Address(host) != nil { return true }
        let name = host.hasSuffix(".") ? host.dropLast() : host[...]
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        let resemblesIPv4 = labels.count == 4 && name.utf8.allSatisfy { $0 == 46 || (48...57).contains($0) }
        guard !name.isEmpty, name.utf8.count <= 253, !resemblesIPv4 else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { byte in
                    switch byte {
                    case 45, 48...57, 65...90, 97...122: true
                    default: false
                    }
                }
        }
    }
}
