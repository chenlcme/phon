import AppKit
import PhonCore
import os
import SwiftUI
import WebKit

final class MusicWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let window, window.firstResponder !== self {
            window.makeFirstResponder(self)
        }
        super.mouseDown(with: event)
    }
}

private final class ObsidianContainerView: NSView {
    static let backgroundColor = NSColor(srgbRed: 3 / 255, green: 3 / 255, blue: 3 / 255, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        Self.backgroundColor.setFill()
        dirtyRect.fill()
    }
}

@MainActor
final class MusicWebViewController: NSViewController, WKNavigationDelegate, WKUIDelegate {
    static let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/18.3 Safari/605.1.15"

    private static let homeURL = URL(string: "https://music.youtube.com/")!
    private static let requestTimeout: TimeInterval = 20
    private static let zoomRange = 0.5...2.0
    private static let zoomKey = "pageZoom"
    private static let lastPageKey = "lastMusicURL"
    private static let logger = Logger(subsystem: AppIdentity.logSubsystem, category: "WebView")

    let webView: MusicWebView
    var isPageVisible: Bool { loadState.phase == .loaded }
    var onMusicPageReady: (() -> Void)?
    private let bridge: JSBridgeCoordinator
    private let playback: PlaybackStateStore
    private let networkRecovery: NetworkRecoveryMonitor
    private let proxySettings: ProxySettingsStore
    private let openNetworkSettings: () -> Void
    private let defaults: UserDefaults
    private let loadState = WebPageLoadState()
    private var overlayHost: NSHostingView<WebPageOverlayView>?
    private var popups: [ObjectIdentifier: AuthPopupWindowController] = [:]
    private var urlObservation: NSKeyValueObservation?
    private var savePageTask: Task<Void, Never>?
    private var slowLoadTask: Task<Void, Never>?
    private var revealTask: Task<Void, Never>?
    private var activeNavigation: WKNavigation?
    private var isProvisionalNavigation = false
    private var hasCommittedMainPage = false
    private var failedPageURL: URL?
    private var isResettingSession = false

    init(bridge: JSBridgeCoordinator, playback: PlaybackStateStore, mediaSessionSource: String,
         playbackPrebufferSource: String, bridgeSource: String, audioEngineSource: String,
         playlistAPISource: String, networkRecovery: NetworkRecoveryMonitor, proxySettings: ProxySettingsStore,
         openNetworkSettings: @escaping () -> Void, defaults: UserDefaults = .standard) {
        self.bridge = bridge
        self.playback = playback
        self.networkRecovery = networkRecovery
        self.proxySettings = proxySettings
        self.openNetworkSettings = openNetworkSettings
        self.defaults = defaults
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        bridge.install(in: configuration.userContentController, mediaSessionSource: mediaSessionSource,
                       playbackPrebufferSource: playbackPrebufferSource, bridgeSource: bridgeSource,
                       audioEngineSource: audioEngineSource, playlistAPISource: playlistAPISource)

        webView = MusicWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        webView.customUserAgent = Self.safariUserAgent
        webView.allowsBackForwardNavigationGestures = true
        webView.isInspectable = false
        webView.underPageBackgroundColor = ObsidianContainerView.backgroundColor
        webView.navigationDelegate = self
        webView.uiDelegate = self
        bridge.webView = webView
        let storedZoom = defaults.double(forKey: Self.zoomKey)
        webView.pageZoom = Self.zoomRange.contains(storedZoom) ? storedZoom : 1

        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.schedulePageSave() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Storyboard initialization is unavailable") }

    override func loadView() {
        let container = ObsidianContainerView()
        pin(webView, in: container)

        let overlayHost = NSHostingView(rootView: WebPageOverlayView(
            loadState: loadState,
            proxySettings: proxySettings,
            reload: { [weak self] in self?.reload() },
            openNetworkSettings: openNetworkSettings,
            useSystemProxyAndReload: { [weak self] in self?.useSystemProxyAndReload() }
        ))
        overlayHost.safeAreaRegions = []
        overlayHost.sizingOptions = []
        overlayHost.wantsLayer = true
        overlayHost.layer?.backgroundColor = ObsidianContainerView.backgroundColor.cgColor
        self.overlayHost = overlayHost
        view = container
        updateOverlay(in: container)
    }

    private func pin(_ child: NSView, in container: NSView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: container.topAnchor),
            child.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            child.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            child.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
    }

