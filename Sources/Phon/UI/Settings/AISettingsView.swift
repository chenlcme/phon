import PhonCore
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct AISettingsView: View {
    struct Draft: Equatable {
        var config: LLMEndpointConfig
        var apiKey: String?
    }

    @Binding var draft: Draft
    let store: AISettingsStore
    let proxyStore: ProxySettingsStore

    @ViewState private var isKeyVisible = false
    @ViewState private var revealedKey: String?
    @ViewState private var testTask: Task<Void, Never>?
    @ViewState private var result: ModelTestResult?
    @ViewState private var savedDraft: Draft?

    var body: some View {
        SettingsCard {
            Picker(selection: $draft.config.protocolType) {
                Text(verbatim: L10n.text(.openAICompatible)).tag(LLMProtocol.openAICompatible)
                Text(verbatim: L10n.text(.claudeCompatible)).tag(LLMProtocol.claudeCompatible)
            } label: {
                Text(verbatim: L10n.text(.modelProtocol))
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            let endpoint = try? draft.config.resolvedEndpointURL()
            LabeledContent {
                Text(verbatim: endpoint?.absoluteString ?? L10n.text(.invalidModelURL))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            } label: {
                Text(verbatim: L10n.text(.modelEndpoint))
            }

            HStack(spacing: 8) {
                ForEach(LLMQuickPreset.allCases, id: \.self) { preset in
                    Button(L10n.text(preset.titleKey)) {
                        draft = Draft(config: preset.config)
                        hideKey()
                    }
                }
            }
        }
        .disabled(testTask != nil)

        SettingsCard(title: .modelConfiguration) {
            SettingsField(label: .modelBaseURL) {
                TextField(L10n.text(.modelBaseURL), text: $draft.config.baseURL).labelsHidden()
            }
            SettingsField(label: .modelAPIKey) {
                if isKeyVisible {
                    TextField(L10n.text(.modelAPIKey), text: apiKey).labelsHidden()
                } else {
                    SecureField(L10n.text(.modelAPIKey), text: apiKey).labelsHidden()
                }
                Button(L10n.text(isKeyVisible ? .hideAPIKey : .showAPIKey), action: toggleKeyVisibility)
            }
            Text(verbatim: L10n.text(.modelAPIKeyHelp))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SettingsField(label: .modelName) {
                TextField(L10n.text(.modelName), text: $draft.config.modelName).labelsHidden()
            }
            Toggle(L10n.text(.modelUseProxy), isOn: $draft.config.useAppProxy).toggleStyle(.switch).controlSize(.small)
        }
        .disabled(testTask != nil)

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Button(L10n.text(.testModelConnection), action: testConnection)
                Spacer()
                Button(L10n.text(.saveConfig), action: save).buttonStyle(.borderedProminent)
            }
            .disabled(testTask != nil)
            SettingsFeedback(isTesting: testTask != nil, result: result, success: savedDraft == draft ? .configSaved : nil)
        }
        .onChange(of: draft) { previous, current in
            result = nil
            if previous.config.baseURL != current.config.baseURL || previous.config.protocolType != current.config.protocolType {
                hideKey()
            }
        }
        .onDisappear {
            testTask?.cancel()
            hideKey()
        }
    }

    private var apiKey: Binding<String> {
        Binding(get: { draft.apiKey ?? revealedKey ?? "" }, set: { draft.apiKey = $0 })
    }

    private func toggleKeyVisibility() {
        if isKeyVisible {
            hideKey()
        } else {
            if draft.apiKey == nil, store.canReuseAPIKey(for: draft.config) {
                revealedKey = store.loadAPIKey()
            }
            isKeyVisible = true
        }
    }

    private func hideKey() {
        isKeyVisible = false
        revealedKey = nil
    }

    private func testConnection() {
        let candidate = draft.config
        let enteredKey = draft.apiKey
        let revealedKey = revealedKey
        testTask = Task {
            let credential = enteredKey ?? (store.canReuseAPIKey(for: candidate) ? (revealedKey ?? store.loadAPIKey()) : "")
            let outcome = await store.testModelConnection(candidate: candidate, apiKey: credential, proxyStore: proxyStore)
            testTask = nil
            if !Task.isCancelled { result = outcome }
        }
    }

    private func save() {
        do {
            try store.save(config: draft.config, apiKey: draft.apiKey)
            draft = Draft(config: store.config)
            hideKey()
            result = nil
            savedDraft = draft
        } catch {
            result = .failed(L10n.settingsError(error))
        }
    }
}

private extension LLMQuickPreset {
    var titleKey: L10n.Key {
        switch self {
        case .openAI: .presetOpenAI
        case .claude: .presetClaude
        case .deepseek: .presetDeepSeek
        case .ollama: .presetOllama
        }
    }
}
