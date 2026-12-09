import AppKit
import PhonCore
import Observation
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let playback = PlaybackStateStore()
    let sleepTimer = SleepTimerController()
    private let proxySettings = ProxySettingsStore()
    private let aiSettings = AISettingsStore()
    private let networkRecovery = NetworkRecoveryMonitor()
    private(set) var audio: AudioEngineStore?
    private let outputMonitor = AudioOutputDeviceMonitor()
    private var bridge: JSBridgeCoordinator?
    private var mainWindow: MainWindowController?
    private var settingsWindow: SettingsWindowController?
    private var aboutWindow: AboutWindowController?
    private var menuBuilder: MainMenuBuilder?
    private var playbackActivity: (any NSObjectProtocol)?
    private var endActivityTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let mediaSessionSource = AppResources.mediaSessionSource,
              let playbackPrebufferSource = AppResources.playbackPrebufferSource,
              let source = AppResources.bridgeSource, let audioSource = AppResources.audioEngineSource,
              let playlistSource = AppResources.playlistAPISource,
              let profiles = AppResources.headphoneProfilesData,
              let audio = try? AudioEngineStore(builtInData: profiles) else {
            let alert = NSAlert()
            alert.messageText = L10n.text(.resourcesMissing)
            alert.addButton(withTitle: L10n.text(.ok))
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        UserDefaults.standard.register(defaults: [
            "showTitlebarTrack": true, "resumeLastPage": true, "keepAlive": true,
        ])
        let usesNativeAudioEngine: Bool
        if #available(macOS 14.2, *) {
            audio.installBackend(CoreAudioProcessTapEngine(store: audio))
            usesNativeAudioEngine = true
        } else {
            usesNativeAudioEngine = false
        }
        audio.installGenreResolver(TrackGenreResolver(proxySettings: proxySettings))
        let bridge = JSBridgeCoordinator(playback: playback, sleepTimer: sleepTimer,
                                         audio: audio,
                                         keepAliveEnabled: UserDefaults.standard.bool(forKey: "keepAlive"),
                                         usesNativeAudioEngine: usesNativeAudioEngine)
        self.bridge = bridge
        self.audio = audio
        audio.bridge = bridge
        audio.onShouldAutoPause = { [weak bridge] in bridge?.sendCommand("pauseImmediately") }
        outputMonitor.onOutputDeviceChanged = { [weak audio, weak playback] previous, current in
            audio?.outputChanged(previous: previous, current: current, isPlaying: playback?.isPlaying == true)
        }
        outputMonitor.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(didBecomeActive), name: NSApplication.didBecomeActiveNotification, object: NSApp
        )
        do {
            try proxySettings.applyToWebKit()
        } catch {
            let log = Logger(subsystem: AppIdentity.logSubsystem, category: "NetworkProxy")
            log.error("Saved proxy could not be applied: \(L10n.settingsError(error), privacy: .public)")
        }
        let music = MusicWebViewController(bridge: bridge, playback: playback,
                                           mediaSessionSource: mediaSessionSource,
                                           playbackPrebufferSource: playbackPrebufferSource,
                                           bridgeSource: source,
                                           audioEngineSource: audioSource, playlistAPISource: playlistSource,
                                           networkRecovery: networkRecovery, proxySettings: proxySettings,
                                           openNetworkSettings: { [weak self] in self?.openSettings(tab: .network) })
        networkRecovery.onReload = { [weak music] in music?.reload() }
        networkRecovery.start()
        let assistant = AIPlaylistAssistantStore(bridge: bridge, playback: playback,
                                                 aiSettings: aiSettings, proxySettings: proxySettings)
        bridge.onTrackEnded = { [weak assistant] videoID in
            assistant?.handleTrackEnded(videoID: videoID)
        }
        mainWindow = MainWindowController(music: music, playback: playback, audio: audio, sleepTimer: sleepTimer,
            assistant: assistant, openAISettings: { [weak self] in self?.openSettings(tab: .ai) },
            onAudioStudioVisibilityChanged: { [weak audio] visible in audio?.setTelemetryEnabled(visible) })

        let menus = MainMenuBuilder(delegate: self)
        menuBuilder = menus
        menus.build()
        observePlayback()
        NSApp.activate()
        showMainWindow()
        music.loadStartPage()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag || mainWindow?.window?.isVisible == false { showMainWindow() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        mainWindow?.music.saveCurrentPage()
        audio?.shutdown()
        outputMonitor.stop()
        networkRecovery.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        endActivityTask?.cancel()
        endPlaybackActivity()
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { menuBuilder?.makeDockMenu() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copyCleanLink):
            playback.cleanShareURL != nil
        case #selector(toggleLike):
            !playback.title.isEmpty || playback.videoId != nil
        case #selector(goBack):
            mainWindow?.music.webView.canGoBack == true
        case #selector(goForward):
            mainWindow?.music.webView.canGoForward == true
        case #selector(toggleAudioMaster):
            updateAudioMenuState(item, active: audio?.config.masterEnabled == true)
        case #selector(selectSmartSound):
            updateAudioMenuState(item, active: audio?.config.layer2Mode == .smart)
        case #selector(selectAudioPreset(_:)):
            updateAudioMenuState(item, active: audio?.config.layer2Mode == audioPreset(for: item).map(Layer2Mode.preset))
        default:
            true
        }
    }

    private func updateAudioMenuState(_ item: NSMenuItem, active: Bool) -> Bool {
        item.state = active ? .on : .off
        return audio != nil
    }

    private func audioPreset(for item: NSMenuItem) -> StylePresetID? {
        (item.representedObject as? String).flatMap(StylePresetID.init(rawValue:))
    }

    @objc func showMainWindow() { mainWindow?.show() }
    @objc func reload() { mainWindow?.music.reload() }
    @objc func goBack() { mainWindow?.music.goBack() }
    @objc func goForward() { mainWindow?.music.goForward() }
    @objc func zoomIn() { mainWindow?.music.zoomIn() }
    @objc func zoomOut() { mainWindow?.music.zoomOut() }
    @objc func resetZoom() { mainWindow?.music.resetZoom() }
    @objc func playPause() { bridge?.sendCommand("playPause") }
    @objc func nextTrack() { bridge?.sendCommand("next") }
    @objc func previousTrack() { bridge?.sendCommand("prev") }
    @objc func toggleLike() { bridge?.sendCommand("toggleLike") }
    @objc func copyCleanLink() { playback.copyCleanLinkToPasteboard() }

    @objc func focusSearch() {
        showMainWindow()
        if let music = mainWindow?.music { mainWindow?.window?.makeFirstResponder(music.webView) }
        bridge?.sendCommand("focusSearch")
    }

    @objc func toggleAudioStudio() { mainWindow?.toggleModule(.audio) }
    @objc func openAudioStudio() {
        NSApp.activate()
        mainWindow?.openAudioStudio()
    }
    @objc func toggleAudioMaster() { audio?.updateConfig { $0.masterEnabled.toggle() } }
    @objc func selectSmartSound() { audio?.selectMode(.smart) }
    @objc func selectAudioPreset(_ item: NSMenuItem) {
        if let preset = audioPreset(for: item) { audio?.selectMode(.preset(preset)) }
    }
    @objc func toggleAIAssistant() { mainWindow?.toggleModule(.ai) }
    @objc private func didWake(_ notification: Notification) {
        audio?.handleSystemWake()
        bridge?.resumeAudio()
    }

    @objc private func didBecomeActive(_ notification: Notification) {
        audio?.handleAppDidBecomeActive()
    }

    @objc func selectSleepTimer(_ item: NSMenuItem) {
        let mode: SleepTimerController.Mode = switch item.tag {
        case 0: .off
        case -1: .endOfCurrentTrack
        default: .minutes(item.tag)
        }
        sleepTimer.setMode(mode, currentVideoId: playback.videoId)
    }

    @objc func showAbout() {
        if aboutWindow == nil { aboutWindow = AboutWindowController() }
        aboutWindow?.show()
    }

    @objc func checkForUpdates() {
        NSWorkspace.shared.open(AppIdentity.releasesURL)
    }

    @objc func openSupportLink(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL {
            NSWorkspace.shared.open(url)
        } else if let url = AppIdentity.supportLinks.first?.url {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func showSettings() { openSettings(tab: nil) }

    func openSettings(tab: SettingsWindowController.Tab?) {
        if settingsWindow == nil, let music = mainWindow?.music, let audio, let bridge {
            settingsWindow = SettingsWindowController(
                proxyStore: proxySettings, aiStore: aiSettings, music: music, audio: audio, bridge: bridge
            )
        }
        settingsWindow?.show(tab: tab)
    }

    private func observePlayback() {
        let isPlaying = withObservationTracking {
            playback.isPlaying
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observePlayback() }
        }
        audio?.setPlaying(isPlaying)
        endActivityTask?.cancel()
        endActivityTask = nil
        if isPlaying {
            if playbackActivity == nil {
                playbackActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                    reason: "\(AppIdentity.appName) background audio playback"
                )
            }
        } else if playbackActivity != nil {
            endActivityTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self, !self.playback.isPlaying else { return }
                self.endPlaybackActivity()
            }
        }
    }

    private func endPlaybackActivity() {
        guard let playbackActivity else { return }
        ProcessInfo.processInfo.endActivity(playbackActivity)
        self.playbackActivity = nil
    }
}
