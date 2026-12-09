import Foundation

public enum TrackPlaybackAction: Equatable, Sendable {
    case play
    case pause
    case replay
}

public enum QueuePlaybackStatus: Equatable, Sendable {
    case idle
    case playing(current: Int, total: Int)
    case paused(current: Int, total: Int)
}

public struct ChatPlaybackQueueState: Equatable, Sendable {
    public struct ActiveQueue: Equatable, Sendable {
        public let messageID: UUID
        public let videoIDs: [String]
        public var currentIndex: Int
        public var awaitingTrackStart: Bool
        public var lastCurrentTime: Double
        public var lastDuration: Double

        public var currentVideoID: String? {
            videoIDs.indices.contains(currentIndex) ? videoIDs[currentIndex] : nil
        }

        public var nextVideoID: String? {
            let nextIndex = currentIndex + 1
            return videoIDs.indices.contains(nextIndex) ? videoIDs[nextIndex] : nil
        }

        public init(messageID: UUID, videoIDs: [String], currentIndex: Int = 0,
                    awaitingTrackStart: Bool = true, lastCurrentTime: Double = 0, lastDuration: Double = 0) {
            self.messageID = messageID
            self.videoIDs = videoIDs
            self.currentIndex = currentIndex
            self.awaitingTrackStart = awaitingTrackStart
            self.lastCurrentTime = lastCurrentTime
            self.lastDuration = lastDuration
        }
    }

    public private(set) var playedVideoIDs: Set<String> = []
    public private(set) var activeQueue: ActiveQueue?

    public init() {}

    public func action(for videoID: String, currentVideoID: String?, isPlaying: Bool) -> TrackPlaybackAction {
        if currentVideoID == videoID, isPlaying {
            return .pause
        }
        if playedVideoIDs.contains(videoID) {
            return .replay
        }
        return .play
    }

    public func queueStatus(for messageID: UUID, currentVideoID: String?, isPlaying: Bool) -> QueuePlaybackStatus {
        guard let queue = activeQueue, queue.messageID == messageID, !queue.videoIDs.isEmpty else {
            return .idle
        }
        let position = min(queue.currentIndex + 1, queue.videoIDs.count)
        if isPlaying, queue.awaitingTrackStart || currentVideoID == queue.currentVideoID {
            return .playing(current: position, total: queue.videoIDs.count)
        }
        return .paused(current: position, total: queue.videoIDs.count)
    }

    public mutating func markPlayed(_ videoID: String) {
        guard !videoID.isEmpty else { return }
        playedVideoIDs.insert(videoID)
    }

    /// Starts playing all tracks for a message from index 0 and returns the first video ID.
    @discardableResult
    public mutating func startPlayAll(messageID: UUID, videoIDs: [String]) -> String? {
        let validIDs = videoIDs.filter { !$0.isEmpty }
        guard let first = validIDs.first else {
            activeQueue = nil
            return nil
        }
        activeQueue = ActiveQueue(messageID: messageID, videoIDs: validIDs, currentIndex: 0, awaitingTrackStart: true)
        return first
    }

    /// Updates queue state when the user explicitly plays a single track from the chat drawer.
    public mutating func selectSingleTrack(_ videoID: String, in messageID: UUID?) {
        guard let queue = activeQueue else { return }
        if let messageID, queue.messageID == messageID, let index = queue.videoIDs.firstIndex(of: videoID) {
            activeQueue?.currentIndex = index
            activeQueue?.awaitingTrackStart = true
            activeQueue?.lastCurrentTime = 0
            activeQueue?.lastDuration = 0
        } else {
            activeQueue = nil
        }
    }

    /// Clears the active queue without erasing played-track history.
    public mutating func clearQueue() {
        activeQueue = nil
    }

    /// Marks that a playTrack call for the current queue item succeeded.
    public mutating func confirmQueueTrackStarted(_ videoID: String) {
        markPlayed(videoID)
        guard var queue = activeQueue, queue.currentVideoID == videoID else { return }
        queue.awaitingTrackStart = false
        queue.lastCurrentTime = 0
        queue.lastDuration = 0
        activeQueue = queue
    }

    /// Handles a natural `ended` event for a track; returns the next video ID to play if the queue advances.
    public mutating func handleTrackEnded(videoID: String) -> String? {
        guard !videoID.isEmpty else { return nil }
        markPlayed(videoID)
        guard var queue = activeQueue, !queue.awaitingTrackStart, queue.currentVideoID == videoID else {
            return nil
        }
        let nextIndex = queue.currentIndex + 1
        guard queue.videoIDs.indices.contains(nextIndex) else {
            activeQueue = nil
            return nil
        }
        queue.currentIndex = nextIndex
        queue.awaitingTrackStart = true
        queue.lastCurrentTime = 0
        queue.lastDuration = 0
        activeQueue = queue
        return queue.videoIDs[nextIndex]
    }

    /// Observes live playback updates. Records played tracks and handles gapless end-of-track transitions
    /// or user-initiated track switches away from the active queue.
    public mutating func handlePlaybackUpdate(videoID: String?, isPlaying: Bool,
                                              currentTime: Double, duration: Double) -> String? {
        let ignoringTransientTrack = activeQueue?.awaitingTrackStart == true && videoID != activeQueue?.currentVideoID
        if isPlaying, !ignoringTransientTrack, let videoID, !videoID.isEmpty {
            playedVideoIDs.insert(videoID)
        }
        guard var queue = activeQueue, let expectedID = queue.currentVideoID else {
            return nil
        }

        if videoID == expectedID {
            if isPlaying {
                queue.awaitingTrackStart = false
            }
            if currentTime.isFinite, currentTime >= 0 {
                queue.lastCurrentTime = max(queue.lastCurrentTime, currentTime)
            }
            if duration.isFinite, duration > 0 {
                queue.lastDuration = duration
            }
            activeQueue = queue
            return nil
        }

        // Ignore stale videoId snapshots while waiting for our requested queue track to load.
        guard !queue.awaitingTrackStart else {
            return nil
        }

        // If the track switched away right near the end (e.g. YouTube gapless auto-radio),
        // advance to our next queued track instead of surrendering to auto-radio.
        if let videoID, !videoID.isEmpty {
            let nearEnd = queue.lastDuration > 0 && queue.lastCurrentTime >= max(0, queue.lastDuration - 3.0)
            if nearEnd {
                return handleTrackEnded(videoID: expectedID)
            }
            // User manually picked another song in the main player; stop driving the queue.
            activeQueue = nil
        }
        return nil
    }

    public mutating func reset() {
        playedVideoIDs.removeAll()
        activeQueue = nil
    }
}
