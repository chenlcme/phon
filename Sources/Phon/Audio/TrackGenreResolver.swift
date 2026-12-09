import Foundation
import PhonCore
import os

@MainActor
final class TrackGenreResolver {
    nonisolated private static let log = Logger(subsystem: AppIdentity.logSubsystem, category: "GenreResolver")
    private static let maxCacheEntries = 2000
    private static let cacheFileName = "\(AppIdentity.appSupportDirectoryName)/track_genres_cache.json"

    private let proxySettings: ProxySettingsStore
    private let cacheURL: URL?
    private var cache: [String: CachedEntry] = [:]
    private var missedKeys: Set<String> = []
    private var activeTrackID: String?
    private var lockedTrackID: String?
    private var activeTask: Task<Void, Never>?

    private struct CachedEntry: Codable, Sendable {
        let match: TrackGenreMatch
        let updatedAt: TimeInterval
    }

    init(proxySettings: ProxySettingsStore, cacheURL: URL? = nil) {
        self.proxySettings = proxySettings
        if let cacheURL {
            self.cacheURL = cacheURL
        } else {
            self.cacheURL = try? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
            ).appendingPathComponent(Self.cacheFileName)
        }
        loadCache()
    }

    func resolve(videoId: String?, title: String, artist: String, album: String,
                 onState: @escaping @MainActor (_ match: TrackGenreMatch?, _ resolving: Bool) -> Void) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            cancel()
            activeTrackID = nil
            lockedTrackID = nil
            onState(nil, false)
            return
        }

        let primaryKey = TrackGenreClassifier.cacheKey(videoId: videoId, title: trimmedTitle, artist: trimmedArtist)
        let metadataKey = TrackGenreClassifier.cacheKey(videoId: nil, title: trimmedTitle, artist: trimmedArtist)
        let trackID = primaryKey ?? metadataKey ?? trimmedTitle

        // Once a track has locked its single preset, never re-query or switch mid-song.
        if trackID == lockedTrackID { return }
        if trackID == activeTrackID, activeTask != nil { return }

        activeTrackID = trackID
        lockedTrackID = nil
        activeTask?.cancel()
        activeTask = nil

        // 1. High-confidence recording-format override (Live / Acoustic) locks immediately.
        if let immediate = TrackGenreClassifier.immediateOverrideMatch(title: trimmedTitle, album: album) {
            lockedTrackID = trackID
            onState(immediate, false)
            return
        }

        // 2. Persistent cache hit locks immediately (re-applying current genre->preset mapping).
        if let cached = cachedMatch(primaryKey: primaryKey, metadataKey: metadataKey,
                                    title: trimmedTitle, album: album) {
            lockedTrackID = trackID
            onState(cached, false)
            return
        }

        // 3. Previously missed in this session: use metadata keyword fallback or one-shot audio fallback.
        if let key = primaryKey ?? metadataKey, missedKeys.contains(key) {
            let fallback = TrackGenreClassifier.metadataFallbackMatch(title: trimmedTitle, artist: trimmedArtist, album: album)
            if fallback != nil { lockedTrackID = trackID }
            onState(fallback, false)
            return
        }

        onState(nil, true)

        let sessionConfig = (try? proxySettings.urlSessionConfiguration(reuseAppProxy: true)) ?? .ephemeral
        sessionConfig.timeoutIntervalForRequest = 4.5
        sessionConfig.timeoutIntervalForResource = 6.0

        activeTask = Task { [weak self] in
            // Short debounce lets DOM title/artist metadata settle right after a track transition.
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            guard !Task.isCancelled else { return }

            let match = await Self.fetchFromITunes(
                title: trimmedTitle, artist: trimmedArtist, album: album, configuration: sessionConfig
            )
            guard !Task.isCancelled, let self, self.activeTrackID == trackID else { return }
            self.activeTask = nil

            if let match {
                self.lockedTrackID = trackID
                self.storeCache(match, primaryKey: primaryKey, metadataKey: metadataKey)
                Self.log.info("Locked genre '\(match.genre, privacy: .public)' -> preset \(match.preset.rawValue, privacy: .public)")
                onState(match, false)
            } else {
                if let key = primaryKey ?? metadataKey { self.missedKeys.insert(key) }
                let fallback = TrackGenreClassifier.metadataFallbackMatch(
                    title: trimmedTitle, artist: trimmedArtist, album: album
                )
                if let fallback {
                    self.lockedTrackID = trackID
                    Self.log.info("Locked metadata fallback '\(fallback.genre, privacy: .public)' -> preset \(fallback.preset.rawValue, privacy: .public)")
                }
                onState(fallback, false)
            }
        }
    }

    func markLockedForCurrentTrack() {
        lockedTrackID = activeTrackID
    }

    func resetTrackState() {
        cancel()
        activeTrackID = nil
        lockedTrackID = nil
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
    }

    private func cachedMatch(primaryKey: String?, metadataKey: String?, title: String, album: String) -> TrackGenreMatch? {
        let stored = primaryKey.flatMap { cache[$0]?.match } ?? metadataKey.flatMap { cache[$0]?.match }
        guard let stored else { return nil }
        guard stored.source == .itunes, !stored.genre.isEmpty else { return stored }
        let mapped = TrackGenreClassifier.mapGenreToPreset(stored.genre, title: title, album: album)
        return TrackGenreMatch(genre: stored.genre, preset: mapped, source: .itunes)
    }

    private func storeCache(_ match: TrackGenreMatch, primaryKey: String?, metadataKey: String?) {
        let now = Date().timeIntervalSince1970
        let entry = CachedEntry(match: match, updatedAt: now)
        if let primaryKey { cache[primaryKey] = entry }
        if let metadataKey { cache[metadataKey] = entry }

        if cache.count > Self.maxCacheEntries {
            let overflow = cache.count - Self.maxCacheEntries
            let oldest = cache.sorted { $0.value.updatedAt < $1.value.updatedAt }.prefix(overflow).map(\.key)
            for key in oldest { cache.removeValue(forKey: key) }
        }
        saveCache()
    }

    private func loadCache() {
        guard let cacheURL, FileManager.default.fileExists(atPath: cacheURL.path) else { return }
        do {
            let data = try Data(contentsOf: cacheURL)
            cache = try JSONDecoder().decode([String: CachedEntry].self, from: data)
        } catch {
            Self.log.error("Cannot read track genre cache: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func saveCache() {
        guard let cacheURL else { return }
        let snapshot = cache
        Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: cacheURL, options: .atomic)
            } catch {
                Self.log.error("Cannot save track genre cache: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private nonisolated static func fetchFromITunes(
        title: String, artist: String, album: String, configuration: URLSessionConfiguration
    ) async -> TrackGenreMatch? {
        let term = TrackGenreClassifier.searchTerm(title: title, artist: artist)
        guard !term.isEmpty else { return nil }

        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let stores: [String?] = TrackGenreClassifier.containsCJK(term) ? [nil, "CN"] : [nil]
        for country in stores {
            guard !Task.isCancelled else { return nil }
            if let match = await queryITunes(
                term: term, country: country, title: title, artist: artist, album: album, session: session
            ) {
                return match
            }
        }
        return nil
    }

    private nonisolated static func queryITunes(
        term: String, country: String?, title: String, artist: String, album: String, session: URLSession
    ) async -> TrackGenreMatch? {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        var items = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "6")
        ]
        if let country { items.append(URLQueryItem(name: "country", value: country)) }
        components?.queryItems = items
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 4.5)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
            return TrackGenreClassifier.bestMatch(from: decoded.results, title: title, artist: artist, album: album)
        } catch {
            return nil
        }
    }
}
