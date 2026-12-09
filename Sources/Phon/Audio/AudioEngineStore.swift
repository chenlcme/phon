import Foundation
import PhonCore
import Observation
import os

enum AudioEngineStatus: Equatable {
    case idle, probing, active, permissionRequired, unavailable
}

@MainActor
protocol AudioProcessingBackend: AnyObject {
    func updateConfiguration(_ config: AudioConfiguration, headphone: HeadphoneProfile?,
                             smartPreset: StylePresetID?, needsAudioFallback: Bool)
    func setPlaying(_ isPlaying: Bool)
    func setTelemetryEnabled(_ enabled: Bool)
    func notifyTrackChanged()
    func handleSystemWake()
    func handleAppDidBecomeActive()
    func retry()
    func shutdown()
}

@MainActor @Observable
final class AudioEngineStore {
    static let autoSwitchDeviceKey = "autoSwitchDevice"
    static let pauseOnDisconnectKey = "pauseOnDisconnect"
    static let ambientGlowKey = "ambientGlow"

    private static let configKey = "audioConfiguration"
    private static let bindingsKey = "audioDeviceBindings"
    nonisolated private static let maxFilters = 12
    private static let log = Logger(subsystem: AppIdentity.logSubsystem, category: "AudioStudio")

    private(set) var config: AudioConfiguration
    private(set) var telemetry = AudioTelemetry()
    private(set) var sampleRate = 48000.0
    private(set) var audioAttached: Bool?
    private(set) var engineStatus = AudioEngineStatus.idle
    private(set) var library: HeadphoneLibrary
    private(set) var deviceBindings: [String: DeviceCalibrationBinding]
    private(set) var activeOutputDevice: AudioOutputDevice?
    private(set) var smartGenreMatch: TrackGenreMatch?
    private(set) var isResolvingGenre = false
    var profileFeedback: ProfileFeedback?

    @ObservationIgnored var onShouldAutoPause: (() -> Void)?
    @ObservationIgnored private var backend: (any AudioProcessingBackend)?
    @ObservationIgnored private var genreResolver: TrackGenreResolver?
    @ObservationIgnored private var lastTrackMetadata: (videoId: String?, title: String, artist: String, album: String)?
    @ObservationIgnored weak var bridge: JSBridgeCoordinator?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let customFileURL: URL

    var builtInProfiles: [HeadphoneProfile] { library.builtInProfiles }
    var customProfiles: [HeadphoneProfile] { library.customProfiles }
    var selectedProfile: HeadphoneProfile? { library.profiles.first { $0.id == config.selectedHeadphoneID } }
    var effectiveProfile: HeadphoneProfile? { config.layer1Enabled ? selectedProfile : nil }
    var effectsEnabled: Bool { config.masterEnabled && !config.bypassCompare }
    var autoSwitchDevice: Bool { defaults.bool(forKey: Self.autoSwitchDeviceKey) }

    var currentBands: [Double] {
        switch config.layer2Mode {
        case .smart: smartGenreMatch?.preset.preset.gains ?? AudioConfiguration.flatBands
        case .preset(let id): id.preset.gains
        case .custom: config.customBands
        }
    }

    var titlebarBadgeText: String {
        guard config.masterEnabled else { return "" }
        if config.bypassCompare { return L10n.text(.bypassShort) }

        let style: String? = switch config.layer2Mode {
        case .smart:
            if let preset = smartGenreMatch?.preset {
                L10n.format(.smartBadgePreset, L10n.text(preset.titleKey))
            } else {
                L10n.text(.smartShort)
            }
        case .preset(.flat): nil
        case .preset(let id): L10n.text(id.titleKey)
        case .custom: L10n.text(.customEQ)
        }
        return [effectiveProfile?.shortName, style].compactMap { $0 }.joined(separator: " · ")
    }

