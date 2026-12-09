import Foundation

public struct HeadphoneLibrary: Sendable {
    public let builtInProfiles: [HeadphoneProfile]
    public var customProfiles: [HeadphoneProfile]

    public var profiles: [HeadphoneProfile] { builtInProfiles + customProfiles }

    public init(builtInData: Data, customProfiles: [HeadphoneProfile] = []) throws {
        builtInProfiles = try JSONDecoder().decode([HeadphoneProfile].self, from: builtInData)
        self.customProfiles = customProfiles
    }

    public func bestMatch(forDeviceName deviceName: String) -> HeadphoneProfile? {
        let name = Self.normalized(deviceName)
        // Prefer the longest matching alias so model generations and variants
        // win over generic device labels. Library order breaks equal scores.
        var best: (profile: HeadphoneProfile, score: Int)?
        for profile in profiles {
            let score = profile.matchKeywords.lazy.map(Self.normalized)
                .filter { !$0.isEmpty && name.contains($0) }.map(\.count).max() ?? 0
            if score > (best?.score ?? 0) { best = (profile, score) }
        }
        return best?.profile
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                      locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }
}
