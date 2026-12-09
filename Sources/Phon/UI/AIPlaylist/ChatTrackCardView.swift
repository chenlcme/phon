import PhonCore
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

private enum ChatActionTone {
    case primaryPlay
    case play
    case playing
    case replay
    case secondaryAdd
    case added

    var foreground: Color {
        switch self {
        case .primaryPlay: .white
        case .play: Color(red: 233 / 255, green: 224 / 255, blue: 1)
        case .playing: AIPlaylistPalette.cyan
        case .replay: AIPlaylistPalette.violet
        case .secondaryAdd: Color.white.opacity(0.92)
        case .added: Color(red: 110 / 255, green: 231 / 255, blue: 183 / 255)
        }
    }

    func fill(hovered: Bool) -> AnyShapeStyle {
        switch self {
        case .primaryPlay:
            let top = AIPlaylistPalette.violet.opacity(hovered ? 0.42 : 0.32)
            let bottom = AIPlaylistPalette.violet.opacity(hovered ? 0.28 : 0.20)
            return AnyShapeStyle(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
        case .play:
            return AnyShapeStyle(AIPlaylistPalette.violet.opacity(hovered ? 0.28 : 0.19))
        case .playing:
            return AnyShapeStyle(AIPlaylistPalette.cyan.opacity(hovered ? 0.27 : 0.18))
        case .replay:
            return AnyShapeStyle(AIPlaylistPalette.violet.opacity(hovered ? 0.19 : 0.11))
        case .secondaryAdd:
            return AnyShapeStyle(Color.white.opacity(hovered ? 0.14 : 0.08))
        case .added:
            return AnyShapeStyle(Color.green.opacity(0.14))
        }
    }

    func border(hovered: Bool) -> Color {
        switch self {
        case .primaryPlay: AIPlaylistPalette.violet.opacity(hovered ? 0.62 : 0.46)
        case .play: AIPlaylistPalette.violet.opacity(hovered ? 0.48 : 0.34)
        case .playing: AIPlaylistPalette.cyan.opacity(hovered ? 0.56 : 0.42)
        case .replay: AIPlaylistPalette.violet.opacity(hovered ? 0.42 : 0.28)
        case .secondaryAdd: Color.white.opacity(hovered ? 0.25 : 0.15)
        case .added: Color.green.opacity(0.30)
        }
    }
}

@MainActor
private struct ChatPillActionButton: View {
    let title: String
    let badge: String?
    let symbol: String
    let tone: ChatActionTone
    let height: CGFloat
    let cornerRadius: CGFloat
    let isLoading: Bool
    let isDisabled: Bool
    let dimWhenDisabled: Bool
    let action: () -> Void

    @ViewState private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(title: String, badge: String? = nil, symbol: String, tone: ChatActionTone,
         height: CGFloat = 30, cornerRadius: CGFloat = 8,
         isLoading: Bool = false, isDisabled: Bool = false, dimWhenDisabled: Bool = true,
         action: @escaping () -> Void) {
        self.title = title
        self.badge = badge
        self.symbol = symbol
        self.tone = tone
        self.height = height
        self.cornerRadius = cornerRadius
        self.isLoading = isLoading
        self.isDisabled = isDisabled
        self.dimWhenDisabled = dimWhenDisabled
        self.action = action
    }

