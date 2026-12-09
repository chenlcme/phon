import Foundation

public enum WebLoadDiagnostics {
    public static func shouldIgnoreNavigationError(domain: String, code: Int) -> Bool {
        (domain == NSURLErrorDomain && code == NSURLErrorCancelled)
            || (domain == "WebKitErrorDomain" && code == 102)
    }

    public static func shouldFallbackToStartPageOnReload(hasCommittedMainPage: Bool, currentURL: URL?) -> Bool {
        guard hasCommittedMainPage, let currentURL else { return true }
        return currentURL.scheme?.lowercased() == "about" || NavigationPolicy.isTransientAuthRedirectURL(currentURL)
    }

    public static func proxyReloadTargetURL(failedPageURL: URL?, hasCommittedMainPage: Bool,
                                            currentURL: URL?) -> URL? {
        if let failedPageURL { return failedPageURL }
        guard hasCommittedMainPage, let currentURL, let scheme = currentURL.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return currentURL
    }

    public static func technicalSummary(domain: String, code: Int, failingURL: URL?) -> String {
        let summary = "\(domain) (\(code))"
        guard let host = failingURL?.host(), !host.isEmpty else { return summary }
        return "\(summary) · \(host)"
    }
}
