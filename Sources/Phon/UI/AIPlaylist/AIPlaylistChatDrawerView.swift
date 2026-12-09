import PhonCore
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

enum AIPlaylistPalette {
    static let background = Color(red: 20 / 255, green: 20 / 255, blue: 24 / 255)
    static let violet = Color(red: 167 / 255, green: 139 / 255, blue: 250 / 255)
    static let cyan = Color(red: 56 / 255, green: 189 / 255, blue: 248 / 255)
    static let border = Color.white.opacity(0.09)
}

@MainActor
struct AIPlaylistChatDrawerView: View {
    static let width: CGFloat = 400

    let store: AIPlaylistAssistantStore
    let openSettings: () -> Void
    let close: () -> Void

    @ViewState private var draft = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let starters: [L10n.Key] = [.aiStarterSimilar, .aiStarterAmbient, .aiStarterCleanup, .aiStarterReorder]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            targetPlaylist
            Divider()
            conversation
            if let error = store.actionErrorText {
                Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.circle") }
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            Divider()
            composer
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background(AIPlaylistPalette.background)
        .overlay(alignment: .leading) {
            Rectangle().fill(AIPlaylistPalette.border).frame(width: 0.5).allowsHitTesting(false)
        }
        .tint(AIPlaylistPalette.violet)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(AIPlaylistPalette.violet)
                    .accessibilityHidden(true)
                Text(verbatim: L10n.text(.aiAssistant))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                iconButton("arrow.counterclockwise", .aiResetChat) {
                    store.resetConversation()
                    draft = ""
                }
                .disabled(store.isWriting || (store.messages.isEmpty && draft.isEmpty))
                iconButton("xmark", .aiCloseDrawer, action: close)
            }
            Button(action: openSettings) {
                let config = store.aiSettings.config
                let provider: L10n.Key = config.protocolType == .openAICompatible ? .presetOpenAI : .presetClaude
                HStack(spacing: 6) {
                    Text(verbatim: "\(L10n.text(provider)) · \(config.modelName)")
                        .lineLimit(1)
                    Image(systemName: "gearshape")
                        .accessibilityHidden(true)
                }
                .font(.caption)
                .foregroundStyle(AIPlaylistPalette.violet)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(AIPlaylistPalette.violet.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(L10n.text(.settingsAI))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(
            LinearGradient(colors: [AIPlaylistPalette.violet.opacity(0.15), AIPlaylistPalette.cyan.opacity(0.04)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
    }

    private var targetPlaylist: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Image(systemName: "music.note.list").foregroundStyle(AIPlaylistPalette.violet).accessibilityHidden(true)
                Text(verbatim: L10n.text(.aiTargetPlaylist)).font(.caption.weight(.semibold))
                if store.playlists.isEmpty {
                    Text(verbatim: L10n.text(.aiNoPlaylistSelected)).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                } else {
                    Picker(selection: Binding(get: { store.selectedPlaylistID }, set: { store.selectedPlaylistID = $0 })) {
                        if store.selectedPlaylistID == nil {
                            Text(verbatim: L10n.text(.aiNoPlaylistSelected)).tag(nil as String?)
                        }
                        ForEach(store.playlists) { playlist in
                            Text(verbatim: playlist.title).tag(Optional(playlist.id))
                        }
                    } label: {
                        Text(verbatim: L10n.text(.aiTargetPlaylist))
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(store.isWriting)
                }
                if store.isRefreshing {
                    ProgressView().controlSize(.small).frame(width: 24)
                } else {
                    iconButton("arrow.clockwise", .aiRefreshPlaylists) {
                        Task { await store.refreshPlaylists() }
                    }
                    .disabled(store.isWriting)
                }
            }
            if let error = store.playlistErrorText {
                Text(verbatim: error).font(.caption).foregroundStyle(.secondary)
            } else if store.playlists.isEmpty, !store.isRefreshing {
                Text(verbatim: L10n.text(.aiNoPlaylists)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var conversation: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if store.messages.isEmpty {
                        intro
                    }
                    ForEach(store.messages) { message in
                        if message.role == .user { userBubble(message) }
                        else { assistantBubble(message) }
                    }
                    if store.isBusy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(verbatim: store.statusText ?? L10n.text(.aiThinking)).foregroundStyle(.secondary)
                            Button(L10n.text(.aiStop), action: store.cancelCurrentTurn).controlSize(.small)
                        }
                        .font(.caption)
                        .padding(8)
                        .background(.white.opacity(0.05), in: Capsule())
                    }
                    Color.clear.frame(height: 1).id("chat-bottom").accessibilityHidden(true)
                }
                .padding(14)
            }
            .onChange(of: store.messages.count) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    reader.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "sparkles")
                .font(.title2)
                .foregroundStyle(AIPlaylistPalette.violet)
                .accessibilityHidden(true)
            Text(verbatim: L10n.text(.aiIntro)).font(.subheadline).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                ForEach(starters, id: \.self) { key in promptButton(key) }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }

    private func userBubble(_ message: AIChatMessage) -> some View {
        Text(verbatim: message.text)
            .font(.callout)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AIPlaylistPalette.violet.opacity(0.17), in: RoundedRectangle(cornerRadius: 14))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 34)
    }

    private func assistantBubble(_ message: AIChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if !message.toolBadges.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 5) {
                        ForEach(message.toolBadges, id: \.self) { badge in
                            Text(verbatim: badge).font(.caption2.weight(.medium))
                                .padding(.vertical, 3).padding(.horizontal, 6)
                                .foregroundStyle(AIPlaylistPalette.cyan)
                                .background(AIPlaylistPalette.cyan.opacity(0.09), in: Capsule())
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            if !message.text.isEmpty {
                let markdown = try? AttributedString(markdown: message.text,
                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
                Text(markdown ?? AttributedString(message.text))
                    .font(.callout)
                    .foregroundStyle(message.isError ? Color.orange : Color.primary)
                    .textSelection(.enabled)
            }
            if message.tracks.count > 1 {
                ChatTrackBatchBar(messageID: message.id, tracks: message.tracks, store: store)
            }
            ForEach(message.tracks, id: \.videoId) { track in
                ChatTrackCardView(track: track, messageID: message.id, store: store)
            }
            if let proposal = message.diffProposal {
                ChatDiffCardView(messageID: message.id, proposal: proposal, applied: message.diffApplied, store: store)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AIPlaylistPalette.border, lineWidth: 1))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !store.messages.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 5) {
                        ForEach(starters, id: \.self) { key in promptButton(key) }
                    }
                }
                .scrollIndicators(.hidden)
            }
            HStack(spacing: 8) {
                TextField(L10n.text(.aiComposerPlaceholder), text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: "arrow.up").fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(L10n.text(.aiSend))
                .help(L10n.text(.aiSend))
                .disabled(store.isBusy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
    }

    private func send() {
        guard !store.isBusy, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.sendMessage(draft)
        draft = ""
    }

    private func promptButton(_ key: L10n.Key) -> some View {
        Button { store.sendMessage(L10n.text(key)) } label: {
            Text(verbatim: L10n.text(key))
                .font(.caption)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(AIPlaylistPalette.violet.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(store.isBusy)
    }

    private func iconButton(_ symbol: String, _ label: L10n.Key, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 23)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text(label))
        .help(L10n.text(label))
    }
}
