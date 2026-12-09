import Foundation

enum AppIdentity {
    static let appName = "Phon"
    static let defaultBundleID = "io.github.chenlcme.phon"

    static let bundleID: String = {
        if let id = Bundle.main.bundleIdentifier, !id.isEmpty, id != "com.apple.dt.xctest.tool" {
            return id
        }
        return defaultBundleID
    }()

    static let logSubsystem = bundleID
    static let appSupportDirectoryName = "Phon"
    static let mainWindowAutosaveName = "PhonMainWindow"
    static let resourceBundleName = "Phon_Phon.bundle"

    static let repositoryURL = URL(string: "https://github.com/chenlcme/phon")!
    static let releasesURL = URL(string: "https://github.com/chenlcme/phon/releases")!
    static let licenseURL = URL(string: "https://github.com/chenlcme/phon/blob/main/LICENSE")!

    /// Optional voluntary sponsorship ("Buy me a coffee") URLs.
    /// Leave nil to keep sponsorship UI hidden; set any URL to enable it automatically.
    struct SupportLink: Identifiable, Sendable {
        let id: String
        let titleKey: L10n.Key
        let url: URL
    }

    static let buyMeACoffeeURL: URL? = nil
    static let afdianURL: URL? = nil
    static let githubSponsorsURL: URL? = nil

    static var supportLinks: [SupportLink] {
        var links: [SupportLink] = []
        if let url = buyMeACoffeeURL {
            links.append(SupportLink(id: "buy-me-a-coffee", titleKey: .aboutSupportCoffee, url: url))
        }
        if let url = afdianURL {
            links.append(SupportLink(id: "afdian", titleKey: .aboutSupportAfdian, url: url))
        }
        if let url = githubSponsorsURL {
            links.append(SupportLink(id: "github-sponsors", titleKey: .aboutSupportGitHub, url: url))
        }
        return links
    }

    static var versionDisplay: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let build, !build.isEmpty, build != short {
            return "\(short) (\(build))"
        }
        return short
    }

    static func queueLabel(_ suffix: String) -> String {
        "\(bundleID).\(suffix)"
    }
}