    func loadStartPage(ignoringCache: Bool = false, restoringLastPage: Bool = true) {
        if !hasCommittedMainPage || isShowingFailure { beginLoading() }
        let previous = restoringLastPage && defaults.bool(forKey: "resumeLastPage")
            ? defaults.url(forKey: Self.lastPageKey) : nil
        let url = previous.flatMap { NavigationPolicy.isRestorableMusicURL($0) ? $0 : nil }
        activeNavigation = webView.load(makeRequest(for: url ?? Self.homeURL, ignoringCache: ignoringCache))
    }

    func reload() {
        guard !isResettingSession else { return }
        let currentURL = webView.url
        stopActiveNavigation()
        if !hasCommittedMainPage || isLoading || isShowingFailure { beginLoading() }
        if currentURL.map(NavigationPolicy.isTransientAuthRedirectURL) == true {
            loadStartPage(restoringLastPage: false)
        } else if let failedPageURL {
            activeNavigation = webView.load(makeRequest(for: failedPageURL))
        } else if let currentURL, !WebLoadDiagnostics.shouldFallbackToStartPageOnReload(
            hasCommittedMainPage: hasCommittedMainPage, currentURL: currentURL
        ) {
            activeNavigation = webView.load(makeRequest(for: currentURL))
        } else {
            loadStartPage()
        }
    }

    func prepareForProxyChange() {
        guard !isResettingSession else { return }
        cancelLoadTasks()
        stopActiveNavigation()
    }

    func reloadAfterProxyChange() {
        guard !isResettingSession else { return }
        beginLoading()
        let targetURL = WebLoadDiagnostics.proxyReloadTargetURL(
            failedPageURL: failedPageURL, hasCommittedMainPage: hasCommittedMainPage, currentURL: webView.url
        )
        stopActiveNavigation()
        if let targetURL {
            activeNavigation = webView.load(makeRequest(for: targetURL, ignoringCache: true))
        } else {
            loadStartPage(ignoringCache: true)
        }
    }

    func useSystemProxyAndReload() {
        guard !isResettingSession else { return }
        var config = proxySettings.config
        config.mode = .system
        config.authEnabled = false
        do {
            prepareForProxyChange()
            try proxySettings.saveAndApply(config: config, password: nil)
            reloadAfterProxyChange()
        } catch {
            let diagnostic = error as NSError
            Self.logger.error("System proxy switch failed: \(diagnostic.domain, privacy: .public) (\(diagnostic.code, privacy: .public)) · proxy \(self.proxyLogDescription, privacy: .public)")
            setPhase(.failed(.init(
                message: L10n.format(.webSystemProxySwitchFailed, L10n.settingsError(error)),
                technicalDetail: nil, isProcessTerminated: false
            )))
        }
    }

    func goBack() {
        if let navigation = webView.goBack() { activeNavigation = navigation }
    }

    func goForward() {
        if let navigation = webView.goForward() { activeNavigation = navigation }
    }

    func zoomIn() { setZoom(webView.pageZoom + 0.1) }
    func zoomOut() { setZoom(webView.pageZoom - 0.1) }
    func resetZoom() { setZoom(1) }

    func saveCurrentPage() {
        guard !isResettingSession, hasCommittedMainPage, !isProvisionalNavigation, !isShowingFailure,
              defaults.bool(forKey: "resumeLastPage"),
              let url = webView.url, NavigationPolicy.isRestorableMusicURL(url) else { return }
        if url == Self.homeURL {
            defaults.removeObject(forKey: Self.lastPageKey)
        } else {
            defaults.set(url, forKey: Self.lastPageKey)
        }
    }