    var body: some View {
        let hovered = isHovered && !isDisabled
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                }
                Text(verbatim: title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if let badge {
                    Text(verbatim: badge)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(tone.foreground.opacity(0.14), in: Capsule())
                }
            }
            .foregroundStyle(tone.foreground)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .padding(.horizontal, 10)
            .background(tone.fill(hovered: hovered), in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(tone.border(hovered: hovered), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
            .opacity(isDisabled && dimWhenDisabled ? 0.42 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
    }
}

@MainActor
struct ChatTrackBatchBar: View {
    let messageID: UUID
    let tracks: [YTMTrackItem]
    let store: AIPlaylistAssistantStore

    var body: some View {
        let queueStatus = store.queueStatus(for: messageID)
        let loadingQueue = store.isLoadingQueue(in: messageID)
        let allAdded = tracks.allSatisfy { store.isAdded($0.videoId) }
        let addingAny = store.isAddingTracks(in: messageID)
        let addDisabled = allAdded || store.selectedPlaylistID == nil || store.isWriting

        HStack(spacing: 8) {
            playAllButton(status: queueStatus, isLoading: loadingQueue)
            ChatPillActionButton(
                title: L10n.text(allAdded ? .aiAllAdded : .aiAddAll),
                symbol: allAdded ? "checkmark" : "text.badge.plus",
                tone: allAdded ? .added : .secondaryAdd,
                height: 32,
                cornerRadius: 9,
                isLoading: addingAny,
                isDisabled: addDisabled,
                dimWhenDisabled: !allAdded
            ) {
                store.addAllTracks(in: messageID)
            }
        }
    }

    private func playAllButton(status: QueuePlaybackStatus, isLoading: Bool) -> some View {
        let config: (title: String, badge: String?, symbol: String, tone: ChatActionTone) = switch status {
        case .idle:
            (L10n.text(.aiPlayAll), nil, "play.fill", .primaryPlay)
        case .playing(let current, let total):
            (L10n.text(.aiPauseAll), "\(current)/\(total)", "pause.fill", .playing)
        case .paused(let current, let total):
            (L10n.text(.aiResumeAll), "\(current)/\(total)", "play.fill", .primaryPlay)
        }
        return ChatPillActionButton(
            title: config.title,
            badge: config.badge,
            symbol: config.symbol,
            tone: config.tone,
            height: 32,
            cornerRadius: 9,
            isLoading: isLoading,
            isDisabled: store.auditioningVideoID != nil
        ) {
            store.togglePlayAll(in: messageID)
        }
    }
}

@MainActor
struct ChatTrackCardView: View {
    let track: YTMTrackItem
    let messageID: UUID
    let store: AIPlaylistAssistantStore

    var body: some View {
        let playbackAction = store.playbackAction(for: track)
        let isPlaying = playbackAction == .pause

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                artwork(isPlaying: isPlaying)

                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Text(verbatim: track.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if !track.durationText.isEmpty {
                    Text(verbatim: track.durationText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let reason = track.reason, !reason.isEmpty {
                Text(verbatim: reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                playButton(for: playbackAction)
                addButton
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            isPlaying ? AIPlaylistPalette.cyan.opacity(0.08) : Color.black.opacity(0.24),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isPlaying ? AIPlaylistPalette.cyan.opacity(0.36) : Color.white.opacity(0.08),
                              lineWidth: 1)
        )
    }

    private func artwork(isPlaying: Bool) -> some View {
        AsyncImage(url: track.thumbnailURL) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Rectangle().fill(.white.opacity(0.07))
                    .overlay { Image(systemName: "music.note").foregroundStyle(.secondary) }
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(isPlaying ? AIPlaylistPalette.cyan.opacity(0.55) : Color.white.opacity(0.10),
                              lineWidth: isPlaying ? 1.2 : 0.5)
        )
        .accessibilityHidden(true)
    }

    private func playButton(for action: TrackPlaybackAction) -> some View {
        let config: (title: L10n.Key, symbol: String, tone: ChatActionTone) = switch action {
        case .play: (.aiPlay, "play.fill", .play)
        case .pause: (.aiPause, "pause.fill", .playing)
        case .replay: (.aiReplay, "arrow.counterclockwise", .replay)
        }
        return ChatPillActionButton(
            title: L10n.text(config.title),
            symbol: config.symbol,
            tone: config.tone,
            height: 30,
            cornerRadius: 8,
            isLoading: store.auditioningVideoID == track.videoId,
            isDisabled: store.auditioningVideoID != nil
        ) {
            store.audition(track: track, in: messageID)
        }
    }

    private var addButton: some View {
        let added = store.isAdded(track.videoId)
        let adding = store.addingVideoIDs.contains(track.videoId)
        let disabled = added || store.isWriting || store.selectedPlaylistID == nil
        return ChatPillActionButton(
            title: L10n.text(added ? .aiAdded : .aiAdd),
            symbol: added ? "checkmark" : "plus",
            tone: added ? .added : .secondaryAdd,
            height: 30,
            cornerRadius: 8,
            isLoading: adding,
            isDisabled: disabled,
            dimWhenDisabled: !added
        ) {
            store.addTrack(track)
        }
    }
}

@MainActor
struct ChatAuditionButton: View {
    let track: YTMTrackItem
    let store: AIPlaylistAssistantStore

    @ViewState private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let action = store.playbackAction(for: track)
        let config: (label: L10n.Key, symbol: String, tone: ChatActionTone) = switch action {
        case .play: (.aiPlay, "play.fill", .play)
        case .pause: (.aiPause, "pause.fill", .playing)
        case .replay: (.aiReplay, "arrow.counterclockwise", .replay)
        }
        let disabled = store.auditioningVideoID != nil
        let hovered = isHovered && !disabled

        Button { store.audition(track: track) } label: {
            Group {
                if store.auditioningVideoID == track.videoId {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: config.symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                }
            }
            .frame(width: 30, height: 28)
            .foregroundStyle(config.tone.foreground)
            .background(config.tone.fill(hovered: hovered), in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(config.tone.border(hovered: hovered), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .opacity(disabled ? 0.45 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .accessibilityLabel(L10n.text(config.label))
        .help(L10n.text(config.label))
    }
}
