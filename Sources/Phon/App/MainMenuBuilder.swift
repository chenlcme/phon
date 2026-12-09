import AppKit
import PhonCore

@MainActor
final class MainMenuBuilder: NSObject, NSMenuDelegate {
    private unowned let delegate: AppDelegate

    init(delegate: AppDelegate) { self.delegate = delegate }

    func build() {
        let bar = NSMenu()

        let app = addMenu(.appName, to: bar)
        var appItems: [NSMenuItem] = [
            appItem(.about, #selector(AppDelegate.showAbout)),
            appItem(.checkForUpdates, #selector(AppDelegate.checkForUpdates)),
        ]
        if let firstSupport = AppIdentity.supportLinks.first {
            let supportItem = appItem(.buyCoffee, #selector(AppDelegate.openSupportLink(_:)))
            supportItem.representedObject = firstSupport.url
            appItems.append(supportItem)
        }
        appItems += [
            .separator(),
            appItem(.settings, #selector(AppDelegate.showSettings), key: ","),
            .separator(),
            item(.hideApp, #selector(NSApplication.hide(_:)), target: NSApp, key: "h"),
            item(.hideOthers, #selector(NSApplication.hideOtherApplications(_:)),
                 target: NSApp, key: "h", modifiers: [.command, .option]),
            item(.showAll, #selector(NSApplication.unhideAllApplications(_:)), target: NSApp),
            .separator(),
            item(.quit, #selector(NSApplication.terminate(_:)), target: NSApp, key: "q"),
        ]
        app.items = appItems

        let edit = addMenu(.edit, to: bar)
        edit.items = [
            item(.undo, Selector(("undo:")), key: "z"),
            item(.redo, Selector(("redo:")), key: "z", modifiers: [.command, .shift]),
            .separator(),
            item(.cut, #selector(NSText.cut(_:)), key: "x"),
            item(.copy, #selector(NSText.copy(_:)), key: "c"),
            item(.paste, #selector(NSText.paste(_:)), key: "v"),
            item(.selectAll, #selector(NSText.selectAll(_:)), key: "a"),
        ]

        let view = addMenu(.view, to: bar)
        let zoomInAlias = appItem(.zoomIn, #selector(AppDelegate.zoomIn), key: "=")
        zoomInAlias.isHidden = true
        zoomInAlias.allowsKeyEquivalentWhenHidden = true
        view.items = [
            appItem(.reload, #selector(AppDelegate.reload), key: "r"),
            appItem(.goBack, #selector(AppDelegate.goBack), key: "["),
            appItem(.goForward, #selector(AppDelegate.goForward), key: "]"),
            appItem(.search, #selector(AppDelegate.focusSearch), key: "f"),
            .separator(),
            appItem(.zoomIn, #selector(AppDelegate.zoomIn), key: "+"),
            zoomInAlias,
            appItem(.zoomOut, #selector(AppDelegate.zoomOut), key: "-"),
            appItem(.resetZoom, #selector(AppDelegate.resetZoom), key: "0"),
            .separator(),
            item(.fullScreen, #selector(NSWindow.toggleFullScreen(_:)), key: "f", modifiers: [.command, .control]),
        ]

        let playback = addMenu(.playback, to: bar)
        playback.delegate = self
        playback.items = playbackItems(forDock: false) + [.separator(), makeSleepTimerItem()]

        let audio = addMenu(.audio, to: bar)
        audio.items = audioItems(forDock: false)

        let ai = addMenu(.ai, to: bar)
        ai.addItem(appItem(.aiAssistant, #selector(AppDelegate.toggleAIAssistant), key: "k"))

        let window = addMenu(.window, to: bar)
        window.items = [
            item(.close, #selector(NSWindow.performClose(_:)), key: "w"),
            item(.minimize, #selector(NSWindow.performMiniaturize(_:)), key: "m"),
            item(.windowZoom, #selector(NSWindow.performZoom(_:))),
            .separator(),
            item(.bringAllToFront, #selector(NSApplication.arrangeInFront(_:)), target: NSApp),
            appItem(.showMainWindow, #selector(AppDelegate.showMainWindow)),
        ]
        NSApp.windowsMenu = window
        NSApp.mainMenu = bar
    }

    func makeDockMenu() -> NSMenu {
        let menu = NSMenu()
        let track = delegate.playback.trackTitle
        let header = NSMenuItem(
            title: track.isEmpty ? L10n.text(.noTrack) : L10n.format(.nowPlaying, track),
            action: nil, keyEquivalent: ""
        )
        header.isEnabled = false

        let audio = NSMenuItem(title: L10n.text(.audio), action: nil, keyEquivalent: "")
        audio.submenu = NSMenu(title: audio.title)
        audio.submenu?.items = audioItems(forDock: true)

        menu.items = [header, .separator()] + playbackItems(forDock: true)
            + [.separator(), audio, makeSleepTimerItem()]
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.items = playbackItems(forDock: false) + [.separator(), makeSleepTimerItem()]
    }

    private func audioItems(forDock: Bool) -> [NSMenuItem] {
        let presets = [StylePresetID.flat, .pop, .vocal, .rock, .hipHop].map { preset in
            let item = appItem(preset.titleKey, #selector(AppDelegate.selectAudioPreset(_:)))
            item.representedObject = preset.rawValue
            item.state = delegate.audio?.config.layer2Mode == .preset(preset) ? .on : .off
            return item
        }
        let master = appItem(.audioMaster, #selector(AppDelegate.toggleAudioMaster))
        master.state = delegate.audio?.config.masterEnabled == true ? .on : .off
        let smart = appItem(.smartSound, #selector(AppDelegate.selectSmartSound))
        smart.state = delegate.audio?.config.layer2Mode == .smart ? .on : .off
        let studio = forDock
            ? appItem(.openAudioStudio, #selector(AppDelegate.openAudioStudio))
            : appItem(.openAudioStudio, #selector(AppDelegate.toggleAudioStudio), key: "e")
        return [master, .separator(), smart] + presets + [.separator(), studio]
    }

    private func playbackItems(forDock: Bool) -> [NSMenuItem] {
        let playback = delegate.playback
        let toggleTitle: L10n.Key = forDock ? (playback.isPlaying ? .pause : .play) : .playPause
        let like = appItem(.like, #selector(AppDelegate.toggleLike), key: forDock ? "" : "l")
        like.state = playback.isLiked ? .on : .off
        return [
            appItem(toggleTitle, #selector(AppDelegate.playPause)),
            appItem(.next, #selector(AppDelegate.nextTrack)),
            appItem(.previous, #selector(AppDelegate.previousTrack)),
            like,
            appItem(.copyCleanLink, #selector(AppDelegate.copyCleanLink),
                    key: forDock ? "" : "c", modifiers: [.command, .shift]),
        ]
    }

    private func makeSleepTimerItem() -> NSMenuItem {
        let timer = delegate.sleepTimer
        let title: String
        if let seconds = timer.remainingSeconds {
            title = L10n.format(.sleepRemaining, L10n.format(.sleepMinutes, (seconds + 59) / 60))
        } else {
            title = L10n.text(.sleepTimer)
        }
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        var options: [(String, Int, SleepTimerController.Mode)] = [(L10n.text(.sleepOff), 0, .off)]
        options += SleepTimerController.minuteOptions.map { (L10n.format(.sleepMinutes, $0), $0, .minutes($0)) }
        options.append((L10n.text(.sleepEndOfTrack), -1, .endOfCurrentTrack))
        for (title, tag, mode) in options {
            let choice = NSMenuItem(title: title, action: #selector(AppDelegate.selectSleepTimer(_:)), keyEquivalent: "")
            choice.target = delegate
            choice.tag = tag
            choice.state = timer.mode == mode ? .on : .off
            submenu.addItem(choice)
        }
        parent.submenu = submenu
        return parent
    }

    private func addMenu(_ key: L10n.Key, to bar: NSMenu) -> NSMenu {
        let title = L10n.text(key)
        let menu = NSMenu(title: title)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        bar.addItem(item)
        return menu
    }

    private func appItem(
        _ title: L10n.Key, _ action: Selector, key: String = "", modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        item(title, action, target: delegate, key: key, modifiers: modifiers)
    }

    private func item(
        _ title: L10n.Key, _ action: Selector, target: AnyObject? = nil,
        key: String = "", modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = NSMenuItem(title: L10n.text(title), action: action, keyEquivalent: key)
        item.target = target
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}
