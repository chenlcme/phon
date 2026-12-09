import PhonCore
import SwiftUI

@MainActor
struct ChatDiffCardView: View {
    let messageID: UUID
    let proposal: PlaylistDiffProposal
    let applied: Bool
    let store: AIPlaylistAssistantStore

    var body: some View {
        let applying = store.applyingDiffID == proposal.id
        let writeError = store.diffWriteErrors[proposal.id]
        let selected = proposal.entries.filter(\.isSelected).count

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L10n.text(.aiDryRun), systemImage: "list.bullet.rectangle")
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 0)
                ForEach(Kind.allCases, id: \.self) { kind in
                    let count = proposal.entries.count { kind == Kind($0.operation) }
                    if count > 0 { badge("\(kind.symbol)\(count)", kind: kind) }
                }
            }
            Text(verbatim: L10n.format(proposal.playlistId == nil ? .aiNewPlaylist : .aiDiffTarget,
                                       store.targetName(for: proposal)))
                .font(.caption.weight(.medium))
                .foregroundStyle(AIPlaylistPalette.violet)
            if let description = proposal.newPlaylistDescription, !description.isEmpty {
                Text(verbatim: description).font(.caption2).foregroundStyle(.secondary)
            }
            Text(verbatim: proposal.summary).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                ForEach(proposal.entries) { entry in
                    entryRow(entry, locked: applying || applied || writeError != nil)
                    if entry.id != proposal.entries.last?.id { Divider() }
                }
            }
            if let writeError {
                Text(verbatim: writeError).font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Text(verbatim: L10n.format(.aiSelectedCount, selected)).foregroundStyle(.secondary)
                Spacer()
                if applied {
                    Label(L10n.text(.aiDiffApplied), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else if applying {
                    ProgressView().controlSize(.small)
                } else if writeError == nil {
                    Button(L10n.text(.aiConfirmDiff)) { store.applyDiff(messageID: messageID) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(selected == 0 || store.isWriting)
                }
            }
            .font(.caption)
        }
        .padding(9)
        .background(AIPlaylistPalette.violet.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AIPlaylistPalette.violet.opacity(0.20), lineWidth: 1))
    }

    private func entryRow(_ entry: PlaylistDiffEntry, locked: Bool) -> some View {
        let row = Row(entry.operation)
        return HStack(alignment: .top, spacing: 6) {
            Toggle(isOn: Binding(get: { entry.isSelected }, set: { _ in
                store.toggleDiffEntry(messageID: messageID, entryID: entry.id)
            })) {
                Text(verbatim: row.track.title)
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(locked)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: row.track.title).font(.caption.weight(.semibold))
                    if let id = row.track.setVideoId, let position = store.playlistPosition(for: id, in: proposal) {
                        Text(verbatim: L10n.format(.aiPlaylistPosition, position))
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if !row.track.artist.isEmpty {
                    Text(verbatim: row.track.artist).font(.caption2).foregroundStyle(.secondary)
                }
                if row.kind == .move {
                    Text(verbatim: row.anchor.map { L10n.format(.aiMoveBefore, store.anchorName($0, in: proposal)) }
                        ?? L10n.text(.aiMoveToEnd))
                        .font(.caption2).foregroundStyle(AIPlaylistPalette.cyan)
                }
                if let reason = row.track.reason, !reason.isEmpty {
                    Text(verbatim: reason).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if store.appliedEntryIDs.contains(entry.id) {
                Image(systemName: "checkmark").font(.caption2).foregroundStyle(.green)
                    .accessibilityLabel(L10n.text(.aiDiffApplied))
            }
            badge(L10n.text(row.kind.label), kind: row.kind)
            ChatAuditionButton(track: row.track, store: store)
        }
        .padding(.vertical, 5)
    }

    private func badge(_ text: String, kind: Kind) -> some View {
        Text(verbatim: text)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(kind.color)
            .padding(.vertical, 3)
            .padding(.horizontal, 5)
            .background(kind.color.opacity(0.11), in: Capsule())
    }

    private enum Kind: CaseIterable {
        case add, remove, move

        init(_ operation: PlaylistDiffOperation) {
            switch operation {
            case .add: self = .add
            case .remove: self = .remove
            case .move: self = .move
            }
        }

        var symbol: String {
            switch self {
            case .add: "+"
            case .remove: "−"
            case .move: "↕"
            }
        }

        var color: Color {
            switch self {
            case .add: .green
            case .remove: .pink
            case .move: AIPlaylistPalette.cyan
            }
        }

        var label: L10n.Key {
            switch self {
            case .add: .aiDiffAdd
            case .remove: .aiDiffRemove
            case .move: .aiDiffMove
            }
        }
    }

    private struct Row {
        let kind: Kind
        let track: YTMTrackItem
        let anchor: String?

        init(_ operation: PlaylistDiffOperation) {
            kind = Kind(operation)
            switch operation {
            case .add(let track):
                self.track = track
                anchor = nil
            case .remove(let videoID, let id, let title, let artist, let reason):
                track = YTMTrackItem(videoId: videoID, setVideoId: id, title: title, artist: artist, reason: reason)
                anchor = nil
            case .move(let videoID, let id, let before, let title, let artist, let reason):
                track = YTMTrackItem(videoId: videoID, setVideoId: id, title: title, artist: artist, reason: reason)
                anchor = before
            }
        }
    }
}
