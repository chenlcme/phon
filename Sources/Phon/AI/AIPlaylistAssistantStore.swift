import Foundation
import PhonCore
import Observation

@MainActor @Observable
final class AIPlaylistAssistantStore {
    private(set) var messages: [AIChatMessage] = []
    private(set) var playlists: [YTMPlaylistSummary] = []
    var selectedPlaylistID: String?
    private(set) var addedVideoIDsByPlaylist: [String: Set<String>] = [:]
    private(set) var addingVideoIDs: Set<String> = []
    private(set) var isBusy = false
    private(set) var statusText: String?
    private(set) var isRefreshing = false
    private(set) var playlistErrorText: String?
    private(set) var actionErrorText: String?
    private(set) var isWriting = false
    private(set) var auditioningVideoID: String?
    private(set) var playbackQueue = ChatPlaybackQueueState()
    private(set) var applyingDiffID: UUID?
    private(set) var appliedEntryIDs: Set<UUID> = []
    private(set) var diffWriteErrors: [UUID: String] = [:]

    let playback: PlaybackStateStore
    let aiSettings: AISettingsStore
    private let bridge: JSBridgeCoordinator
    private let proxySettings: ProxySettingsStore
    private var diffReviews: [UUID: AIPlaylistTools.Review] = [:]

    @ObservationIgnored private var turn: Task<Void, Never>?
    @ObservationIgnored private var turnID: UUID?
    @ObservationIgnored private var history: [[LLMMessage]] = []

    init(bridge: JSBridgeCoordinator, playback: PlaybackStateStore,
         aiSettings: AISettingsStore, proxySettings: ProxySettingsStore) {
        self.bridge = bridge
        self.playback = playback
        self.aiSettings = aiSettings
        self.proxySettings = proxySettings
        observePlayback()
    }

    func sendMessage(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isBusy else { return }
        let id = UUID()
        turnID = id
        let target = selectedPlaylistID
        let tools = AIPlaylistTools(bridge: bridge, playback: playback,
                                    selectedPlaylistID: selectedPlaylistID, playlists: playlists)
        messages.append(AIChatMessage(role: .user, text: text))
        isBusy = true
        statusText = L10n.text(.aiThinking)
        turn = Task { [weak self] in
            await self?.runTurn(id: id, text: text, target: target, tools: tools)
        }
    }

    func cancelCurrentTurn() { turn?.cancel() }

    func resetConversation() {
        guard !isWriting else { return }
        cancelCurrentTurn()
        turn = nil
        turnID = nil
        history.removeAll()
        messages.removeAll()
        playbackQueue.reset()
        diffReviews.removeAll()
        appliedEntryIDs.removeAll()
        diffWriteErrors.removeAll()
        actionErrorText = nil
        isBusy = false
        statusText = nil
    }

