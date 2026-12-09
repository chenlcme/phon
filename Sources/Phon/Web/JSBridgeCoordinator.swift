import Foundation
import PhonCore
import WebKit

enum PlaylistBridgeError: Error {
    case unavailable
    case timedOut
    case rejected(String)
    case invalidResponse
}

@MainActor
final class JSBridgeCoordinator: NSObject, WKScriptMessageHandler {
    static let messageName = "ytmBridge"

    weak var webView: WKWebView?
    var onTrackEnded: ((String) -> Void)?
    private let playback: PlaybackStateStore
    private let sleepTimer: SleepTimerController
    private let audio: AudioEngineStore
    let usesNativeAudioEngine: Bool
    private var keepAliveEnabled: Bool
    private var telemetryEnabled = false
    private var playlistRequests: [String: PendingPlaylistRequest] = [:]

    init(playback: PlaybackStateStore, sleepTimer: SleepTimerController, audio: AudioEngineStore,
         keepAliveEnabled: Bool, usesNativeAudioEngine: Bool) {
        self.playback = playback
        self.sleepTimer = sleepTimer
        self.audio = audio
        self.keepAliveEnabled = keepAliveEnabled
        self.usesNativeAudioEngine = usesNativeAudioEngine
        super.init()

        sleepTimer.onStartFadeOut = { [weak self] seconds in
            self?.sendSleepFade(action: "fadeOut", durationSec: seconds)
        }
        sleepTimer.onTimerExpired = { [weak self] in self?.sendSleepFade(action: "expire", durationSec: 0) }
        sleepTimer.onResetFade = { [weak self] in
            self?.sendSleepFade(action: "reset", durationSec: 0)
        }
    }

    func install(in controller: WKUserContentController, mediaSessionSource: String,
                 playbackPrebufferSource: String, bridgeSource: String,
                 audioEngineSource: String, playlistAPISource: String) {
        controller.add(WeakScriptMessageHandler(delegate: self), name: Self.messageName)
        controller.addUserScript(WKUserScript(source: mediaSessionSource,
                                              injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: playbackPrebufferSource,
                                              injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let settings = "window.__ytmNative.dispatch('setKeepAlive', {enabled: \(keepAliveEnabled)});"
        controller.addUserScript(WKUserScript(source: bridgeSource + "\nif (window.__ytmNative) { \(settings) }",
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let nativeSettings = usesNativeAudioEngine
            ? "\nwindow.__ytmNative?.dispatch('setNativeEngine', {enabled: true});" : ""
        controller.addUserScript(WKUserScript(source: audioEngineSource + nativeSettings,
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: playlistAPISource,
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        guard message.name == Self.messageName,
              message.webView === webView, message.frameInfo.isMainFrame,
              origin.protocol == "https", origin.host == NavigationPolicy.musicHost,
              let envelope = message.body as? [String: Any],
              let type = envelope["type"] as? String,
              let payload = envelope["payload"] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: payload)
        else { return }

        let decoder = JSONDecoder()
        switch type {
        case "playbackState":
            guard let snapshot = try? decoder.decode(PlaybackSnapshot.self, from: data) else { return }
            let previousVideoId = playback.videoId
            playback.update(snapshot)
            if playback.videoId != previousVideoId {
                audio.trackDidChange()
                if let videoId = playback.videoId { sleepTimer.trackDidChange(to: videoId) }
            }
            audio.updateTrackMetadata(videoId: playback.videoId, title: playback.title,
                                      artist: playback.artist, album: playback.album)
        case "audioReady":
            guard !usesNativeAudioEngine, let ready = try? decoder.decode(AudioReady.self, from: data) else { return }
            audio.audioReady(attached: ready.attached, sampleRate: ready.sampleRate)
        case "audioTelemetry":
            guard !usesNativeAudioEngine, telemetryEnabled, audio.effectsEnabled,
                  let frame = try? decoder.decode(AudioTelemetry.self, from: data) else { return }
            audio.receiveTelemetry(frame)
        case "playlistResponse":
            guard let response = try? decoder.decode(PlaylistResponse.self, from: data) else { return }
            if response.ok, let value = response.data {
                finishPlaylistRequest(response.requestId, with: .success(value))
            } else {
                let error = response.error.map(PlaylistBridgeError.rejected) ?? .invalidResponse
                finishPlaylistRequest(response.requestId, with: .failure(error))
            }
        case "trackEnded":
            guard let ended = try? decoder.decode(TrackEndedPayload.self, from: data),
                  !ended.videoId.isEmpty else { return }
            onTrackEnded?(ended.videoId)
        default:
            break
        }
    }

    func applyAudioConfig(_ config: AudioConfiguration, headphone: HeadphoneProfile?, smartPreset: StylePresetID? = nil) {
        guard !usesNativeAudioEngine else { return }
        let mode: String
        let bands: [Double]
        var stereoWidth = config.stereoWidth
        switch config.layer2Mode {
        case .smart:
            let active = smartPreset ?? .flat
            mode = "preset"
            bands = active.preset.gains
            stereoWidth = min(AudioConfiguration.widthRange.upperBound,
                              max(AudioConfiguration.widthRange.lowerBound,
                                  config.stereoWidth + (active.preset.stereoWidth - 1.0)))
        case .preset(let id):
            mode = "preset"
            bands = id.preset.gains
        case .custom:
            mode = "custom"
            bands = config.customBands
        }
        let payload = AudioConfigPayload(
            masterEnabled: config.masterEnabled, bypassCompare: config.bypassCompare, headphone: headphone,
            mode: mode, bands: bands, intensity: config.smartIntensity.scaleFactor, stereoWidth: stereoWidth,
            loudnessEnabled: config.loudnessEnabled, microFadeEnabled: config.microFadeEnabled
        )
        guard let data = try? JSONEncoder().encode(payload),
              let dictionary = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        dispatch("applyAudioConfig", payload: dictionary)
    }

    func setTelemetryEnabled(_ enabled: Bool) {
        guard !usesNativeAudioEngine else { return }
        telemetryEnabled = enabled
        dispatch("setTelemetryEnabled", payload: ["enabled": enabled])
    }

    func resumeAudio() {
        if !usesNativeAudioEngine { dispatch("resumeAudio", payload: [:]) }
    }

    func resetPageAudio() { audio.resetPageState() }

    func invalidatePlaylistRequests() {
        for id in Array(playlistRequests.keys) {
            finishPlaylistRequest(id, with: .failure(PlaylistBridgeError.unavailable))
        }
    }

    func playlistRequest<T: Decodable>(_ op: PlaylistOperation, params: [String: JSONValue] = [:],
                                      as type: T.Type) async throws -> T {
        guard let webView, webView.url?.scheme == "https", webView.url?.host == NavigationPolicy.musicHost,
              let data = try? JSONEncoder().encode(params),
              let arguments = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PlaylistBridgeError.unavailable
        }
        let id = UUID().uuidString
        let value: JSONValue = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(throwing: CancellationError()) }
                let timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                    self?.finishPlaylistRequest(id, with: .failure(PlaylistBridgeError.timedOut))
                }
                playlistRequests[id] = PendingPlaylistRequest(continuation: continuation, timeout: timeout)
                webView.callAsyncJavaScript("""
                    if (location.origin !== 'https://music.youtube.com' || !window.__ytmNative?.playlist) return false;
                    window.__ytmNative.dispatch('playlistRequest', payload);
                    return true;
                    """, arguments: ["payload": ["requestId": id, "op": op.rawValue, "params": arguments]],
                    in: nil, in: .page) { [weak self] result in
                        guard case .success(let accepted) = result, accepted as? Bool == true else {
                            self?.finishPlaylistRequest(id, with: .failure(PlaylistBridgeError.unavailable))
                            return
                        }
                    }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finishPlaylistRequest(id, with: .failure(CancellationError()))
            }
        }
        do { return try JSONDecoder().decode(type, from: JSONEncoder().encode(value)) }
        catch { throw PlaylistBridgeError.invalidResponse }
    }

