import CFNetwork
import Foundation
import PhonCore

enum AppResources {
    static let bundleName = AppIdentity.resourceBundleName

    // The generated SwiftPM accessor can trap if neither of its built-in paths
    // exists. Find the installed resource bundle before accessing it.
    static let bundle: Bundle = {
        if let resourceURL = Bundle.main.resourceURL,
           let installed = Bundle(url: resourceURL.appendingPathComponent(bundleName)) {
            return installed
        }
        if Bundle.main.bundleURL.pathExtension == "app" { return .main }
        return .module
    }()

    static let mediaSessionSource = script(named: "media-session")
    static let playbackPrebufferSource = script(named: "playback-prebuffer")
    static let bridgeSource = script(named: "bridge-core")
    static let audioEngineSource = script(named: "audio-engine")
    static let playlistAPISource = script(named: "playlist-api")
    static let headphoneProfilesData: Data? = {
        guard let url = bundle.url(forResource: "headphone_profiles", withExtension: "json", subdirectory: "Audio")
        else { return nil }
        return try? Data(contentsOf: url)
    }()
    static let autoEQLicenseText: String? = {
        guard let url = bundle.url(forResource: "AutoEq-LICENSE", withExtension: "txt", subdirectory: "Audio")
        else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }()

    private static func script(named name: String) -> String? {
        guard let url = bundle.url(forResource: name, withExtension: "js", subdirectory: "Scripts")
        else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static func verificationError(expectedBundlePath: String?) -> String? {
        if let expectedBundlePath {
            let expected = URL(fileURLWithPath: expectedBundlePath).resolvingSymlinksInPath().path
            let actual = bundle.bundleURL.resolvingSymlinksInPath().path
            guard expected == actual else {
                return "Bundle path mismatch: expected \(expected), got \(actual)"
            }
        }
        guard mediaSessionSource?.contains("setActionHandler") == true else { return "Missing or invalid Scripts/media-session.js" }
        guard playbackPrebufferSource?.contains("window.__ytmPrebuffer") == true else { return "Missing or invalid Scripts/playback-prebuffer.js" }
        guard bridgeSource?.contains("window.__ytmNative") == true else { return "Missing or invalid Scripts/bridge-core.js" }
        guard audioEngineSource?.contains("createMediaElementSource") == true else { return "Missing or invalid Scripts/audio-engine.js" }
        guard playlistAPISource?.contains("async handleRequest") == true else { return "Missing or invalid Scripts/playlist-api.js" }
        guard autoEQLicenseText?.contains("MIT License") == true else { return "Missing or invalid Audio/AutoEq-LICENSE.txt" }
        guard let headphoneProfilesData,
              let library = try? HeadphoneLibrary(builtInData: headphoneProfilesData),
              library.builtInProfiles.count >= 18,
              Set(library.builtInProfiles.map(\.id)).count == library.builtInProfiles.count,
              library.builtInProfiles.allSatisfy({ profile in
                  profile.isBuiltIn && (1...12).contains(profile.filters.count) && profile.filters.allSatisfy {
                      (20...20000).contains($0.frequency) && (-24...24).contains($0.gain) && (0.1...20).contains($0.q)
                  }
              })
        else { return "Missing or invalid Audio/headphone_profiles.json" }
        for (name, id) in [("Bose QC45", "bose-qc45"), ("AirPods Pro", "airpods-pro-2"),
                           ("WH-1000XM5", "sony-xm5"), ("MacBook Pro Speakers", "mbp-speakers")] {
            guard library.bestMatch(forDeviceName: name)?.id == id else {
                return "Headphone profile match failed for \(name)"
            }
        }
        for (language, playback, studio) in [("en", "Playback", "Audio Studio"), ("zh-Hans", "播放", "音效工作室")] {
            // SwiftPM's native (llbuild) backend lowercases BCP-47 .lproj directories (e.g. zh-hans.lproj),
            // whereas Swift Build preserves casing (zh-Hans.lproj). Resolve via Bundle.preferredLocalizations.
            let resolved = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: [language]).first
            guard let resolved,
                  resolved.caseInsensitiveCompare(language) == .orderedSame,
                  let url = bundle.url(forResource: resolved, withExtension: "lproj"),
                  let localizedBundle = Bundle(url: url)
            else {
                return "Missing localization bundle for \(language) (available: \(bundle.localizations.joined(separator: ", ")))"
            }
            guard localizedBundle.localizedString(forKey: "playback", value: nil, table: nil) == playback,
                  localizedBundle.localizedString(forKey: "audioStudio", value: nil, table: nil) == studio
            else {
                return "Unexpected core localized strings for \(language)"
            }
            if let missingKey = L10n.Key.allCases.first(where: { key in
                localizedBundle.localizedString(forKey: key.rawValue, value: nil, table: nil) == key.rawValue
            }) {
                return "Missing localized string for key '\(missingKey.rawValue)' in \(language)"
            }
        }
        return nil
    }

