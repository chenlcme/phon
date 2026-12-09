import CFNetwork
import Foundation
import PhonCore
import Testing

@Suite("Proxy Settings")
struct ProxySettingsTests {
    @Test("Accepts IPv4, IPv6 and DNS hosts", arguments: [
        "127.0.0.1", "2001:db8::1", "::1", "localhost", "proxy.example.com", "proxy.example.com.",
    ])
    func validHosts(_ host: String) throws {
        let endpoint = try ProxyConfigurationModel(mode: .http, host: host).validatedEndpoint()
        #expect(endpoint.host == host)
        #expect(endpoint.port == 7890)
    }

    @Test("Removes a leading proxy scheme and IPv6 brackets", arguments: [
        ("  http://127.0.0.1  ", "127.0.0.1"),
        ("HTTPS://proxy.example.com", "proxy.example.com"),
        ("socks5://[2001:db8::1]", "2001:db8::1"),
        ("[::1]", "::1"),
    ])
    func stripsSchemeAndBrackets(input: String, normalized: String) throws {
        let endpoint = try ProxyConfigurationModel(mode: .socks5, host: input).validatedEndpoint()
        #expect(endpoint.host == normalized)
    }

    @Test("Rejects empty and malformed hosts", arguments: [
        "", " \t ", "https://", "ftp://proxy.example", "http:// https://proxy.example", "http:// proxy.example",
        "proxy example.com", "proxy\n.example.com", "prox\u{0000}y.example", "proxy.example/", "proxy.example\\path",
        "proxy.example?query", "proxy.example#fragment", "user@proxy.example", "proxy.example:7890",
        "http://proxy.example:7890", "[127.0.0.1]", "[::1", "2001:db8:::1", ".proxy.example", "bad..example",
        ".", "127.0.0.256", "[fe80::1%en0/extra]",
    ])
    func invalidHosts(_ host: String) {
        #expect(throws: ProxyValidationError.invalidHost) {
            try ProxyConfigurationModel(mode: .http, host: host).validatedEndpoint()
        }
    }

    @Test("Accepts both port boundaries", arguments: [1, 65535])
    func validPorts(_ port: Int) throws {
        let endpoint = try ProxyConfigurationModel(mode: .http, port: port).validatedEndpoint()
        #expect(Int(endpoint.port) == port)
    }

    @Test("Rejects ports outside the allowed range", arguments: [Int.min, -1, 0, 65536, Int.max])
    func invalidPorts(_ port: Int) {
        #expect(throws: ProxyValidationError.invalidPort) {
            try ProxyConfigurationModel(mode: .http, port: port).validatedEndpoint()
        }
    }

    @Test("Requires a nonblank username only when authentication is enabled")
    func usernameRequirement() throws {
        var config = ProxyConfigurationModel(mode: .http, authEnabled: true, username: " \t\n ")
        #expect(throws: ProxyValidationError.missingUsername) { try config.validatedEndpoint() }
        config.username = " listener "
        let endpoint = try config.validatedEndpoint()
        #expect(endpoint.host == "127.0.0.1")
        #expect(config.credentialUsername == "listener")
        config.authEnabled = false
        config.username = ""
        #expect(try config.validatedEndpoint().port == 7890)
    }

    @Test("System proxy supplies no overrides even with stale custom fields")
    func systemDictionary() throws {
        let config = ProxyConfigurationModel(host: "", port: -1, authEnabled: true)
        #expect(try config.urlSessionProxyDictionary(password: "unused").isEmpty)
    }

    @Test("HTTP supplies both HTTP and HTTPS proxy keys")
    func httpDictionary() throws {
        let config = ProxyConfigurationModel(mode: .http, host: "http://proxy.example", port: 8080, username: "unused")
        let settings = try config.urlSessionProxyDictionary(password: "unused")
        #expect(settings.count == 6)
        #expect(settings[kCFNetworkProxiesHTTPEnable as String] as? Int == 1)
        #expect(settings[kCFNetworkProxiesHTTPProxy as String] as? String == "proxy.example")
        #expect(settings[kCFNetworkProxiesHTTPPort as String] as? Int == 8080)
        #expect(settings[kCFNetworkProxiesHTTPSEnable as String] as? Int == 1)
        #expect(settings[kCFNetworkProxiesHTTPSProxy as String] as? String == "proxy.example")
        #expect(settings[kCFNetworkProxiesHTTPSPort as String] as? Int == 8080)
    }

    @Test("SOCKS5 supplies only SOCKS proxy keys")
    func socksDictionary() throws {
        let config = ProxyConfigurationModel(mode: .socks5, host: "[::1]", port: 1080)
        let settings = try config.urlSessionProxyDictionary(password: "unused")
        #expect(settings.count == 3)
        #expect(settings[kCFNetworkProxiesSOCKSEnable as String] as? Int == 1)
        #expect(settings[kCFNetworkProxiesSOCKSProxy as String] as? String == "::1")
        #expect(settings[kCFNetworkProxiesSOCKSPort as String] as? Int == 1080)
    }

    @Test("Both explicit proxies carry credentials only when authentication is enabled",
          arguments: [ProxyMode.http, .socks5])
    func authenticatedDictionary(_ mode: ProxyMode) throws {
        var config = ProxyConfigurationModel(mode: mode, authEnabled: true, username: " listener ")
        let authenticated = try config.urlSessionProxyDictionary(password: " password ")
        #expect(authenticated[kCFProxyUsernameKey as String] as? String == "listener")
        #expect(authenticated[kCFProxyPasswordKey as String] as? String == " password ")

        let withoutPassword = try config.urlSessionProxyDictionary(password: nil)
        #expect(withoutPassword[kCFProxyUsernameKey as String] as? String == "listener")
        #expect(withoutPassword[kCFProxyPasswordKey as String] == nil)

        config.authEnabled = false
        let unauthenticated = try config.urlSessionProxyDictionary(password: "unused")
        #expect(unauthenticated[kCFProxyUsernameKey as String] == nil)
        #expect(unauthenticated[kCFProxyPasswordKey as String] == nil)
    }
}