    private func finishPlaylistRequest(_ id: String, with result: Result<JSONValue, any Error>) {
        guard let request = playlistRequests.removeValue(forKey: id) else { return }
        request.timeout.cancel()
        request.continuation.resume(with: result)
    }

    func sendCommand(_ action: String) {
        dispatch("command", payload: ["action": action])
    }

    func setKeepAlive(enabled: Bool) {
        keepAliveEnabled = enabled
        dispatch("setKeepAlive", payload: ["enabled": enabled])
    }

    func sendSleepFade(action: String, durationSec: Double) {
        dispatch("sleepFade", payload: ["action": action, "durationSec": durationSec])
    }

    func syncPageSettings() {
        setKeepAlive(enabled: keepAliveEnabled)
        if usesNativeAudioEngine {
            dispatch("setNativeEngine", payload: ["enabled": true])
        } else {
            audio.applyConfiguration()
            setTelemetryEnabled(telemetryEnabled)
        }
        if sleepTimer.isFadingOut, let remaining = sleepTimer.remainingSeconds {
            sendSleepFade(action: "fadeOut", durationSec: Double(remaining))
        }
    }

    private func dispatch(_ type: String, payload: [String: Any]) {
        guard let webView, let url = webView.url, url.scheme == "https",
              url.host == NavigationPolicy.musicHost else { return }
        webView.callAsyncJavaScript(
            "window.__ytmNative?.dispatch(type, payload);",
            arguments: ["type": type, "payload": payload], in: nil, in: .page,
            completionHandler: nil
        )
    }

    private struct AudioReady: Decodable {
        let attached: Bool
        let sampleRate: Double
    }

    private struct TrackEndedPayload: Decodable {
        let videoId: String
    }

    enum PlaylistOperation: String {
        case listPlaylists, getTracks, searchTrack, playTrack, addTrack, createPlaylist, applyMutations
    }

    private struct PlaylistResponse: Decodable {
        let requestId: String
        let ok: Bool
        let data: JSONValue?
        let error: String?
    }

    private struct PendingPlaylistRequest {
        let continuation: CheckedContinuation<JSONValue, any Error>
        let timeout: Task<Void, Never>
    }

    private struct AudioConfigPayload: Encodable {
        let masterEnabled: Bool
        let bypassCompare: Bool
        let headphone: HeadphoneProfile?
        let mode: String
        let bands: [Double]
        let intensity: Double
        let stereoWidth: Double
        let loudnessEnabled: Bool
        let microFadeEnabled: Bool
    }
}

@MainActor
final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: (any WKScriptMessageHandler)?

    init(delegate: any WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
