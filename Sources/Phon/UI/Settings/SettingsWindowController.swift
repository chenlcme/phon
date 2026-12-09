import AppKit
import Observation
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

@MainActor
final class SettingsWindowController: NSWindowController {
    enum Tab: String, CaseIterable {
        case general, network, ai

        var title: L10n.Key {
            switch self {
            case .general: .settingsGeneral
            case .network: .settingsNetwork
            case .ai: .settingsAI
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .network: "network"
            case .ai: "sparkles"
            }
        }
    }

    @MainActor @Observable fileprivate final class Selection {
        var tab: Tab = .general
    }

    private let selection = Selection()

    init(proxyStore: ProxySettingsStore, aiStore: AISettingsStore, music: MusicWebViewController,
         audio: AudioEngineStore, bridge: JSBridgeCoordinator) {
        let host = NSHostingController(rootView: SettingsContentView(
            selection: selection, proxyStore: proxyStore, aiStore: aiStore, music: music, audio: audio, bridge: bridge
        ))
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = L10n.text(.settingsTitle)
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(srgbRed: 28 / 255, green: 28 / 255, blue: 31 / 255, alpha: 1)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 540, height: 556))
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Storyboard initialization is unavailable") }

    func show(tab: Tab? = nil) {
        if let tab { selection.tab = tab }
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
private struct SettingsContentView: View {
    let selection: SettingsWindowController.Selection
    let proxyStore: ProxySettingsStore
    let aiStore: AISettingsStore
    let music: MusicWebViewController
    let audio: AudioEngineStore
    let bridge: JSBridgeCoordinator
    @ViewState private var proxyDraft: ProxySettingsView.Draft
    @ViewState private var aiDraft: AISettingsView.Draft

    init(selection: SettingsWindowController.Selection, proxyStore: ProxySettingsStore, aiStore: AISettingsStore,
         music: MusicWebViewController, audio: AudioEngineStore, bridge: JSBridgeCoordinator) {
        self.selection = selection
        self.proxyStore = proxyStore
        self.aiStore = aiStore
        self.music = music
        self.audio = audio
        self.bridge = bridge
        _proxyDraft = ViewState(initialValue: ProxySettingsView.Draft(config: proxyStore.config))
        _aiDraft = ViewState(initialValue: AISettingsView.Draft(config: aiStore.config))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(SettingsWindowController.Tab.allCases, id: \.self) { tab in
                    let isSelected = selection.tab == tab
                    Button { selection.tab = tab } label: {
                        VStack(spacing: 4) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 20, weight: .medium))
                            Text(verbatim: L10n.text(tab.title))
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .frame(width: 102, height: 53)
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .background(.white.opacity(isSelected ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selection.tab {
                    case .general:
                        GeneralSettingsView(audio: audio, bridge: bridge, music: music)
                    case .network:
                        ProxySettingsView(
                            draft: $proxyDraft, store: proxyStore,
                            prepareForProxyChange: music.prepareForProxyChange, reload: music.reloadAfterProxyChange
                        )
                    case .ai:
                        AISettingsView(draft: $aiDraft, store: aiStore, proxyStore: proxyStore)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(selection.tab)
            .defaultScrollAnchor(.top)
        }
        .foregroundStyle(.primary)
        .preferredColorScheme(.dark)
        .onChange(of: proxyStore.config) { _, updated in
            if proxyDraft.config != updated {
                proxyDraft = ProxySettingsView.Draft(config: updated)
            }
        }
    }
}

struct SettingsCard<Content: View>: View {
    var title: L10n.Key? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(verbatim: L10n.text(title))
                    .font(.subheadline.weight(.semibold))
                    .padding(.leading, 2)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 9) { content }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.08), lineWidth: 1))
        }
    }
}

struct SettingsField<Content: View>: View {
    let label: L10n.Key
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: L10n.text(label))
                .frame(width: 104, alignment: .leading)
                .accessibilityHidden(true)
            content
        }
    }
}

struct SettingsFeedback: View {
    let isTesting: Bool
    let result: ConnectionTestResult?
    let success: L10n.Key?

    var body: some View {
        if isTesting {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(verbatim: L10n.text(.testingConnection))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if let result {
            switch result {
            case .connected(let latencyMs):
                Label { Text(verbatim: L10n.format(.connectionOK, latencyMs)).monospacedDigit() }
                    icon: { Image(systemName: "checkmark.circle") }
                    .font(.caption)
                    .foregroundStyle(.green)
            case .failed(let message):
                Label { Text(verbatim: message).fixedSize(horizontal: false, vertical: true) }
                    icon: { Image(systemName: "exclamationmark.circle") }
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } else if let success {
            Label { Text(verbatim: L10n.text(success)) } icon: { Image(systemName: "checkmark.circle") }
                .font(.caption)
                .foregroundStyle(.green)
        }
    }
}
