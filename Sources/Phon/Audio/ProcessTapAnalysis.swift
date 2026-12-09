import Dispatch
import PhonCore

@available(macOS 14.2, *)
final class ProcessTapAnalysis: @unchecked Sendable {
    private let queue = DispatchQueue(label: AppIdentity.queueLabel("audio-analysis"), qos: .userInteractive)
    private let render: RenderKernel
    private let sampleRate: Double
    private let publish: @Sendable (AudioTelemetry, UInt64) -> Void
    private let onOneShotPreset: @Sendable (StylePresetID, UInt64) -> Void
    // Everything below is confined to the serial analysis queue, except the
    // main-actor revision used to reject outdated UI deliveries.
    @MainActor private(set) var configurationRevision: UInt64 = 0
    private var analysisRevision: UInt64 = 0
    private let analyzer = AudioSpectralAnalyzer()
    private let dry = UnsafeMutableBufferPointer<Float>.allocate(capacity: AudioSpectralAnalyzer.fftSize)
    private let wet = UnsafeMutableBufferPointer<Float>.allocate(capacity: AudioSpectralAnalyzer.fftSize)
    private var timer: DispatchSourceTimer?
    private var interval = 0
    private var lastTick: DispatchTime?
    private var config = AudioConfiguration()
    private var parameters: NativeDSPParameters?
    private var wantsSpectrum = false
    private var needsAudioFallback = false
    private var fallbackElapsed = 0.0
    private var fallbackEmitted = false

    init(render: RenderKernel, sampleRate: Double,
         publish: @escaping @Sendable (AudioTelemetry, UInt64) -> Void,
         onOneShotPreset: @escaping @Sendable (StylePresetID, UInt64) -> Void) {
        self.render = render
        self.sampleRate = sampleRate
        self.publish = publish
        self.onOneShotPreset = onOneShotPreset
        dry.initialize(repeating: 0)
        wet.initialize(repeating: 0)
    }

    deinit {
        dry.deallocate()
        wet.deallocate()
    }

    @MainActor
    func configure(config: AudioConfiguration, parameters: NativeDSPParameters, isPlaying: Bool,
                   telemetryEnabled: Bool, needsAudioFallback: Bool) {
        configurationRevision &+= 1
        let revision = configurationRevision
        queue.sync {
            let startedFallback = needsAudioFallback && !self.needsAudioFallback
            analysisRevision = revision
            self.config = config
            self.parameters = parameters
            self.needsAudioFallback = needsAudioFallback
            if startedFallback || !needsAudioFallback {
                fallbackElapsed = 0
                fallbackEmitted = false
            }
            let effectsEnabled = config.masterEnabled && !config.bypassCompare
            wantsSpectrum = telemetryEnabled && isPlaying && effectsEnabled
            let needsAnalysis = isPlaying && effectsEnabled
                && (telemetryEnabled || needsAudioFallback || config.loudnessEnabled)
            let nextInterval = needsAnalysis ? (telemetryEnabled ? 50 : 100) : 0
            let output = analyzer.currentOutput(config: config, includeSpectrum: wantsSpectrum)
            render.publish(parameters.applying(output), meterEnabled: needsAnalysis)
            setTimerInterval(nextInterval)
        }
    }

    func notifyTrackChanged() {
        queue.async { [weak self] in
            self?.analyzer.notifyTrackChanged()
            self?.fallbackElapsed = 0
            self?.fallbackEmitted = false
        }
    }

    func stop() {
        queue.sync { setTimerInterval(0) }
    }

    private func setTimerInterval(_ milliseconds: Int) {
        guard milliseconds != interval else { return }
        interval = milliseconds
        if milliseconds == 0 {
            timer?.cancel()
            timer = nil
            lastTick = nil
            render.clearMeter()
            return
        }
        if timer == nil {
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.setEventHandler { [weak self] in self?.tick() }
            source.schedule(deadline: .now() + .milliseconds(milliseconds), repeating: .milliseconds(milliseconds),
                            leeway: .milliseconds(5))
            timer = source
            source.activate()
        } else {
            timer?.schedule(deadline: .now() + .milliseconds(milliseconds), repeating: .milliseconds(milliseconds),
                            leeway: .milliseconds(5))
        }
    }

    private func tick() {
        guard interval > 0, let parameters, let reduction = render.copyLatest(dry: dry, wet: wet) else { return }
        let now = DispatchTime.now()
        let dt = lastTick.map { Double(now.uptimeNanoseconds - $0.uptimeNanoseconds) / 1e9 }
            ?? Double(interval) / 1000
        lastTick = now
        let output = analyzer.analyze(drySamples: UnsafeBufferPointer(dry), wetSamples: UnsafeBufferPointer(wet),
                                      sampleRate: sampleRate, dt: dt, config: config,
                                      headroomClipped: reduction < -0.75, isPlaying: true,
                                      includeSpectrum: wantsSpectrum)
        render.publish(parameters.applying(output), meterEnabled: true)
        if wantsSpectrum { publish(output.telemetry, analysisRevision) }
        if needsAudioFallback, !fallbackEmitted {
            fallbackElapsed += min(0.2, max(0, dt))
            if fallbackElapsed >= 1.5 {
                fallbackEmitted = true
                onOneShotPreset(TrackGenreClassifier.preset(forAudioVibe: output.telemetry.vibeKey), analysisRevision)
            }
        }
    }
}