    static func verify(expectedBundlePath: String?) -> Bool {
        verificationError(expectedBundlePath: expectedBundlePath) == nil
    }
}

enum L10n {
    enum Key: String, CaseIterable {
        case appName, about, checkForUpdates, buyCoffee, settings, hideApp, hideOthers, showAll, quit
        case aboutTagline, aboutDisclaimer, aboutVersion, aboutGitHub, aboutReleases
        case aboutLicenses, aboutLicensesTitle, aboutPrimaryLicenseHeading, aboutPrimaryLicenseBody
        case aboutThirdPartyHeading, aboutSupportCoffee, aboutSupportAfdian, aboutSupportGitHub
        case edit, undo, redo, cut, copy, paste, selectAll
        case view, reload, goBack, goForward, search, zoomIn, zoomOut, resetZoom, fullScreen
        case playback, play, pause, playPause, next, previous, like, copyCleanLink
        case nowPlaying, noTrack, trackTitle
        case sleepTimer, sleepRemaining, sleepOff, sleepMinutes, sleepEndOfTrack
        case audio, audioStudio, openAudioStudio, ai, aiAssistant
        case window, close, minimize, windowZoom, bringAllToFront, showMainWindow
        case showTitlebarTrack, resumeLastPage, keepAlive, signIn, resourcesMissing, ok
        case audioMaster, bypassCompare, bypassShort, smartSound, smartShort, smartBadgePreset, customEQ
        case smartGenreMatched, smartGenreMatchedOnly, smartGenreResolving, smartGenreAnalyzing, smartGenreIdle
        case headphoneCalibration, headphoneProfile, noProfile, builtIn, imported, importEQ, deleteProfile
        case importedProfile, deletedProfile, invalidEQ, invalidEQEncoding, oversizedEQ, tooManyFilters, profileFileError
        case preamp, limiterActive, audioUnavailable
        case audioPermissionRequired, openSystemSettings, audioRetry
        case styleEQ, manualPreset, presetFollowSmart, presetFollowSmartMatched, resetFlat, stereoWidth, loudnessLeveling
        case presetCategoryEssentials, presetCategoryPopVocal, presetCategoryRockIndie
        case presetCategoryElectronicBeats, presetCategorySoulJazz, presetCategoryAcousticInstrumental
        case presetFlat, presetVocal, presetBassBoost, presetLiveStage, presetLateNight
        case presetPop, presetBallad, presetAnime, presetLatin
        case presetRock, presetAlternative, presetMetal
        case presetElectronic, presetDance, presetHipHop, presetReggae
        case presetRnB, presetFunk, presetJazz, presetBlues
        case presetAcoustic, presetClassical, presetSoundtrack, presetAmbient, presetSpokenWord
        case intensity, intensitySubtle, intensityBalanced, intensityVivid
        case vibeBalanced, vibePopVocal, vibeElectronicBass, vibeAcousticJazz, vibeRockDense
        case outputUnknown, wiredHeadphones, autoBadge, autoSwitchDevice, pauseOnDisconnect, ambientGlow
        case settingsTitle, settingsGeneral, settingsNetwork, settingsAI, settingsPlayback, settingsAppearance, settingsStorage
        case autoRecoverNetwork, language, followSystem, storageHelp, clearCache, cacheCleared, resetSignInSession
        case resetSignInConfirmation, resetSignInConfirmButton, signInReset, cancel
        case proxyMode, proxySystem, proxyHTTP, proxySOCKS5, proxySystemHelp, proxyAppHelp
        case proxyServer, proxyHost, proxyPort, proxyAuth, proxyUsername, proxyPassword, proxyPasswordHelp
        case testConnection, applyAndReload, proxyApplied, invalidProxyHost, invalidProxyPort, missingProxyUsername
        case webLoading, webLoadingSlow, webLoadFailed, webProcessTerminated, webRetry, webNetworkProxySettings
        case webCurrentProxy, webCustomProxyHint, webSystemProxyHint, webUseSystemAndRetry, webSystemProxySwitchFailed
        case openAICompatible, claudeCompatible, modelProtocol, modelEndpoint, modelConfiguration
        case presetOpenAI, presetClaude, presetDeepSeek, presetOllama
        case modelBaseURL, modelAPIKey, modelAPIKeyHelp, showAPIKey, hideAPIKey, modelName, modelUseProxy
        case testModelConnection, saveConfig, configSaved, invalidModelURL, missingModelName
        case testingConnection, connectionOK, keychainError, connectionInvalidResponse, connectionHTTPStatus
        case connectionUnauthorized, connectionForbidden, connectionNotFound, connectionProxyAuth, connectionRateLimited
        case connectionTimedOut, connectionOffline, connectionHostUnreachable, connectionTLSFailure, connectionProxyTunnel
        case aiResetChat, aiCloseDrawer, aiTargetPlaylist, aiNoPlaylistSelected, aiRefreshPlaylists
        case aiNoPlaylists, aiSignInHint, aiIntro, aiStarterSimilar, aiStarterAmbient
        case aiStarterCleanup, aiStarterReorder, aiThinking, aiStop, aiStopped
        case aiComposerPlaceholder, aiSend, aiAudition, aiPauseAudition, aiAdd
        case aiAdded, aiAddAll, aiAllAdded, aiPlay, aiPause, aiReplay, aiPlayAll, aiResumeAll, aiPauseAll
        case aiDryRun, aiDiffTarget, aiNewPlaylist
        case aiDiffAdd, aiDiffRemove, aiDiffMove, aiMoveBefore, aiMoveToEnd
        case aiSelectedCount, aiConfirmDiff, aiDiffApplied, aiToolCurrentTrack, aiToolPlaylists
        case aiToolPlaylistTracks, aiToolSearch, aiToolDiff, aiHTTPError, aiMalformedToolArguments
        case aiToolLoopExceeded, aiInvalidToolArguments, aiPageUnavailable, aiPlaylistPermission, aiPlaylistRequestFailed
        case aiPlaylistChanged, aiWriteUnconfirmed, aiDiffWriteUnconfirmed, aiPlaylistPosition
    }

