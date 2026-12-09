import Foundation
import PhonCore
#if canImport(XCTest)
import XCTest
typealias NavigationTestCase = XCTestCase
#else
import Testing
class NavigationTestCase {}
#endif

final class NavigationPolicyTests: NavigationTestCase {
    #if !canImport(XCTest)
    @Test
    #endif
    func testMusicAndSignInRedirectsStayInApp() throws {
        for address in [
            "https://music.youtube.com/watch?v=abc", "https://accounts.google.com/v3/signin",
            "https://accounts.youtube.com/accounts/SetSID", "https://consent.youtube.com/",
            "https://consent.google.com/", "https://myaccount.google.com/",
            "https://gds.google.com/", "https://ogs.google.com/",
            "https://www.youtube.com/signin", "https://www.youtube.com/account", "https://www.youtube.com/music",
            "about:blank", "about:blank#popup",
        ] {
            let url = try require(URL(string: address))
            expectEqual(NavigationPolicy.decision(for: url), .allowInApp, address)
        }
        // macOS 14/15 NSURL bridging encodes '#' in opaque about: URLs as '%23'.
        let bridgedAboutPopup = try require(NSURL(string: "about:blank#popup") as URL?)
        expectEqual(NavigationPolicy.decision(for: bridgedAboutPopup), .allowInApp, "NSURL about:blank#popup")
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testOAuthPopupDetection() throws {
        expectEqual(NavigationPolicy.isAuthHost("ACCOUNTS.GOOGLE.COM"), true)
        expectEqual(NavigationPolicy.isAuthHost("accounts.youtube.com"), true)
        expectEqual(NavigationPolicy.isAuthHost("ACCOUNTS.GOOGLE.COM.HK"), true)
        expectEqual(NavigationPolicy.isAuthHost("consent.google.de"), true)
        expectEqual(NavigationPolicy.isAuthHost("accounts.google.com.example.org"), false)
        expectEqual(NavigationPolicy.isAuthHost("accounts.google.co.us"), false)
        expectEqual(NavigationPolicy.isAuthHost("www.google.com.hk"), false)
        expectEqual(NavigationPolicy.isAuthHost("music.youtube.com"), false)

        for address in [
            "https://accounts.google.com/o/oauth2/v2/auth",
            "https://accounts.google.com.hk/", "https://accounts.google.co.jp/",
            "https://accounts.google.co.ve/", "https://consent.google.de/",
            "https://consent.google.com.ua/", "https://id.google.com/", "https://signin.google.com/",
            "https://www.google.com/accounts/SetOSID", "https://www.google.com.hk/accounts/SetSID",
            "https://google.co.jp/CheckCookie", "https://google.com/accounts",
            "https://google.com/ServiceLogin", "https://google.com/SetSID",
            "https://google.com/SetOSID", "https://www.google.co.uk/AccountChooser",
            "https://google.com/SignIn", "https://google.com/v3/signin/identifier",
            "https://google.com/o/oauth2/v2/auth", "https://www.google.com/oauth2",
            "https://www.google.com/consent",
            "https://www.youtube.com/channel_switcher",
            "https://music.youtube.com/consent",
            "https://www.youtube.com/set_cookie", "https://www.youtube.com/signin_passive",
            "https://www.youtube.com/signin_action", "https://www.youtube.com/create_channel",
            "https://www.youtube.com/signin_prompt", "https://www.youtube.com/signin_popup",
            "https://m.youtube.com/signout_action", "https://www.youtube.com/verify_age",
            "https://www.youtube.com/verify_identity", "https://www.youtube.com/SetSID",
            "https://www.youtube.com/SetOSID", "https://www.youtube.com/CheckCookie",
            "https://www.youtube.com/post_login", "https://www.youtube.com/gaia_link",
            "https://www.youtube.com/reauth",
        ] {
            let url = try require(URL(string: address))
            expectEqual(NavigationPolicy.isAuthURL(url), true, address)
            expectEqual(NavigationPolicy.decision(for: url), .allowInApp, address)
            expectEqual(NavigationPolicy.decision(for: url, opensNewWindow: true), .openAuthPopup, address)
        }
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testExternalTopLevelLinks() throws {
        for address in [
            "https://example.org", "https://support.google.com/youtubemusic/",
            "https://www.youtube.com/watch?v=abc", "https://www.youtube.com/accounting",
            "https://accounts.google.com.example.org/", "https://music.youtube.com@example.org/",
            "https://fonts.gstatic.com/file", "https://notyoutube.com/signin",
            "https://accounts.google.co.jp.example.org/", "https://consent.google.zz/",
            "https://accounts.google.com.jp/", "https://accounts.google.co.us/",
            "https://user:password@accounts.google.co.jp/",
            "https://www.google.com.example.org/accounts/SetSID",
            "https://google.com/", "https://www.google.com/search?q=test", "https://www.google.com.hk/",
            "https://www.google.com/maps", "https://www.google.com/policies",
            "https://google.co.jp/CheckCookieStatus", "https://google.com/accounts-help",
            "https://google.com/accounts/../search", "https://google.com/accounts/%2e%2e/search",
            "https://google.com/accounts%2fSetSID", "https://support.google.com/accounts/SetSID",
            "https://www.youtube.com/signing", "https://www.youtube.com/verify",
        ] {
            let url = try require(URL(string: address))
            expectEqual(NavigationPolicy.isAuthURL(url), false, address)
            expectEqual(NavigationPolicy.decision(for: url), .openExternalBrowser, address)
            expectEqual(
                NavigationPolicy.decision(for: url, opensNewWindow: true),
                .openExternalBrowser, address
            )
        }
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testTransientAuthRedirects() throws {
        for address in [
            "https://accounts.google.com/CheckCookie?continue=https%3A%2F%2Fmusic.youtube.com%2F#fragment",
            "https://accounts.youtube.com/accounts/SetSID",
            "https://accounts.google.co.jp/accounts/CheckCookie",
            "https://www.google.com.hk/Accounts/SetOSID/",
            "https://www.youtube.com/set_cookie",
            "https://www.youtube.com/signin_action",
            "https://www.youtube.com/signin_passive",
        ] {
            let url = try require(URL(string: address))
            expectEqual(NavigationPolicy.isTransientAuthRedirectURL(url), true, address)
        }
        for address in [
            "https://accounts.google.com/ServiceLogin", "https://accounts.google.com/v3/signin",
            "https://www.youtube.com/signin_prompt", "https://www.youtube.com/create_channel",
            "https://accounts.youtube.com/accounts/SetSIDStatus",
            "https://accounts.youtube.com/accounts/SetSID/next",
            "https://www.youtube.com/watch?next=/signin_passive",
            "https://accounts.google.com.example.org/CheckCookie", "https://notyoutube.com/set_cookie",
            "https://support.google.com/accounts/SetOSID", "ftp://accounts.google.com/CheckCookie",
        ] {
            let url = try require(URL(string: address))
            expectEqual(NavigationPolicy.isTransientAuthRedirectURL(url), false, address)
        }
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testRedirectsOnlyAuthLandingsToMusic() throws {
        let authURL = try require(URL(string: "https://www.google.com.hk/accounts/SetSID"))
        for address in [
            "https://youtube.com", "https://www.youtube.com/?feature=sign_in#home",
            "https://www.youtube.com/feed/subscriptions", "https://m.youtube.com/feed/history",
        ] {
            let url = try require(URL(string: address))
            expectEqual(NavigationPolicy.shouldRedirectAuthLandingToMusic(from: authURL, to: url), true, address)
            expectEqual(NavigationPolicy.decision(for: url), .openExternalBrowser, address)
        }
        for address in [
            "https://music.youtube.com/", "https://www.youtube.com/watch?v=abc",
            "https://www.youtube.com/signin_passive", "https://m.youtube.com/accounts/SetSID",
            "https://www.youtube.com/feedback", "https://www.youtube.com/feed/../watch",
            "https://kids.youtube.com/", "https://www.youtube.com.example.org/",
            "https://user@www.youtube.com/", "https://google.com/",
        ] {
            let url = try require(URL(string: address))
            expectEqual(NavigationPolicy.shouldRedirectAuthLandingToMusic(from: authURL, to: url), false, address)
        }

        let landingURL = try require(URL(string: "https://www.youtube.com/"))
        for address in ["https://music.youtube.com/", "https://www.google.com/", "https://notyoutube.com/signin"] {
            let url = try require(URL(string: address))
            expectEqual(NavigationPolicy.shouldRedirectAuthLandingToMusic(from: url, to: landingURL), false, address)
        }
        expectEqual(NavigationPolicy.shouldRedirectAuthLandingToMusic(from: nil, to: landingURL), false)
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testEmbeddedResourcesAreKeptInWebKit() throws {
        let url = try require(URL(string: "https://www.gstatic.com/identity/index.html"))
        expectEqual(NavigationPolicy.decision(for: url, isMainFrame: false), .allowInApp)
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testRestorableMusicURLsExcludeRedirectsAndAuthentication() throws {
        let library = try require(URL(string: "https://music.youtube.com/library"))
        expectEqual(NavigationPolicy.isRestorableMusicURL(library), true)
        for address in [
            "https://music.youtube.com/signin", "https://music.youtube.com/redirect",
            "https://music.youtube.com/signin_passive", "https://music.youtube.com/set_cookie",
            "http://music.youtube.com/", "https://music.youtube.com.example.org/",
        ] {
            expectEqual(NavigationPolicy.isRestorableMusicURL(try require(URL(string: address))), false, address)
        }
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testCleanTrackURLRejectsUnsafeIDs() {
        expectEqual(
            NavigationPolicy.cleanTrackURL(videoId: "aBC_0-123xy")?.absoluteString,
            "https://music.youtube.com/watch?v=aBC_0-123xy"
        )
        for value in ["", "a&si=b", "abc/def", "abc#def", "a b", "é", "a%2Db"] {
            expectEqual(NavigationPolicy.cleanTrackURL(videoId: value), nil, value)
        }
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testExtractVideoIDDiscardsTrackingAndPlaylistParameters() throws {
        let url = try require(URL(string:
            "https://music.youtube.com/watch?si=track-token&v=aBC_0-123xy&feature=share&list=PLabc"
        ))
        let videoID = try require(NavigationPolicy.extractVideoID(from: url))
        expectEqual(videoID, "aBC_0-123xy")
        expectEqual(
            NavigationPolicy.cleanTrackURL(videoId: videoID)?.absoluteString,
            "https://music.youtube.com/watch?v=aBC_0-123xy"
        )
        let shortURL = try require(URL(string: "https://youtu.be/aBC_0-123xy?si=track-token"))
        expectEqual(NavigationPolicy.extractVideoID(from: shortURL), videoID)
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testExtractVideoIDRejectsAmbiguousAndUnrelatedURLs() throws {
        for address in [
            "https://example.org/watch?v=abc", "https://music.youtube.com/browse?v=abc",
            "https://music.youtube.com/watch?v=abc&v=def",
            "https://music.youtube.com/watch?v=abc%26def",
        ] {
            expectEqual(NavigationPolicy.extractVideoID(from: try require(URL(string: address))), nil, address)
        }
    }
}

// Apple's Command Line Tools ship Swift Testing. XCTest is used when its
// framework is installed, with the same cases and inputs in either runner.
private func expectEqual<T: Equatable>(
    _ actual: T, _ expected: T, _ context: String = "",
    file: StaticString = #filePath, fileID: String = #fileID, line: Int = #line, column: Int = #column
) {
    #if canImport(XCTest)
    XCTAssertEqual(actual, expected, context, file: file, line: UInt(line))
    #else
    #expect(actual == expected, Comment(rawValue: context), sourceLocation: SourceLocation(
        fileID: fileID, filePath: String(describing: file), line: line, column: column
    ))
    #endif
}

private func require<T>(
    _ value: T?, file: StaticString = #filePath, fileID: String = #fileID,
    line: Int = #line, column: Int = #column
) throws -> T {
    #if canImport(XCTest)
    return try XCTUnwrap(value, file: file, line: UInt(line))
    #else
    return try #require(value, sourceLocation: SourceLocation(
        fileID: fileID, filePath: String(describing: file), line: line, column: column
    ))
    #endif
}
