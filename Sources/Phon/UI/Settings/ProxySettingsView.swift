import PhonCore
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct ProxySettingsView: View {
    struct Draft: Equatable {
        var config: ProxyConfigurationModel
        var port: String
        var password: String?

        init(config: ProxyConfigurationModel) {
            self.config = config
            port = String(config.port)
        }
    }

    @Binding var draft: Draft
    let store: ProxySettingsStore
    let prepareForProxyChange: () -> Void
    let reload: () -> Void

    @ViewState private var testTask: Task<Void, Never>?
    @ViewState private var result: ProxyTestResult?
    @ViewState private var appliedDraft: Draft?

    private var followsSystem: Bool { draft.config.mode == .system }

    var body: some View {
        SettingsCard {
            Picker(selection: $draft.config.mode) {
                Text(verbatim: L10n.text(.proxySystem)).tag(ProxyMode.system)
                Text(verbatim: L10n.text(.proxyHTTP)).tag(ProxyMode.http)
                Text(verbatim: L10n.text(.proxySOCKS5)).tag(ProxyMode.socks5)
            } label: {
                Text(verbatim: L10n.text(.proxyMode))
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            Text(verbatim: L10n.text(followsSystem ? .proxySystemHelp : .proxyAppHelp))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(testTask != nil)

        SettingsCard(title: .proxyServer) {
            SettingsField(label: .proxyHost) {
                TextField(L10n.text(.proxyHost), text: $draft.config.host).labelsHidden()
            }
            SettingsField(label: .proxyPort) {
                TextField(L10n.text(.proxyPort), text: $draft.port)
                    .labelsHidden()
                    .monospacedDigit()
                    .frame(width: 100)
            }
            Toggle(L10n.text(.proxyAuth), isOn: $draft.config.authEnabled).toggleStyle(.checkbox)
            if draft.config.authEnabled && !followsSystem {
                SettingsField(label: .proxyUsername) {
                    TextField(L10n.text(.proxyUsername), text: $draft.config.username).labelsHidden()
                }
                SettingsField(label: .proxyPassword) {
                    SecureField(L10n.text(.proxyPassword), text: password).labelsHidden()
                }
                Text(verbatim: L10n.text(.proxyPasswordHelp))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(followsSystem || testTask != nil)
        .opacity(followsSystem ? 0.50 : 1)

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Button(L10n.text(.testConnection), action: testConnection)
                Spacer()
                Button(L10n.text(.applyAndReload), action: applyAndReload).buttonStyle(.borderedProminent)
            }
            .disabled(testTask != nil)
            SettingsFeedback(isTesting: testTask != nil, result: result, success: appliedDraft == draft ? .proxyApplied : nil)
        }
        .onChange(of: draft) { _, _ in
            result = nil
        }
        .onDisappear { testTask?.cancel() }
    }

    private var password: Binding<String> {
        Binding(get: { draft.password ?? "" }, set: { draft.password = $0 })
    }

    private func candidate() throws -> ProxyConfigurationModel {
        var candidate = draft.config
        if candidate.mode != .system {
            guard let port = Int(draft.port.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw ProxyValidationError.invalidPort
            }
            candidate.port = port
            _ = try candidate.validatedEndpoint()
        }
        return candidate
    }

    private func testConnection() {
        do {
            let candidate = try candidate()
            let password = draft.password
            testTask = Task {
                let outcome = await store.testConnection(candidate: candidate, password: password)
                testTask = nil
                if !Task.isCancelled { result = outcome }
            }
        } catch {
            result = .failed(L10n.settingsError(error))
        }
    }

    private func applyAndReload() {
        do {
            let candidate = try candidate()
            prepareForProxyChange()
            try store.saveAndApply(config: candidate, password: draft.password)
            reload()
            draft = Draft(config: store.config)
            result = nil
            appliedDraft = draft
        } catch {
            result = .failed(L10n.settingsError(error))
        }
    }
}
