import AppKit
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct GeneralSettingsView: View {
    @AppStorage(AudioEngineStore.autoSwitchDeviceKey) private var autoSwitchDevice = true
    @AppStorage(AudioEngineStore.pauseOnDisconnectKey) private var pauseOnDisconnect = true
    @AppStorage("keepAlive") private var keepAlive = true
    @AppStorage(NetworkRecoveryMonitor.preferenceKey) private var autoRecoverNetwork = true
    @AppStorage("resumeLastPage") private var resumeLastPage = true
    @AppStorage(AudioEngineStore.ambientGlowKey) private var ambientGlow = true
    @AppStorage("showTitlebarTrack") private var showTitlebarTrack = true
    @ViewState private var isMaintainingStorage = false
    @ViewState private var maintenanceStatus: L10n.Key?

    let audio: AudioEngineStore
    let bridge: JSBridgeCoordinator
    let music: MusicWebViewController

    var body: some View {
        SettingsCard(title: .settingsPlayback) {
            preference(.autoSwitchDevice, $autoSwitchDevice)
                .onChange(of: autoSwitchDevice) { _, enabled in if enabled { audio.useDeviceCalibration() } }
            preference(.pauseOnDisconnect, $pauseOnDisconnect)
            preference(.keepAlive, $keepAlive)
                .onChange(of: keepAlive) { _, enabled in bridge.setKeepAlive(enabled: enabled) }
            preference(.autoRecoverNetwork, $autoRecoverNetwork)
            preference(.resumeLastPage, $resumeLastPage)
        }

        SettingsCard(title: .settingsAppearance) {
            preference(.ambientGlow, $ambientGlow)
            preference(.showTitlebarTrack, $showTitlebarTrack)
            LabeledContent {
                Text(verbatim: L10n.text(.followSystem)).foregroundStyle(.secondary)
            } label: {
                Text(verbatim: L10n.text(.language))
            }
        }

        SettingsCard(title: .settingsStorage) {
            Text(verbatim: L10n.text(.storageHelp))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(L10n.text(.clearCache)) { maintainStorage(status: .cacheCleared) { await music.clearCache() } }
                Button(L10n.text(.resetSignInSession)) { confirmReset() }
                Spacer()
                if isMaintainingStorage { ProgressView().controlSize(.small) }
            }
            .disabled(isMaintainingStorage)
            if let maintenanceStatus {
                Text(verbatim: L10n.text(maintenanceStatus)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func preference(_ label: L10n.Key, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) { Text(verbatim: L10n.text(label)).fixedSize(horizontal: false, vertical: true) }
            .toggleStyle(.switch)
            .controlSize(.small)
            .frame(minHeight: 21)
    }

    private func confirmReset() {
        guard let window = NSApp.keyWindow else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text(.resetSignInSession)
        alert.informativeText = L10n.text(.resetSignInConfirmation)
        alert.addButton(withTitle: L10n.text(.cancel))
        alert.addButton(withTitle: L10n.text(.resetSignInConfirmButton)).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { response in
            if response == .alertSecondButtonReturn {
                maintainStorage(status: .signInReset) { await music.resetSignInSession() }
            }
        }
    }

    private func maintainStorage(status: L10n.Key, action: @escaping @MainActor () async -> Void) {
        isMaintainingStorage = true
        maintenanceStatus = nil
        Task {
            await action()
            isMaintainingStorage = false
            maintenanceStatus = status
        }
    }
}