    init(builtInData: Data, defaults: UserDefaults = .standard, customFileURL: URL? = nil) throws {
        self.defaults = defaults
        defaults.register(defaults: [Self.autoSwitchDeviceKey: true, Self.pauseOnDisconnectKey: true,
                                     Self.ambientGlowKey: true])
        let fileURL = if let customFileURL { customFileURL } else {
            try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                        appropriateFor: nil, create: false)
                .appendingPathComponent("\(AppIdentity.appSupportDirectoryName)/headphone_profiles_custom.json")
        }
        self.customFileURL = fileURL
        let decoder = JSONDecoder()
        var custom: [HeadphoneProfile] = []
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                custom = try decoder.decode([HeadphoneProfile].self, from: Data(contentsOf: fileURL))
            } catch {
                Self.log.error("Cannot read imported profiles: \(error.localizedDescription)")
            }
        }
        library = try HeadphoneLibrary(builtInData: builtInData, customProfiles: custom)
        config = defaults.data(forKey: Self.configKey)
            .flatMap { try? decoder.decode(AudioConfiguration.self, from: $0) } ?? AudioConfiguration()
        deviceBindings = defaults.data(forKey: Self.bindingsKey)
            .flatMap { try? decoder.decode([String: DeviceCalibrationBinding].self, from: $0) } ?? [:]
        if config.customBands.count != StylePreset.frequencies.count {
            config.customBands = AudioConfiguration.flatBands
        }
        config.customBands = config.customBands.map { Self.clamp($0, to: AudioConfiguration.bandRange) }
        config.stereoWidth = Self.clamp(config.stereoWidth, to: AudioConfiguration.widthRange)
        if selectedProfile == nil { config.selectedHeadphoneID = nil }
    }

    func installBackend(_ backend: any AudioProcessingBackend) {
        self.backend = backend
        applyConfiguration()
    }

    func installGenreResolver(_ resolver: TrackGenreResolver) {
        self.genreResolver = resolver
        refreshGenreIfNeeded()
    }

    func updateTrackMetadata(videoId: String?, title: String, artist: String, album: String) {
        lastTrackMetadata = (videoId, title, artist, album)
        refreshGenreIfNeeded()
    }

    func applyConfiguration() {
        let smartPreset = config.layer2Mode == .smart ? smartGenreMatch?.preset : nil
        let needsFallback = config.layer2Mode == .smart && smartGenreMatch == nil && !isResolvingGenre
            && lastTrackMetadata?.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        if let backend {
            backend.updateConfiguration(config, headphone: effectiveProfile,
                                        smartPreset: smartPreset, needsAudioFallback: needsFallback)
        } else {
            bridge?.applyAudioConfig(config, headphone: effectiveProfile, smartPreset: smartPreset)
        }
    }

    func lockAudioFallbackPreset(_ preset: StylePresetID) {
        guard config.layer2Mode == .smart, smartGenreMatch == nil, !isResolvingGenre else { return }
        smartGenreMatch = TrackGenreMatch(genre: "", preset: preset, source: .audio)
        genreResolver?.markLockedForCurrentTrack()
        applyConfiguration()
    }

    func setPlaying(_ isPlaying: Bool) { backend?.setPlaying(isPlaying) }

    func setTelemetryEnabled(_ enabled: Bool) {
        if let backend {
            backend.setTelemetryEnabled(enabled)
        } else {
            bridge?.setTelemetryEnabled(enabled)
        }
    }

    func trackDidChange() { backend?.notifyTrackChanged() }
    func handleSystemWake() { backend?.handleSystemWake() }
    func handleAppDidBecomeActive() { backend?.handleAppDidBecomeActive() }
    func retryAudioEngine() { backend?.retry() }
    func shutdown() {
        genreResolver?.cancel()
        backend?.shutdown()
    }

    private func refreshGenreIfNeeded() {
        guard config.layer2Mode == .smart, let track = lastTrackMetadata, let genreResolver else {
            genreResolver?.resetTrackState()
            let changed = smartGenreMatch != nil || isResolvingGenre
            smartGenreMatch = nil
            isResolvingGenre = false
            if changed { applyConfiguration() }
            return
        }
        genreResolver.resolve(videoId: track.videoId, title: track.title, artist: track.artist, album: track.album) { [weak self] match, resolving in
            guard let self else { return }
            let nextMatch = (resolving && match == nil) ? self.smartGenreMatch : match
            let changed = self.smartGenreMatch != nextMatch || self.isResolvingGenre != resolving
            self.smartGenreMatch = nextMatch
            self.isResolvingGenre = resolving
            if changed { self.applyConfiguration() }
        }
    }

    func resetNativeTelemetry() { telemetry = AudioTelemetry() }

    func audioReady(attached: Bool, sampleRate: Double) {
        guard backend == nil else { return }
        updateEngineStatus(attached ? .active : .unavailable, sampleRate: sampleRate >= 8000 ? sampleRate : nil)
        applyConfiguration()
    }

    func resetPageState() {
        guard backend == nil else { return }
        updateEngineStatus(.idle)
    }

    func updateEngineStatus(_ status: AudioEngineStatus, sampleRate: Double? = nil) {
        engineStatus = status
        audioAttached = switch status {
        case .active: true
        case .permissionRequired, .unavailable: false
        case .idle, .probing: nil
        }
        if let sampleRate, sampleRate.isFinite, sampleRate >= 1000 { self.sampleRate = sampleRate }
        if status != .active { telemetry = AudioTelemetry() }
    }

    func receiveTelemetry(_ frame: AudioTelemetry) {
        guard frame.spectrum.count == 32, frame.adaptiveBands.count == StylePreset.frequencies.count,
              frame.spectrum.allSatisfy({ (0...1).contains($0) }),
              frame.adaptiveBands.allSatisfy({ (-3.5...4.5).contains($0) }),
              (-4...4).contains(frame.loudnessDeltaDB)
        else { return }
        telemetry = frame
    }

    func outputChanged(previous: AudioOutputDevice?, current: AudioOutputDevice, isPlaying: Bool) {
        activeOutputDevice = current
        if isPlaying, defaults.bool(forKey: Self.pauseOnDisconnectKey),
           previous?.isHeadphoneOrExternal == true, current.isBuiltInSpeaker {
            onShouldAutoPause?()
        }
        useDeviceCalibration()
        bridge?.resumeAudio()
    }

    func useDeviceCalibration() {
        guard autoSwitchDevice, let device = activeOutputDevice else { return }
        let binding = deviceBindings[device.uid] ?? {
            let profile = library.bestMatch(forDeviceName: device.name)
            return DeviceCalibrationBinding(enabled: profile != nil, headphoneProfileID: profile?.id)
        }()
        updateConfig {
            $0.selectedHeadphoneID = library.profiles.first { $0.id == binding.headphoneProfileID }?.id
            $0.layer1Enabled = binding.enabled
        }
    }

    func updateConfig(_ change: (inout AudioConfiguration) -> Void) {
        let previous = config
        change(&config)
        guard config != previous else { return }
        if !effectsEnabled { telemetry = AudioTelemetry() }
        saveConfig()
        applyConfiguration()
    }

    func setCalibrationEnabled(_ enabled: Bool) {
        updateConfig { $0.layer1Enabled = enabled }
        rememberCalibration()
    }

    func selectProfile(_ id: String?) {
        guard id == nil || library.profiles.contains(where: { $0.id == id }) else { return }
        updateConfig {
            $0.selectedHeadphoneID = id
            $0.layer1Enabled = id != nil
        }
        rememberCalibration()
    }

    func selectMode(_ mode: Layer2Mode) {
        updateConfig {
            $0.layer2Mode = mode
            if case .preset(let id) = mode { $0.stereoWidth = id.preset.stereoWidth }
            else if mode == .smart { $0.stereoWidth = 1.0 }
        }
        refreshGenreIfNeeded()
    }

    func setBand(_ index: Int, gain: Double) {
        guard config.customBands.indices.contains(index) else { return }
        let startingBands = currentBands
        updateConfig {
            if $0.layer2Mode != .custom { $0.customBands = startingBands }
            $0.layer2Mode = .custom
            $0.customBands[index] = Self.clamp(gain, to: AudioConfiguration.bandRange)
        }
    }

    func resetCustomEQ() {
        updateConfig {
            $0.customBands = AudioConfiguration.flatBands
            $0.layer2Mode = .custom
        }
    }

    @discardableResult
    func importAutoEQ(from url: URL, customName: String? = nil) throws -> HeadphoneProfile {
        try addImportedProfile(Self.readAutoEQ(from: url, customName: customName))
    }

    nonisolated static func readAutoEQ(from url: URL, customName: String? = nil) throws -> HeadphoneProfile {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }

        // EqualizerAPO text files are small. Bound the read even if the file changes on disk.
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let sizeLimit = 64 * 1024
        let data = try file.read(upToCount: sizeLimit + 1) ?? Data()
        guard data.count <= sizeLimit else { throw ImportError.fileTooLarge }
        let encoding: String.Encoding = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
            ? .utf16 : .utf8
        guard let source = String(data: data, encoding: encoding) else { throw ImportError.invalidText }
        let parsed = try AutoEQParser.parse(source)
        guard parsed.filters.count <= maxFilters else { throw ImportError.tooManyFilters }
        let name = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let profileName = name.flatMap { $0.isEmpty ? nil : $0 } ?? url.deletingPathExtension().lastPathComponent
        return HeadphoneProfile(id: UUID().uuidString, brand: "", model: profileName, shortName: profileName,
                                targetCurve: "AutoEq / Equalizer APO", preampDB: parsed.preampDB,
                                filters: parsed.filters, isBuiltIn: false, matchKeywords: [])
    }

    @discardableResult
    func addImportedProfile(_ profile: HeadphoneProfile) throws -> HeadphoneProfile {
        try saveProfiles(customProfiles + [profile])
        selectProfile(profile.id)
        return profile
    }

    func deleteCustomProfile(id: String) throws {
        guard customProfiles.contains(where: { $0.id == id }) else { return }
        try saveProfiles(customProfiles.filter { $0.id != id })

        for uid in Array(deviceBindings.keys) where deviceBindings[uid]?.headphoneProfileID == id {
            deviceBindings.removeValue(forKey: uid)
        }
        saveBindings()
        if config.selectedHeadphoneID == id {
            updateConfig {
                $0.selectedHeadphoneID = nil
                $0.layer1Enabled = false
            }
            useDeviceCalibration()
        }
    }

    private func rememberCalibration() {
        guard let uid = activeOutputDevice?.uid else { return }
        deviceBindings[uid] = DeviceCalibrationBinding(enabled: config.layer1Enabled,
                                                       headphoneProfileID: config.selectedHeadphoneID)
        saveBindings()
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) { defaults.set(data, forKey: Self.configKey) }
    }

    private func saveBindings() {
        if let data = try? JSONEncoder().encode(deviceBindings) { defaults.set(data, forKey: Self.bindingsKey) }
    }

    private func saveProfiles(_ profiles: [HeadphoneProfile]) throws {
        try FileManager.default.createDirectory(at: customFileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(profiles).write(to: customFileURL, options: .atomic)
        library.customProfiles = profiles
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(range.upperBound, max(range.lowerBound, value))
    }

    enum ImportError: Error {
        case fileTooLarge, invalidText, tooManyFilters
    }

    enum ProfileFeedback {
        case success(String), failure(String)

        var message: String {
            switch self {
            case .success(let message), .failure(let message): message
            }
        }

        var isError: Bool {
            if case .failure = self { return true }
            return false
        }
    }
}