    static func text(_ key: Key) -> String {
        AppResources.bundle.localizedString(forKey: key.rawValue, value: nil, table: nil)
    }

    static func format(_ key: Key, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: .current, arguments: arguments)
    }

    static func settingsError(_ error: any Error) -> String {
        switch error {
        case ProxyValidationError.invalidHost: text(.invalidProxyHost)
        case ProxyValidationError.invalidPort: text(.invalidProxyPort)
        case ProxyValidationError.missingUsername: text(.missingProxyUsername)
        case LLMEndpointError.invalidBaseURL: text(.invalidModelURL)
        case SettingsError.missingModel: text(.missingModelName)
        case SettingsError.keychain, is KeychainStore.StoreError: text(.keychainError)
        case SettingsError.invalidResponse: text(.connectionInvalidResponse)
        case SettingsError.httpStatus(401): text(.connectionUnauthorized)
        case SettingsError.httpStatus(403): text(.connectionForbidden)
        case SettingsError.httpStatus(404): text(.connectionNotFound)
        case SettingsError.httpStatus(407): text(.connectionProxyAuth)
        case SettingsError.httpStatus(429): text(.connectionRateLimited)
        case SettingsError.httpStatus(let status): format(.connectionHTTPStatus, status)
        case let error as URLError:
            switch error.code {
            case .timedOut: text(.connectionTimedOut)
            case .notConnectedToInternet, .networkConnectionLost: text(.connectionOffline)
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: text(.connectionHostUnreachable)
            case .secureConnectionFailed: text(.connectionTLSFailure)
            default: error.localizedDescription
            }
        default:
            proxyConnectionError(error as NSError) ?? error.localizedDescription
        }
    }

    private static func proxyConnectionError(_ error: NSError) -> String? {
        guard error.domain == kCFErrorDomainCFNetwork as String, let code = CFNetworkErrors(rawValue: Int32(clamping: error.code))
        else { return nil }
        switch code {
        case .cfErrorHTTPProxyConnectionFailure, .cfErrorHTTPSProxyConnectionFailure: return text(.connectionProxyTunnel)
        default: return nil
        }
    }
}

extension StylePresetCategory {
    var titleKey: L10n.Key {
        switch self {
        case .essentials: .presetCategoryEssentials
        case .popAndVocal: .presetCategoryPopVocal
        case .rockAndIndie: .presetCategoryRockIndie
        case .electronicAndBeats: .presetCategoryElectronicBeats
        case .soulAndJazz: .presetCategorySoulJazz
        case .acousticAndInstrumental: .presetCategoryAcousticInstrumental
        }
    }
}

extension StylePresetID {
    var titleKey: L10n.Key {
        switch self {
        case .flat: .presetFlat
        case .vocal: .presetVocal
        case .bassBoost: .presetBassBoost
        case .liveStage: .presetLiveStage
        case .lateNight: .presetLateNight
        case .pop: .presetPop
        case .ballad: .presetBallad
        case .anime: .presetAnime
        case .latin: .presetLatin
        case .rock: .presetRock
        case .alternative: .presetAlternative
        case .metal: .presetMetal
        case .electronic: .presetElectronic
        case .dance: .presetDance
        case .hipHop: .presetHipHop
        case .reggae: .presetReggae
        case .rnb: .presetRnB
        case .funk: .presetFunk
        case .jazz: .presetJazz
        case .blues: .presetBlues
        case .acoustic: .presetAcoustic
        case .classical: .presetClassical
        case .soundtrack: .presetSoundtrack
        case .ambient: .presetAmbient
        case .spokenWord: .presetSpokenWord
        }
    }
}

extension SmartIntensity {
    var titleKey: L10n.Key {
        switch self {
        case .subtle: .intensitySubtle
        case .balanced: .intensityBalanced
        case .vivid: .intensityVivid
        }
    }
}
