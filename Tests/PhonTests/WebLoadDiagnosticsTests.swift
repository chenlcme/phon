import Foundation
import PhonCore
import Testing

@Suite("Web Load Diagnostics")
struct WebLoadDiagnosticsTests {
    @Test("Ignores only navigation cancellations and policy interruptions", arguments: [
        (NSURLErrorDomain, NSURLErrorCancelled, true),
        ("WebKitErrorDomain", 102, true),
        (NSURLErrorDomain, NSURLErrorCannotConnectToHost, false),
        (NSURLErrorDomain, NSURLErrorTimedOut, false),
        (NSURLErrorDomain, NSURLErrorNotConnectedToInternet, false),
        (NSURLErrorDomain, 102, false),
        ("WebKitErrorDomain", NSURLErrorCancelled, false),
    ])
    func ignoredErrors(domain: String, code: Int, expected: Bool) {
        #expect(WebLoadDiagnostics.shouldIgnoreNavigationError(domain: domain, code: code) == expected)
    }

    @Test("Reload falls back for missing, uncommitted, about or transient OAuth pages", arguments: [
        (false, "https://music.youtube.com/library", true),
        (true, nil as String?, true),
        (true, "about:blank", true),
        (true, "AbOuT:blank", true),
        (true, "https://accounts.google.com/CheckCookie?continue=https%3A%2F%2Fmusic.youtube.com%2F", true),
        (true, "https://accounts.youtube.com/accounts/SetSID", true),
        (true, "https://www.youtube.com/signin_passive", true),
        (true, "https://accounts.google.com/v3/signin", false),
        (true, "https://music.youtube.com/library", false),
    ])
    func reloadFallback(hasCommitted: Bool, address: String?, expected: Bool) {
        let url = address.flatMap { URL(string: $0) }
        #expect(WebLoadDiagnostics.shouldFallbackToStartPageOnReload(
            hasCommittedMainPage: hasCommitted, currentURL: url
        ) == expected)
    }

    @Test("Proxy reload prefers the failed URL", arguments: [false, true])
    func proxyReloadPrefersFailedPage(hasCommitted: Bool) {
        let failedURL = URL(string: "https://music.youtube.com/library")!
        let currentURL = URL(string: "https://music.youtube.com/")!
        #expect(WebLoadDiagnostics.proxyReloadTargetURL(
            failedPageURL: failedURL, hasCommittedMainPage: hasCommitted, currentURL: currentURL
        ) == failedURL)
    }

    @Test("Proxy reload reuses only committed HTTP and HTTPS URLs", arguments: [
        (true, "https://music.youtube.com/library", true),
        (true, "HtTp://music.youtube.com/library", true),
        (false, "https://music.youtube.com/library", false),
        (true, nil as String?, false),
        (true, "about:blank", false),
        (true, "file:///library", false),
        (true, "/library", false),
    ])
    func proxyReloadCurrentPage(hasCommitted: Bool, address: String?, expectsCurrentURL: Bool) {
        let currentURL = address.flatMap { URL(string: $0) }
        #expect(WebLoadDiagnostics.proxyReloadTargetURL(
            failedPageURL: nil, hasCommittedMainPage: hasCommitted, currentURL: currentURL
        ) == (expectsCurrentURL ? currentURL : nil))
    }

    @Test("Technical details include the host only when available", arguments: [
        ("https://name:password@music.youtube.com/library?token=secret#fragment", " · music.youtube.com"),
        ("about:blank", ""),
        (nil as String?, ""),
    ])
    func technicalSummary(address: String?, suffix: String) {
        #expect(WebLoadDiagnostics.technicalSummary(
            domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost,
            failingURL: address.flatMap { URL(string: $0) }
        ) == "NSURLErrorDomain (-1004)\(suffix)")
    }

    @Test("Proxy display normalizes endpoints and omits credentials", arguments: [
        ("127.0.0.1", "127.0.0.1:7890"),
        ("  http://proxy.example.com  ", "proxy.example.com:7890"),
        ("::1", "[::1]:7890"),
        ("socks5://[2001:db8::1]", "[2001:db8::1]:7890"),
        ("user:password@proxy.example.com", "—"),
    ])
    func proxyDisplay(host: String, expected: String) {
        let config = ProxyConfigurationModel(mode: .socks5, host: host, authEnabled: true, username: "user")
        #expect(config.endpointDisplay == expected)
    }
}