    func refreshPlaylists() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        playlistErrorText = nil
        defer { isRefreshing = false }
        do {
            updatePlaylists(try await bridge.playlistRequest(.listPlaylists, as: [YTMPlaylistSummary].self))
        } catch is CancellationError {
            return
        } catch {
            if case PlaylistBridgeError.rejected("not_signed_in") = error {
                playlists = []
                selectedPlaylistID = nil
                addedVideoIDsByPlaylist.removeAll()
            }
            playlistErrorText = Self.errorText(error)
        }
    }

    func playbackAction(for track: YTMTrackItem) -> TrackPlaybackAction {
        playbackQueue.action(for: track.videoId, currentVideoID: playback.videoId, isPlaying: playback.isPlaying)
    }

    func queueStatus(for messageID: UUID) -> QueuePlaybackStatus {
        playbackQueue.queueStatus(for: messageID, currentVideoID: playback.videoId, isPlaying: playback.isPlaying)
    }

    func isLoadingQueue(in messageID: UUID) -> Bool {
        playbackQueue.activeQueue?.messageID == messageID && auditioningVideoID != nil
    }

    func isAddingTracks(in messageID: UUID) -> Bool {
        guard let message = messages.first(where: { $0.id == messageID }) else { return false }
        return message.tracks.contains { addingVideoIDs.contains($0.videoId) }
    }

    func audition(track: YTMTrackItem, in messageID: UUID? = nil) {
        guard auditioningVideoID == nil else { return }
        actionErrorText = nil
        let action = playbackAction(for: track)
        if action == .pause {
            bridge.sendCommand("pause")
            return
        }
        playbackQueue.selectSingleTrack(track.videoId, in: messageID)
        startPlayback(videoID: track.videoId, restart: action == .replay, isQueueAdvance: false)
    }

    func togglePlayAll(in messageID: UUID) {
        guard auditioningVideoID == nil,
              let message = messages.first(where: { $0.id == messageID }),
              !message.tracks.isEmpty else { return }
        actionErrorText = nil
        switch queueStatus(for: messageID) {
        case .playing:
            bridge.sendCommand("pause")
        case .paused:
            if let currentID = playbackQueue.activeQueue?.currentVideoID {
                let restart = playback.videoId != currentID
                startPlayback(videoID: currentID, restart: restart, isQueueAdvance: true)
            } else if let firstID = playbackQueue.startPlayAll(messageID: messageID,
                                                               videoIDs: message.tracks.map(\.videoId)) {
                startPlayback(videoID: firstID, restart: true, isQueueAdvance: true)
            }
        case .idle:
            if let firstID = playbackQueue.startPlayAll(messageID: messageID,
                                                        videoIDs: message.tracks.map(\.videoId)) {
                startPlayback(videoID: firstID, restart: true, isQueueAdvance: true)
            }
        }
    }

    func handleTrackEnded(videoID: String) {
        guard auditioningVideoID == nil,
              let nextID = playbackQueue.handleTrackEnded(videoID: videoID) else { return }
        startPlayback(videoID: nextID, restart: true, isQueueAdvance: true)
    }

    private func startPlayback(videoID: String, restart: Bool, isQueueAdvance: Bool) {
        auditioningVideoID = videoID
        Task {
            defer { auditioningVideoID = nil }
            do {
                _ = try await bridge.playlistRequest(
                    .playTrack,
                    params: ["videoId": .string(videoID), "restart": .bool(restart)],
                    as: EmptyResponse.self
                )
                playbackQueue.confirmQueueTrackStarted(videoID)
            } catch {
                actionErrorText = Self.errorText(error)
                if isQueueAdvance { playbackQueue.clearQueue() }
            }
        }
    }

    private func observePlayback() {
        let snapshot = withObservationTracking {
            (videoID: playback.videoId, isPlaying: playback.isPlaying,
             currentTime: playback.currentTime, duration: playback.duration)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observePlayback() }
        }
        if let nextID = playbackQueue.handlePlaybackUpdate(
            videoID: snapshot.videoID, isPlaying: snapshot.isPlaying,
            currentTime: snapshot.currentTime, duration: snapshot.duration
        ), auditioningVideoID == nil {
            startPlayback(videoID: nextID, restart: true, isQueueAdvance: true)
        }
    }

    func isAdded(_ videoID: String) -> Bool {
        guard let selectedPlaylistID else { return false }
        return addedVideoIDsByPlaylist[selectedPlaylistID]?.contains(videoID) == true
    }

    func addTrack(_ track: YTMTrackItem) { addTracks([track]) }

    func addAllTracks(in messageID: UUID) {
        guard let message = messages.first(where: { $0.id == messageID }) else { return }
        addTracks(message.tracks)
    }

    func targetName(for proposal: PlaylistDiffProposal) -> String {
        proposal.newPlaylistTitle ?? diffReviews[proposal.id]?.playlist?.title ?? proposal.playlistId ?? ""
    }

    func anchorName(_ id: String, in proposal: PlaylistDiffProposal) -> String {
        diffReviews[proposal.id]?.tracks.first(where: { $0.setVideoId == id })?.title ?? id
    }

    func playlistPosition(for id: String, in proposal: PlaylistDiffProposal) -> Int? {
        diffReviews[proposal.id]?.tracks.firstIndex(where: { $0.setVideoId == id }).map { $0 + 1 }
    }

    func toggleDiffEntry(messageID: UUID, entryID: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == messageID }),
              let proposal = messages[index].diffProposal, !messages[index].diffApplied,
              applyingDiffID != proposal.id, diffWriteErrors[proposal.id] == nil,
              let entry = proposal.entries.firstIndex(where: { $0.id == entryID }) else { return }
        messages[index].diffProposal?.entries[entry].isSelected.toggle()
    }

    func applyDiff(messageID: UUID) {
        guard !isWriting, let message = messages.first(where: { $0.id == messageID }),
              let proposal = message.diffProposal, !message.diffApplied, diffWriteErrors[proposal.id] == nil,
              let review = diffReviews[proposal.id] else { return }
        let selected = proposal.entries.filter(\.isSelected)
        guard !selected.isEmpty else { return }

        isWriting = true
        applyingDiffID = proposal.id
        actionErrorText = nil
        Task {
            defer {
                applyingDiffID = nil
                isWriting = false
            }
            await writeDiff(proposal, selected: selected, review: review, messageID: messageID)
        }
    }

    private func runTurn(id: UUID, text: String, target: String?, tools: AIPlaylistTools) async {
        var tools = tools
        var badges: [String] = []
        var tracks: [YTMTrackItem] = []
        var seenVideoIDs: Set<String> = []
        var preview: AIPlaylistTools.Preview?
        var responseText = ""
        var turnError: String?
        var lastToolError: String?
        var stopped = false
        defer {
            if turnID == id {
                if let preview { diffReviews[preview.proposal.id] = preview.review }
                messages.append(AIChatMessage(role: .assistant, text: turnError ?? responseText, toolBadges: badges,
                                              tracks: tracks, diffProposal: preview?.proposal, isError: turnError != nil))
                if !stopped, turnError == nil { saveTurn(text: text, reply: responseText, tracks: tracks, preview: preview) }
                turn = nil
                turnID = nil
                isBusy = false
                statusText = nil
            }
        }

        do {
            try Task.checkCancellation()
            let config = aiSettings.config
            let session = try proxySettings.urlSessionConfiguration(reuseAppProxy: config.useAppProxy)
            let key = aiSettings.loadAPIKey()
            var context: [LLMMessage] = [.system(AIPlaylistTools.systemPrompt)]
            if let target {
                context.append(.system("The selected target playlist ID is " + target + "."))
            }
            context += history.flatMap { $0 }
            context.append(.user(text))

            for round in 0...6 {
                try Task.checkCancellation()
                statusText = L10n.text(.aiThinking)
                let reply = try await LLMClient.send(config: config, apiKey: key, messages: context,
                                                     tools: AIPlaylistTools.definitions, sessionConfiguration: session)
                try Task.checkCancellation()
                if reply.toolCalls.isEmpty {
                    responseText = reply.text
                    if responseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if let lastToolError { turnError = lastToolError }
                        else if tracks.isEmpty, preview == nil { throw LLMClientError.invalidResponse }
                    }
                    break
                }
                guard round < 6 else { throw LLMClientError.toolLoopExceeded }
                context.append(.assistant(text: reply.text, toolCalls: reply.toolCalls))
                for call in reply.toolCalls {
                    try Task.checkCancellation()
                    let content: String
                    if let name = AIPlaylistTools.Name(rawValue: call.name) {
                        let badge = L10n.text(name.label)
                        statusText = badge
                        if !badges.contains(badge) { badges.append(badge) }
                        do {
                            let output = try await tools.run(name, arguments: call.arguments)
                            try Task.checkCancellation()
                            content = output.content
                            for track in output.tracks where seenVideoIDs.insert(track.videoId).inserted {
                                tracks.append(track)
                            }
                            lastToolError = nil
                            if let newPreview = output.preview { preview = newPreview }
                            if name == .listPlaylists {
                                updatePlaylists(tools.playlists)
                                playlistErrorText = nil
                            }
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            let errorText = Self.errorText(error)
                            lastToolError = errorText
                            if case AIPlaylistTools.ToolError.invalidArguments(let detail) = error {
                                content = try AIPlaylistTools.toolJSON(["error": detail])
                            } else {
                                content = try AIPlaylistTools.toolJSON(["error": errorText])
                            }
                        }
                    } else {
                        content = #"{"error":"Unknown tool."}"#
                    }
                    context.append(.toolResult(toolCallId: call.id, name: call.name, content: content))
                }
            }
        } catch {
            stopped = Task.isCancelled || error is CancellationError
            if stopped { responseText = L10n.text(.aiStopped) }
            else { turnError = Self.errorText(error) }
        }
    }

    private func saveTurn(text: String, reply: String, tracks: [YTMTrackItem], preview: AIPlaylistTools.Preview?) {
        // Keep complete user/assistant pairs. Large tool responses stay in their original turn.
        var compact = String(reply.prefix(3000))
        if !tracks.isEmpty {
            let names = tracks.prefix(12).map { ["title": $0.title, "artist": $0.artist] }
            compact += "\nVerified search results: " + ((try? AIPlaylistTools.toolJSON(names)) ?? "[]")
        }
        if let preview {
            compact += "\nDry-run preview: " + String(preview.proposal.summary.prefix(500))
                + " (confirmation is handled in the app)."
        }
        guard !compact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        history.append([.user(String(text.prefix(3000))), .assistant(text: compact, toolCalls: [])])
        history = Array(history.suffix(8))
    }

    private func updatePlaylists(_ result: [YTMPlaylistSummary]) {
        playlists = result
        if !result.contains(where: { $0.id == selectedPlaylistID }) { selectedPlaylistID = result.first?.id }
    }

    private func addTracks(_ tracks: [YTMTrackItem]) {
        guard !isWriting, let playlistID = selectedPlaylistID,
              playlists.contains(where: { $0.id == playlistID }) else { return }
        var seen = addedVideoIDsByPlaylist[playlistID] ?? []
        let pending = tracks.filter { seen.insert($0.videoId).inserted }
        guard !pending.isEmpty else { return }
        isWriting = true
        actionErrorText = nil
        addingVideoIDs = Set(pending.map(\.videoId))
        Task {
            defer {
                isWriting = false
                addingVideoIDs.removeAll()
            }
            do {
                for (index, track) in pending.enumerated() {
                    if index > 0 { try await Task.sleep(for: .milliseconds(250)) }
                    _ = try await bridge.playlistRequest(.addTrack, params: [
                        "playlistId": .string(playlistID), "videoId": .string(track.videoId),
                    ], as: MutationResponse.self)
                    addedVideoIDsByPlaylist[playlistID, default: []].insert(track.videoId)
                    addingVideoIDs.remove(track.videoId)
                }
            } catch {
                actionErrorText = Self.errorText(error)
            }
        }
    }

    private func writeDiff(_ proposal: PlaylistDiffProposal, selected: [PlaylistDiffEntry],
                           review: AIPlaylistTools.Review, messageID: UUID) async {
        var attemptedWrite = false
        var written = 0
        var createdPlaylist: YTMPlaylistSummary?
        do {
            if let playlistID = proposal.playlistId {
                if !review.tracks.isEmpty {
                    let current = try await bridge.playlistRequest(.getTracks, params: [
                        "playlistId": .string(playlistID), "limit": .int(review.tracks.count),
                    ], as: [YTMTrackItem].self)
                    guard current.map(TrackIdentity.init) == review.tracks.map(TrackIdentity.init) else {
                        throw DiffError.playlistChanged
                    }
                }
                for offset in stride(from: 0, to: selected.count, by: 15) {
                    if offset > 0 { try await Task.sleep(for: .milliseconds(250)) }
                    let chunk = selected[offset..<min(offset + 15, selected.count)]
                    attemptedWrite = true
                    let result = try await bridge.playlistRequest(.applyMutations, params: [
                        "playlistId": .string(playlistID), "actions": .array(chunk.map { Self.editAction($0.operation) }),
                    ], as: MutationResponse.self)
                    guard (0...chunk.count).contains(result.appliedCount) else {
                        throw PlaylistBridgeError.invalidResponse
                    }
                    let applied = chunk.prefix(result.appliedCount)
                    appliedEntryIDs.formUnion(applied.map(\.id))
                    for entry in applied {
                        switch entry.operation {
                        case .add(let track): addedVideoIDsByPlaylist[playlistID, default: []].insert(track.videoId)
                        case .remove(let videoId, _, _, _, _): addedVideoIDsByPlaylist[playlistID]?.remove(videoId)
                        case .move: break
                        }
                    }
                    written += result.appliedCount
                    if let error = result.error { throw PlaylistBridgeError.rejected(error) }
                    guard result.appliedCount == chunk.count else { throw PlaylistBridgeError.invalidResponse }
                }
            } else if let title = proposal.newPlaylistTitle {
                let additions = selected.compactMap { entry -> JSONValue? in
                    if case .add(let track) = entry.operation { return .string(track.videoId) }
                    return nil
                }
                guard additions.count == selected.count else { throw PlaylistBridgeError.invalidResponse }
                attemptedWrite = true
                let result = try await bridge.playlistRequest(.createPlaylist, params: [
                    "title": .string(title), "description": .string(proposal.newPlaylistDescription ?? ""),
                    "videoIds": .array(additions),
                ], as: CreatedPlaylist.self)
                createdPlaylist = YTMPlaylistSummary(id: result.playlistId, title: title)
                addedVideoIDsByPlaylist[result.playlistId] = Set(additions.compactMap(\.stringValue))
                appliedEntryIDs.formUnion(selected.map(\.id))
            }
            if let index = messages.firstIndex(where: { $0.id == messageID }) { messages[index].diffApplied = true }
            await refreshPlaylists()
            if let createdPlaylist {
                if !playlists.contains(where: { $0.id == createdPlaylist.id }) { playlists.append(createdPlaylist) }
                selectedPlaylistID = createdPlaylist.id
            }
        } catch {
            let message = Self.errorText(error)
            if attemptedWrite {
                diffWriteErrors[proposal.id] = L10n.format(.aiDiffWriteUnconfirmed, written, message)
                await refreshPlaylists()
            } else if case DiffError.playlistChanged = error {
                diffWriteErrors[proposal.id] = message
            } else {
                actionErrorText = message
            }
        }
    }

    private static func editAction(_ operation: PlaylistDiffOperation) -> JSONValue {
        switch operation {
        case .add(let track):
            return .object(["action": .string("ACTION_ADD_VIDEO"), "addedVideoId": .string(track.videoId)])
        case .remove(let videoId, let id, _, _, _):
            return .object(["action": .string("ACTION_REMOVE_VIDEO"), "setVideoId": .string(id),
                            "removedVideoId": .string(videoId)])
        case .move(_, let id, let before, _, _, _):
            var action: [String: JSONValue] = ["action": .string("ACTION_MOVE_VIDEO_BEFORE"), "setVideoId": .string(id)]
            if let before { action["movedSetVideoIdSuccessor"] = .string(before) }
            return .object(action)
        }
    }

    private struct EmptyResponse: Decodable {}
    private struct CreatedPlaylist: Decodable { let playlistId: String }
    private struct MutationResponse: Decodable {
        let appliedCount: Int
        let error: String?
    }
    private struct TrackIdentity: Equatable {
        let videoID: String
        let setVideoID: String?
        init(_ track: YTMTrackItem) {
            videoID = track.videoId
            setVideoID = track.setVideoId
        }
    }
    private enum DiffError: Error { case playlistChanged }

    private static func errorText(_ error: any Error) -> String {
        switch error {
        case LLMClientError.invalidEndpoint: L10n.text(.invalidModelURL)
        case LLMClientError.missingModel: L10n.text(.missingModelName)
        case LLMClientError.httpStatus(let code, let detail):
            detail.isEmpty ? L10n.format(.connectionHTTPStatus, code) : L10n.format(.aiHTTPError, code, detail)
        case LLMClientError.invalidResponse: L10n.text(.connectionInvalidResponse)
        case LLMClientError.malformedToolArguments: L10n.text(.aiMalformedToolArguments)
        case LLMClientError.toolLoopExceeded: L10n.text(.aiToolLoopExceeded)
        case AIPlaylistTools.ToolError.invalidArguments: L10n.text(.aiInvalidToolArguments)
        case DiffError.playlistChanged: L10n.text(.aiPlaylistChanged)
        case PlaylistBridgeError.unavailable, PlaylistBridgeError.rejected("page_unavailable"): L10n.text(.aiPageUnavailable)
        case PlaylistBridgeError.timedOut, PlaylistBridgeError.rejected("timed_out"): L10n.text(.connectionTimedOut)
        case PlaylistBridgeError.rejected("not_signed_in"): L10n.text(.aiSignInHint)
        case PlaylistBridgeError.rejected("permission_denied"): L10n.text(.aiPlaylistPermission)
        case PlaylistBridgeError.rejected("rate_limited"): L10n.text(.connectionRateLimited)
        case PlaylistBridgeError.rejected("write_unconfirmed"): L10n.text(.aiWriteUnconfirmed)
        case PlaylistBridgeError.rejected, PlaylistBridgeError.invalidResponse: L10n.text(.aiPlaylistRequestFailed)
        default: L10n.settingsError(error)
        }
    }
}
