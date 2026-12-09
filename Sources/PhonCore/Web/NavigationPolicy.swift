import Foundation

public enum NavigationDecision: Equatable, Sendable {
    case allowInApp
    case openAuthPopup
    case openExternalBrowser
}

public enum NavigationPolicy {
    public static let musicHost = "music.youtube.com"

    private static let authHosts: Set<String> = [
        "accounts.google.com", "accounts.youtube.com",
        "consent.google.com", "consent.youtube.com",
        "myaccount.google.com", "gds.google.com", "ogs.google.com",
        "id.google.com", "signin.google.com",
    ]

    // Country-code entries from https://www.google.com/supported_domains.
    // Match exact domains; a two-letter suffix alone does not establish ownership.
    private static let googleDomains: Set<String> = Set([
        "com",
        "ad", "ae", "al", "am", "as", "at", "az", "ba", "be", "bf", "bg", "bi", "bj", "bs", "bt", "by",
        "ca", "cd", "cf", "cg", "ch", "ci", "cl", "cm", "cn", "cv", "cz", "de", "dj", "dk", "dm", "dz",
        "ee", "es", "fi", "fm", "fr", "ga", "ge", "gg", "gl", "gm", "gr", "gy", "hn", "hr", "ht", "hu",
        "ie", "im", "iq", "is", "it", "je", "jo", "kg", "ki", "kz", "la", "li", "lk", "lt", "lu", "lv",
        "md", "me", "mg", "mk", "ml", "mn", "mu", "mv", "mw", "ne", "nl", "no", "nr", "nu", "pl", "pn",
        "ps", "pt", "ro", "rs", "ru", "rw", "sc", "se", "sh", "si", "sk", "sm", "sn", "so", "sr", "st",
        "td", "tg", "tl", "tm", "tn", "to", "tt", "vu", "ws",
        "co.ao", "co.bw", "co.ck", "co.cr", "co.id", "co.il", "co.in", "co.jp", "co.ke", "co.kr",
        "co.ls", "co.ma", "co.mz", "co.nz", "co.th", "co.tz", "co.ug", "co.uk", "co.uz", "co.ve",
        "co.vi", "co.za", "co.zm", "co.zw",
        "com.af", "com.ag", "com.ar", "com.au", "com.bd", "com.bh", "com.bn", "com.bo", "com.br",
        "com.bz", "com.co", "com.cu", "com.cy", "com.do", "com.ec", "com.eg", "com.et", "com.fj",
        "com.gh", "com.gi", "com.gt", "com.hk", "com.jm", "com.kh", "com.kw", "com.lb", "com.ly",
        "com.mm", "com.mt", "com.mx", "com.my", "com.na", "com.ng", "com.ni", "com.np", "com.om",
        "com.pa", "com.pe", "com.pg", "com.ph", "com.pk", "com.pr", "com.py", "com.qa", "com.sa",
        "com.sb", "com.sg", "com.sl", "com.sv", "com.tj", "com.tr", "com.tw", "com.ua", "com.uy",
        "com.vc", "com.vn",
    ].map { "google." + $0 })

    private static let googleAuthPathPrefixes = [
        "/accounts", "/servicelogin", "/checkcookie", "/setsid", "/setosid", "/accountchooser",
        "/signin", "/v3/signin", "/o/oauth2", "/oauth2", "/consent",
    ]

    private static let youTubeAuthPathPrefixes = [
        "/account", "/accounts", "/signin", "/sign-in", "/login", "/logout",
        "/signout", "/oauth", "/oauth2", "/consent", "/select_site", "/channel_switcher",
        "/set_cookie", "/setsid", "/setosid", "/checkcookie", "/create_channel",
        "/post_login", "/gaia_link", "/reauth",
    ]

    private static let transientAuthPaths: Set<String> = [
        "/checkcookie", "/setsid", "/setosid", "/set_cookie", "/signin_action", "/signin_passive",
    ]

    public static func isAuthHost(_ host: String) -> Bool {
        let host = host.lowercased()
        if authHosts.contains(host) { return true }

        let labels = host.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        return labels.count == 2 && (labels[0] == "accounts" || labels[0] == "consent")
            && googleDomains.contains(String(labels[1]))
    }