@Suite("Model Endpoints")
struct LLMEndpointTests {
    @Test("Resolves OpenAI Responses endpoints without duplicating paths", arguments: [
        ("https://api.openai.com/v1", "https://api.openai.com/v1/responses"),
        (" https://api.openai.com/v1/ ", "https://api.openai.com/v1/responses"),
        ("https://api.openai.com/v1/responses", "https://api.openai.com/v1/responses"),
        ("https://api.openai.com/v1/chat/completions", "https://api.openai.com/v1/responses"),
        ("https://api.deepseek.com", "https://api.deepseek.com/v1/responses"),
        ("https://api.deepseek.com/", "https://api.deepseek.com/v1/responses"),
        ("https://generativelanguage.googleapis.com/v1beta/openai",
         "https://generativelanguage.googleapis.com/v1beta/openai/responses"),
        ("http://localhost:11434", "http://localhost:11434/v1/responses"),
        ("http://localhost:11434/v1/", "http://localhost:11434/v1/responses"),
        ("https://gateway.example/my%2Ftenant/v1/?api-version=42#unused",
         "https://gateway.example/my%2Ftenant/v1/responses?api-version=42"),
        ("https://gateway.example/custom/responses/", "https://gateway.example/custom/responses"),
    ])
    func openAIEndpoints(base: String, expected: String) throws {
        #expect(try LLMEndpointConfig(baseURL: base).resolvedEndpointURL().absoluteString == expected)
    }

    @Test("Resolves Claude-compatible endpoints and preserves custom gateway prefixes", arguments: [
        ("https://api.anthropic.com", "https://api.anthropic.com/v1/messages"),
        ("https://api.anthropic.com/", "https://api.anthropic.com/v1/messages"),
        ("https://api.anthropic.com/v1/messages/", "https://api.anthropic.com/v1/messages"),
        ("https://gateway.example/v1", "https://gateway.example/v1/messages"),
        ("https://gateway.example/v1/", "https://gateway.example/v1/messages"),
        ("https://gateway.example/team/", "https://gateway.example/team/v1/messages"),
        ("https://gateway.example/team/v1", "https://gateway.example/team/v1/messages"),
        ("https://gateway.example/team/messages", "https://gateway.example/team/messages"),
    ])
    func claudeEndpoints(base: String, expected: String) throws {
        let config = LLMEndpointConfig(protocolType: .claudeCompatible, baseURL: base)
        #expect(try config.resolvedEndpointURL().absoluteString == expected)
    }

    @Test("Rejects invalid model URLs", arguments: [
        "", "ftp://api.example.com", "localhost:11434/v1", "https:///v1", "https://",
        "https://bad host/v1", "https://user:pass@api.example.com/v1", "https://%2F/v1", "https://example.com:65536/v1",
    ])
    func invalidEndpoints(_ url: String) {
        #expect(throws: LLMEndpointError.invalidBaseURL) { try LLMEndpointConfig(baseURL: url).resolvedEndpointURL() }
    }

    @Test("Presets provide a model and a resolvable endpoint", arguments: LLMQuickPreset.allCases)
    func presets(_ preset: LLMQuickPreset) throws {
        let config = preset.config
        let endpoint = try config.resolvedEndpointURL()
        #expect(!config.modelName.isEmpty)
        #expect(config.protocolType == (preset == .claude ? .claudeCompatible : .openAICompatible))
        #expect(endpoint.path.hasSuffix(preset == .claude ? "/v1/messages" : "/v1/responses"))
    }
}
