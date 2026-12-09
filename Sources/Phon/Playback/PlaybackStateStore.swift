import AppKit
import Foundation
import PhonCore
import Observation

struct PlaybackSnapshot: Decodable {
    let isPlaying: Bool
    let title: String
    let artist: String
    let album: String
    let artworkURL: URL?
    let videoId: String?
    let isLiked: Bool
    let currentTime: Double
    let duration: Double
}

@MainActor @Observable
final class PlaybackStateStore {
    private(set) var isPlaying = false
    private(set) var title = ""
    private(set) var artist = ""
    private(set) var album = ""
    private(set) var artworkURL: URL?
    private(set) var videoId: String?
    private(set) var isLiked = false
    private(set) var currentTime = 0.0
    private(set) var duration = 0.0
    private(set) var ambientColorRGB: (Double, Double, Double)?

    @ObservationIgnored private let artworkExtractor = ArtworkColorExtractor()
    @ObservationIgnored private var artworkTask: Task<Void, Never>?

    var cleanShareURL: URL? {
        videoId.flatMap(NavigationPolicy.cleanTrackURL(videoId:))
    }

    var trackTitle: String {
        guard !title.isEmpty, !artist.isEmpty else { return title }
        return L10n.format(.trackTitle, title, artist)
    }

    func update(_ snapshot: PlaybackSnapshot) {
        if isPlaying != snapshot.isPlaying { isPlaying = snapshot.isPlaying }
        if title != snapshot.title { title = snapshot.title }
        if artist != snapshot.artist { artist = snapshot.artist }
        if album != snapshot.album { album = snapshot.album }
        if videoId != snapshot.videoId { videoId = snapshot.videoId }
        if isLiked != snapshot.isLiked { isLiked = snapshot.isLiked }
        if currentTime != snapshot.currentTime { currentTime = snapshot.currentTime }
        if duration != snapshot.duration { duration = snapshot.duration }
        if artworkURL != snapshot.artworkURL { updateArtwork(snapshot.artworkURL) }
    }

    func reset() {
        update(PlaybackSnapshot(isPlaying: false, title: "", artist: "", album: "", artworkURL: nil,
                                videoId: nil, isLiked: false, currentTime: 0, duration: 0))
    }

    @discardableResult
    func copyCleanLinkToPasteboard() -> Bool {
        guard let url = cleanShareURL else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(url.absoluteString, forType: .string)
    }

    private func updateArtwork(_ url: URL?) {
        artworkURL = url
        artworkTask?.cancel()
        artworkTask = nil
        ambientColorRGB = nil
        guard let url else { return }
        artworkTask = Task { [weak self, artworkExtractor] in
            let rgb = await artworkExtractor.color(for: url)
            guard !Task.isCancelled, let self else { return }
            self.ambientColorRGB = rgb
        }
    }
}
