import AppKit
import WebKit

@MainActor
final class AuthPopupWindowController: NSWindowController, NSWindowDelegate {
    let webView: WKWebView
    private weak var parentWindow: NSWindow?
    var onClose: (() -> Void)?

    init(configuration: WKWebViewConfiguration, userAgent: String) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = userAgent
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 680),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = L10n.text(.signIn)
        window.contentMinSize = NSSize(width: 420, height: 480)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        super.init(window: window)
        window.delegate = self
        window.initialFirstResponder = webView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Storyboard initialization is unavailable") }

    func present(from parent: NSWindow?) {
        guard let window else { return }
        if let parent, parent.attachedSheet == nil, !parent.isSheet {
            parentWindow = parent
            parent.beginSheet(window)
        } else {
            window.center()
            showWindow(nil)
        }
    }

    override func close() {
        if let window, let parentWindow {
            parentWindow.endSheet(window)
            self.parentWindow = nil
        }
        super.close()
    }

    func windowWillClose(_ notification: Notification) {
        if let window, let parentWindow {
            parentWindow.endSheet(window)
            self.parentWindow = nil
        }
        onClose?()
    }
}
