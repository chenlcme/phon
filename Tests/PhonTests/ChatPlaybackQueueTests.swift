import Foundation
import Testing
@testable import PhonCore

struct ChatPlaybackQueueTests {
    @Test func unplayedTrackTransitionsFromPlayToPauseToReplay() {
        var state = ChatPlaybackQueueState()

        #expect(state.action(for: "trackA", currentVideoID: nil, isPlaying: false) == .play)

        _ = state.handlePlaybackUpdate(videoID: "trackA", isPlaying: true, currentTime: 1, duration: 180)
        #expect(state.action(for: "trackA", currentVideoID: "trackA", isPlaying: true) == .pause)

        // Paused on the same track -> button switches to replay.
        _ = state.handlePlaybackUpdate(videoID: "trackA", isPlaying: false, currentTime: 20, duration: 180)
        #expect(state.action(for: "trackA", currentVideoID: "trackA", isPlaying: false) == .replay)

        // Switched to another track -> previous track stays replay, new unplayed track is pause.
        _ = state.handlePlaybackUpdate(videoID: "trackB", isPlaying: true, currentTime: 0, duration: 200)
        #expect(state.action(for: "trackA", currentVideoID: "trackB", isPlaying: true) == .replay)
        #expect(state.action(for: "trackB", currentVideoID: "trackB", isPlaying: true) == .pause)
        #expect(state.action(for: "trackC", currentVideoID: "trackB", isPlaying: true) == .play)
    }

    @Test func playAllAdvancesThroughQueueOnTrackEnded() {
        var state = ChatPlaybackQueueState()
        let messageID = UUID()

        let first = state.startPlayAll(messageID: messageID, videoIDs: ["t1", "t2", "t3"])
        #expect(first == "t1")
        #expect(state.queueStatus(for: messageID, currentVideoID: "old", isPlaying: true) == .playing(current: 1, total: 3))

        // Transient update from previous song before t1 starts must not mark old song or kill queue.
        let transient = state.handlePlaybackUpdate(videoID: "old", isPlaying: true, currentTime: 50, duration: 180)
        #expect(transient == nil)
        #expect(!state.playedVideoIDs.contains("old"))
        #expect(state.activeQueue?.currentVideoID == "t1")

        // t1 confirmed started.
        state.confirmQueueTrackStarted("t1")
        _ = state.handlePlaybackUpdate(videoID: "t1", isPlaying: true, currentTime: 10, duration: 180)
        #expect(state.action(for: "t1", currentVideoID: "t1", isPlaying: true) == .pause)

        // t1 ends -> advances to t2.
        let second = state.handleTrackEnded(videoID: "t1")
        #expect(second == "t2")
        #expect(state.activeQueue?.currentVideoID == "t2")

        state.confirmQueueTrackStarted("t2")
        #expect(state.action(for: "t1", currentVideoID: "t2", isPlaying: true) == .replay)
        #expect(state.queueStatus(for: messageID, currentVideoID: "t2", isPlaying: true) == .playing(current: 2, total: 3))

        // t2 ends -> advances to t3.
        let third = state.handleTrackEnded(videoID: "t2")
        #expect(third == "t3")
        state.confirmQueueTrackStarted("t3")
        #expect(state.queueStatus(for: messageID, currentVideoID: "t3", isPlaying: true) == .playing(current: 3, total: 3))

        // t3 ends -> queue finishes cleanly.
        let finished = state.handleTrackEnded(videoID: "t3")
        #expect(finished == nil)
        #expect(state.activeQueue == nil)
        #expect(state.queueStatus(for: messageID, currentVideoID: "t3", isPlaying: false) == .idle)
        #expect(state.action(for: "t3", currentVideoID: "t3", isPlaying: false) == .replay)
    }

    @Test func gaplessNearEndAutoRadioAdvancesToNextQueuedTrack() {
        var state = ChatPlaybackQueueState()
        let messageID = UUID()

        _ = state.startPlayAll(messageID: messageID, videoIDs: ["t1", "t2"])
        state.confirmQueueTrackStarted("t1")
        _ = state.handlePlaybackUpdate(videoID: "t1", isPlaying: true, currentTime: 179.2, duration: 180.0)

        // YouTube gapless switched to unrelated radio track right at the end of t1.
        let next = state.handlePlaybackUpdate(videoID: "radioX", isPlaying: true, currentTime: 0, duration: 210)
        #expect(next == "t2")
        #expect(state.activeQueue?.currentVideoID == "t2")
    }

    @Test func manualTrackSwitchMidSongCancelsActiveQueue() {
        var state = ChatPlaybackQueueState()
        let messageID = UUID()

        _ = state.startPlayAll(messageID: messageID, videoIDs: ["t1", "t2"])
        state.confirmQueueTrackStarted("t1")
        _ = state.handlePlaybackUpdate(videoID: "t1", isPlaying: true, currentTime: 35, duration: 180)

        // User clicked another song in the main player mid-song.
        let next = state.handlePlaybackUpdate(videoID: "otherSong", isPlaying: true, currentTime: 0, duration: 200)
        #expect(next == nil)
        #expect(state.activeQueue == nil)
    }

    @Test func selectingTrackInsideActiveQueueMessageUpdatesIndex() {
        var state = ChatPlaybackQueueState()
        let messageID = UUID()
        let otherMessageID = UUID()

        _ = state.startPlayAll(messageID: messageID, videoIDs: ["t1", "t2", "t3"])
        state.confirmQueueTrackStarted("t1")

        state.selectSingleTrack("t3", in: messageID)
        #expect(state.activeQueue?.currentIndex == 2)
        #expect(state.activeQueue?.currentVideoID == "t3")

        state.selectSingleTrack("external", in: otherMessageID)
        #expect(state.activeQueue == nil)
    }

    @Test func resetClearsPlayedHistoryAndQueue() {
        var state = ChatPlaybackQueueState()
        let messageID = UUID()

        _ = state.startPlayAll(messageID: messageID, videoIDs: ["t1", "t2"])
        state.confirmQueueTrackStarted("t1")
        state.reset()

        #expect(state.playedVideoIDs.isEmpty)
        #expect(state.activeQueue == nil)
        #expect(state.action(for: "t1", currentVideoID: nil, isPlaying: false) == .play)
    }
}
