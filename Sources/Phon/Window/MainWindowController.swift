import AppKit
import SwiftUI

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    let music: MusicWebViewController
    private let presentation = TitlebarPresentation()
    private let assistant: AIPlaylistAssistantStore
    private let drawerContainer = NSView()
    private var drawerWidthConstraint: NSLayoutConstraint?
    private static let minimumWindowSize = NSSize(width: 900, height: 620)
    private static let minimumWebWidth: CGFloat = 720

    init(music: MusicWebViewController, playback: PlaybackStateStore, audio: AudioEngineStore,
         sleepTimer: SleepTimerController, assistant: AIPlaylistAssistantStore,
         openAISettings: @escaping () -> Void, onAudioStudioVisibilityChanged: @escaping (Bool) -> Void) {
        self.music = music
        self.assistant = assistant
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.text(.appName)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = NSColor(srgbRed: 3 / 255, green: 3 / 255, blue: 3 / 255, alpha: 1)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.minSize = Self.minimumWindowSize
        window.center()
        window.setFrameAutosaveName(AppIdentity.mainWindowAutosaveName)

        super.init(window: window)
        window.delegate = self

        let root = NSViewController()
        root.view = NSView()
        root.addChild(music)
        let titlebar = NSHostingView(rootView: TitlebarView(
            playback: playback, audio: audio, sleepTimer: sleepTimer, presentation: presentation,
            onModuleRequested: { [weak self] module in self?.toggleModule(module) },
            onAudioStudioVisibilityChanged: onAudioStudioVisibilityChanged
        ))
        titlebar.safeAreaRegions = []
        titlebar.sizingOptions = []
        titlebar.clipsToBounds = true

        let drawer = NSHostingView(rootView: AIPlaylistChatDrawerView(store: assistant, openSettings: openAISettings,
            close: { [weak self] in self?.setAIDrawer(open: false) }))
        drawer.safeAreaRegions = []
        drawer.sizingOptions = []
        drawer.translatesAutoresizingMaskIntoConstraints = false
        drawerContainer.translatesAutoresizingMaskIntoConstraints = false
        drawerContainer.clipsToBounds = true
        drawerContainer.isHidden = true
        drawerContainer.addSubview(drawer)
        let drawerWidth = drawerContainer.widthAnchor.constraint(equalToConstant: 0)
        drawerWidthConstraint = drawerWidth

        let webContent = music.view
        titlebar.translatesAutoresizingMaskIntoConstraints = false
        webContent.translatesAutoresizingMaskIntoConstraints = false
        root.view.addSubview(webContent)
        root.view.addSubview(drawerContainer)
        root.view.addSubview(titlebar)
        NSLayoutConstraint.activate([
            titlebar.topAnchor.constraint(equalTo: root.view.topAnchor),
            titlebar.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            titlebar.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            titlebar.heightAnchor.constraint(equalToConstant: TitlebarView.height),
            webContent.topAnchor.constraint(equalTo: titlebar.bottomAnchor),
            webContent.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            webContent.trailingAnchor.constraint(equalTo: drawerContainer.leadingAnchor),
            webContent.bottomAnchor.constraint(equalTo: root.view.bottomAnchor),
            drawerContainer.topAnchor.constraint(equalTo: titlebar.bottomAnchor),
            drawerContainer.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            drawerContainer.bottomAnchor.constraint(equalTo: root.view.bottomAnchor),
            drawerWidth,
            drawer.topAnchor.constraint(equalTo: drawerContainer.topAnchor),
            drawer.bottomAnchor.constraint(equalTo: drawerContainer.bottomAnchor),
            drawer.leadingAnchor.constraint(equalTo: drawerContainer.leadingAnchor),
            drawer.widthAnchor.constraint(equalToConstant: AIPlaylistChatDrawerView.width),
        ])
        window.contentViewController = root
        window.initialFirstResponder = music.webView
        music.onMusicPageReady = { [weak self] in
            guard let self, self.presentation.isAIDrawerOpen else { return }
            self.refreshAssistantPlaylists()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Storyboard initialization is unavailable") }

    func show() {
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    func toggleModule(_ module: TitlebarPresentation.Module) {
        if window?.isVisible != true || window?.isMiniaturized == true { show() }
        if module == .ai { setAIDrawer(open: !presentation.isAIDrawerOpen) }
        else { presentation.toggle(module) }
    }

    private func setAIDrawer(open: Bool) {
        guard let window, let root = window.contentView, let drawerWidthConstraint,
              presentation.isAIDrawerOpen != open else { return }
        presentation.isAIDrawerOpen = open
        let width = AIPlaylistChatDrawerView.width
        var targetFrame = window.frame
        if open {
            presentation.module = nil
            drawerContainer.isHidden = false
            let screen = window.screen ?? NSScreen.main
            let visible = screen?.visibleFrame ?? targetFrame
            let desiredWidth = Self.minimumWebWidth + width
            let minimumWidth = max(Self.minimumWindowSize.width, min(desiredWidth, visible.width))
            window.minSize.width = minimumWidth
            if targetFrame.width < minimumWidth, !window.styleMask.contains(.fullScreen) {
                targetFrame.size.width = minimumWidth
                targetFrame.origin.x = max(visible.minX, min(targetFrame.minX, visible.maxX - minimumWidth))
            }
            refreshAssistantPlaylists()
        } else {
            window.minSize = Self.minimumWindowSize
            window.makeFirstResponder(music.webView)
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : 0.22
            context.allowsImplicitAnimation = !reduceMotion
            if targetFrame != window.frame {
                window.animator().setFrame(targetFrame, display: true)
            }
            drawerWidthConstraint.constant = open ? width : 0
            root.layoutSubtreeIfNeeded()
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                if let self, !self.presentation.isAIDrawerOpen { self.drawerContainer.isHidden = true }
            }
        }
    }

    private func refreshAssistantPlaylists() {
        Task { [assistant] in await assistant.refreshPlaylists() }
    }

    func openAudioStudio() {
        show()
        presentation.module = .audio
    }

    func windowWillMiniaturize(_ notification: Notification) { presentation.module = nil }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window, !presentation.isAIDrawerOpen, music.isPageVisible,
              window.firstResponder === window || window.firstResponder == nil else { return }
        window.makeFirstResponder(music.webView)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        presentation.module = nil
        music.saveCurrentPage()
        sender.orderOut(nil)
        return false
    }
}