    func clearCache() async {
        await webView.configuration.websiteDataStore.removeData(
            ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache],
            modifiedSince: .distantPast
        )
    }

    func resetSignInSession() async {
        guard !isResettingSession else { return }
        isResettingSession = true
        networkRecovery.markLoadSucceeded()
        failedPageURL = nil
        activeNavigation = nil
        isProvisionalNavigation = false
        hasCommittedMainPage = false
        savePageTask?.cancel()
        beginLoading()
        webView.stopLoading()
        for popup in Array(popups.values) { popup.close() }
        await webView.configuration.websiteDataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast
        )
        defaults.removeObject(forKey: Self.lastPageKey)
        isResettingSession = false
        activeNavigation = webView.load(makeRequest(for: Self.homeURL, ignoringCache: true))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction)
        async -> WKNavigationActionPolicy {
        // WKUIDelegate receives new-window actions along with their opener configuration.
        guard let frame = navigationAction.targetFrame else { return .allow }
        guard let url = navigationAction.request.url else { return .cancel }
        if frame.isMainFrame, navigationAction.navigationType == .other,
           NavigationPolicy.shouldRedirectAuthLandingToMusic(from: webView.url, to: url) {
            let navigation = webView.load(makeRequest(for: Self.homeURL))
            if webView === self.webView { activeNavigation = navigation }
            return .cancel
        }
        if NavigationPolicy.decision(for: url, isMainFrame: frame.isMainFrame) == .allowInApp {
            return .allow
        }
        if frame.isMainFrame { openRejectedMainFrameURLInBrowser(url) }
        return .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse)
        async -> WKNavigationResponsePolicy {
        guard navigationResponse.isForMainFrame, let url = navigationResponse.response.url else { return .allow }
        if NavigationPolicy.decision(for: url) == .allowInApp { return .allow }
        openRejectedMainFrameURLInBrowser(url)
        return .cancel
    }

    func webView(_ sender: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        switch NavigationPolicy.decision(for: url, opensNewWindow: true) {
        case .openAuthPopup:
            return makePopup(configuration: configuration, parent: sender.window)
        case .allowInApp:
            // OAuth can open a blank window first and assign its URL from the opener.
            if url.scheme == "about" {
                return makePopup(configuration: configuration, parent: sender.window)
            }
            activeNavigation = webView.load(navigationAction.request)
        case .openExternalBrowser:
            openInBrowser(url)
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        popups[ObjectIdentifier(webView)]?.close()
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === self.webView, !isResettingSession else { return }
        activeNavigation = navigation
        isProvisionalNavigation = true
        failedPageURL = nil
        networkRecovery.markLoadSucceeded()
        savePageTask?.cancel()
        revealTask?.cancel()
        revealTask = nil
        if !hasCommittedMainPage || isShowingFailure { beginLoading() }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === self.webView, !isResettingSession, navigation === activeNavigation else { return }
        isProvisionalNavigation = false
        bridge.invalidatePlaylistRequests()
        playback.reset()
        bridge.resetPageAudio()
        hasCommittedMainPage = true
        schedulePageSave()
        if case .loading = loadState.phase {
            revealTask?.cancel()
            revealTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard !Task.isCancelled, let self, navigation === self.activeNavigation, self.isLoading else { return }
                self.revealPage()
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView, !isResettingSession, navigation === activeNavigation else { return }
        isProvisionalNavigation = false
        revealPage()
        networkRecovery.markLoadSucceeded()
        bridge.syncPageSettings()
        onMusicPageReady?()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        recordLoadFailure(in: webView, navigation: navigation, error: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        recordLoadFailure(in: webView, navigation: navigation, error: error, provisional: true)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView, !isResettingSession else { return }
        cancelLoadTasks()
        savePageTask?.cancel()
        activeNavigation = nil
        isProvisionalNavigation = false
        hasCommittedMainPage = false
        Self.logger.error("WebContent process terminated · proxy \(self.proxyLogDescription, privacy: .public)")
        setPhase(.failed(.init(
            message: L10n.text(.webProcessTerminated), technicalDetail: nil, isProcessTerminated: true
        )))
        bridge.invalidatePlaylistRequests()
        networkRecovery.markLoadFailed()
        playback.reset()
        bridge.resetPageAudio()
    }

    private func recordLoadFailure(in webView: WKWebView, navigation: WKNavigation?, error: any Error,
                                   provisional: Bool = false) {
        let diagnostic = error as NSError
        guard webView === self.webView, !isResettingSession,
              navigation === activeNavigation else { return }
        isProvisionalNavigation = false
        guard !WebLoadDiagnostics.shouldIgnoreNavigationError(domain: diagnostic.domain, code: diagnostic.code)
        else { return }

        let failingURL = diagnostic.userInfo[NSURLErrorFailingURLErrorKey] as? URL
            ?? (diagnostic.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).flatMap { URL(string: $0) }
        if provisional, let failingURL, NavigationPolicy.isRestorableMusicURL(failingURL) {
            failedPageURL = failingURL
        }
        let summary = WebLoadDiagnostics.technicalSummary(
            domain: diagnostic.domain, code: diagnostic.code, failingURL: failingURL
        )
        Self.logger.error("Navigation failed: \(summary, privacy: .public) · proxy \(self.proxyLogDescription, privacy: .public)")
        networkRecovery.markLoadFailed()
        if provisional || !hasCommittedMainPage || isLoading {
            cancelLoadTasks()
            setPhase(.failed(.init(
                message: L10n.settingsError(error), technicalDetail: summary, isProcessTerminated: false
            )))
        }
    }

    private var isLoading: Bool {
        if case .loading = loadState.phase { return true }
        return false
    }

    private var isShowingFailure: Bool {
        if case .failed = loadState.phase { return true }
        return false
    }

    private var proxyLogDescription: String {
        let config = proxySettings.config
        return config.mode == .system ? config.mode.rawValue : "\(config.mode.rawValue) \(config.endpointDisplay)"
    }

    private func setPhase(_ phase: WebPageLoadState.Phase) {
        loadState.phase = phase
        if isViewLoaded { updateOverlay(in: view) }
    }

    private func updateOverlay(in container: NSView) {
        guard let overlayHost else { return }
        if isPageVisible {
            overlayHost.removeFromSuperview()
        } else if overlayHost.superview == nil {
            pin(overlayHost, in: container)
        }
    }

    private func beginLoading() {
        cancelLoadTasks()
        setPhase(.loading(slowHintVisible: false))
        slowLoadTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard !Task.isCancelled, let self,
                  self.loadState.phase == .loading(slowHintVisible: false) else { return }
            self.slowLoadTask = nil
            self.setPhase(.loading(slowHintVisible: true))
        }
    }

    private func revealPage() {
        cancelLoadTasks()
        guard !isPageVisible else { return }
        setPhase(.loaded)
        if isViewLoaded, let window = view.window, window.isKeyWindow {
            window.makeFirstResponder(webView)
        }
    }

    private func cancelLoadTasks() {
        slowLoadTask?.cancel()
        slowLoadTask = nil
        revealTask?.cancel()
        revealTask = nil
    }

    private func stopActiveNavigation() {
        activeNavigation = nil
        isProvisionalNavigation = false
        webView.stopLoading()
    }

    private func makeRequest(for url: URL, ignoringCache: Bool = false) -> URLRequest {
        URLRequest(
            url: url,
            cachePolicy: ignoringCache ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy,
            timeoutInterval: Self.requestTimeout
        )
    }

    private func makePopup(configuration: WKWebViewConfiguration, parent: NSWindow?) -> WKWebView {
        let popup = AuthPopupWindowController(configuration: configuration, userAgent: Self.safariUserAgent)
        let key = ObjectIdentifier(popup.webView)
        popup.webView.navigationDelegate = self
        popup.webView.uiDelegate = self
        popup.onClose = { [weak self] in self?.popups.removeValue(forKey: key) }
        popups[key] = popup
        popup.present(from: parent)
        return popup.webView
    }

    private func openInBrowser(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme)
        else { return }
        NSWorkspace.shared.open(url)
    }

    private func openRejectedMainFrameURLInBrowser(_ url: URL) {
        let hostAndPath = (url.host(percentEncoded: true) ?? "") + url.path(percentEncoded: true)
        Self.logger.notice("Rejected main-frame navigation: \(hostAndPath, privacy: .public)")
        openInBrowser(url)
    }

    private func setZoom(_ zoom: Double) {
        let value = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, zoom))
        webView.pageZoom = value
        defaults.set(value, forKey: Self.zoomKey)
    }

    private func schedulePageSave() {
        savePageTask?.cancel()
        guard hasCommittedMainPage, !isProvisionalNavigation else { return }
        savePageTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            self?.saveCurrentPage()
        }
    }
}