    public static func isAuthURL(_ url: URL) -> Bool {
        guard let host = webHost(of: url) else { return false }
        if isAuthHost(host) { return true }
        guard let path = pathForMatching(in: url) else { return false }

        let googleDomain = host.hasPrefix("www.") ? String(host.dropFirst("www.".count)) : host
        if googleDomains.contains(googleDomain) {
            return googleAuthPathPrefixes.contains { matchesPath(path, prefix: $0) }
        }
        guard isYouTubeHost(host) else { return false }
        return youTubeAuthPathPrefixes.contains { matchesPath(path, prefix: $0) }
            || ["/signin_", "/signout_", "/verify_"].contains { path.hasPrefix($0) }
    }

    public static func isTransientAuthRedirectURL(_ url: URL) -> Bool {
        guard isAuthURL(url), var path = pathForMatching(in: url) else { return false }
        if path.hasSuffix("/") { path.removeLast() }
        if path.hasPrefix("/accounts/") { path.removeFirst("/accounts".count) }
        return transientAuthPaths.contains(path)
    }

    public static func shouldRedirectAuthLandingToMusic(from currentURL: URL?, to targetURL: URL) -> Bool {
        guard let currentURL, isAuthURL(currentURL),
              let host = webHost(of: targetURL), ["youtube.com", "www.youtube.com", "m.youtube.com"].contains(host),
              let path = pathForMatching(in: targetURL), !isAuthURL(targetURL) else { return false }

        return path.isEmpty || path == "/" || path.hasPrefix("/feed/")
    }

    public static func decision(
        for url: URL,
        opensNewWindow: Bool = false,
        isMainFrame: Bool = true
    ) -> NavigationDecision {
        if isAboutBlank(url) {
            return .allowInApp
        }

        // WebKit keeps embedded documents and player frames in the existing view.
        // Resource requests for images and scripts do not reach this delegate.
        if !isMainFrame { return .allowInApp }

        guard let host = webHost(of: url) else {
            return .openExternalBrowser
        }

        if isAuthURL(url) {
            return opensNewWindow ? .openAuthPopup : .allowInApp
        }
        if host == musicHost || (isYouTubeHost(host) && matchesPath(url.path, prefix: "/music")) {
            return .allowInApp
        }
        return .openExternalBrowser
    }

    public static func isRestorableMusicURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https"
            && webHost(of: url) == musicHost
            && !isAuthURL(url)
            && !matchesPath(url.path.lowercased(), prefix: "/redirect")
    }

    public static func cleanTrackURL(videoId: String) -> URL? {
        guard isSafeVideoID(videoId) else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = musicHost
        components.path = "/watch"
        components.queryItems = [URLQueryItem(name: "v", value: videoId)]
        return components.url
    }

    public static func extractVideoID(from url: URL) -> String? {
        guard let host = webHost(of: url) else { return nil }
        let candidate: String?
        if host == "youtu.be" {
            let segments = url.path.split(separator: "/")
            candidate = segments.count == 1 ? String(segments[0]) : nil
        } else if isYouTubeHost(host), url.path == "/watch" {
            let matches = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.filter { $0.name == "v" } ?? []
            candidate = matches.count == 1 ? matches[0].value : nil
        } else {
            candidate = nil
        }
        guard let candidate, isSafeVideoID(candidate) else { return nil }
        return candidate
    }

    private static func isAboutBlank(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "about" else { return false }
        let raw = url.absoluteString.dropFirst("about:".count)
        let decoded = raw.removingPercentEncoding ?? String(raw)
        let target = decoded.prefix { $0 != "?" && $0 != "#" }
        return target.lowercased() == "blank"
    }

    private static func webHost(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.user == nil, url.password == nil else { return nil }
        return url.host?.lowercased()
    }

    private static func isYouTubeHost(_ host: String) -> Bool {
        host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    private static func pathForMatching(in url: URL) -> String? {
        let path = url.path(percentEncoded: true).lowercased()
        guard let decoded = path.removingPercentEncoding,
              !decoded.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { return nil }
        return path
    }

    private static func matchesPath(_ path: String, prefix: String) -> Bool {
        path == prefix || path.hasPrefix(prefix + "/")
    }

    private static func isSafeVideoID(_ videoId: String) -> Bool {
        !videoId.isEmpty && videoId.utf8.allSatisfy {
            switch $0 {
            case 48...57, 65...90, 97...122, 45, 95: true
            default: false
            }
        }
    }
}
