import CoreAudio
import Darwin
import Foundation
import PhonCore
import os

@available(macOS 14.2, *)
@MainActor
final class CoreAudioProcessTapEngine: AudioProcessingBackend {
    private static let log = Logger(subsystem: AppIdentity.logSubsystem, category: "ProcessTap")
    private weak var store: AudioEngineStore?
    private var config = AudioConfiguration()
    private var headphone: HeadphoneProfile?
    private var smartPreset: StylePresetID?
    private var needsAudioFallback = false
    private var layer1Revision: UInt64 = 0
    private var isPlaying = false
    private var telemetryEnabled = false
    private var trackChangePending = false
    private var permissionVerified = false
    private var status = AudioEngineStatus.idle
    private var stopped = false

    private var targets: [AudioObjectID]?
    private var output: OutputRoute?
    private var session: TapSession?
    private var analysis: ProcessTapAnalysis?
    private var watchTimer: DispatchSourceTimer?
    private var runningOutputSince: DispatchTime?
    private var probeDeadline: DispatchTime?
    private var pauseTask: Task<Void, Never>?
    private var wakeTask: Task<Void, Never>?
    private var systemListeners: [HALListener] = []
    private var outputListeners: [HALListener] = []
    private var watchedOutputID: AudioObjectID?

    init(store: AudioEngineStore) {
        self.store = store
        listenToHAL()
        readOutput()
    }

    func updateConfiguration(_ config: AudioConfiguration, headphone: HeadphoneProfile?,
                             smartPreset: StylePresetID?, needsAudioFallback: Bool) {
        guard !stopped else { return }
        let wasEnabled = self.config.masterEnabled
        if self.config.layer1Enabled != config.layer1Enabled
            || self.config.selectedHeadphoneID != config.selectedHeadphoneID || self.headphone != headphone {
            layer1Revision &+= 1
        }
        self.config = config
        self.headphone = headphone
        self.smartPreset = smartPreset
        self.needsAudioFallback = needsAudioFallback

        guard config.masterEnabled else {
            pauseTask?.cancel()
            pauseTask = nil
            stopSession()
            setStatus(.idle)
            return
        }
        configureAnalysis()
        if !wasEnabled { reconcile() }
    }

    func setPlaying(_ isPlaying: Bool) {
        guard !stopped, self.isPlaying != isPlaying else { return }
        self.isPlaying = isPlaying
        pauseTask?.cancel()
        pauseTask = nil
        runningOutputSince = nil
        configureAnalysis()
        if isPlaying {
            reconcile()
        } else {
            store?.resetNativeTelemetry()
            guard session != nil else {
                setStatus(.idle)
                return
            }
            pauseTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                guard let self, !self.isPlaying else { return }
                self.pauseTask = nil
                self.stopSession()
                self.setStatus(.idle)
            }
        }
    }

    func setTelemetryEnabled(_ enabled: Bool) {
        guard !stopped, telemetryEnabled != enabled else { return }
        telemetryEnabled = enabled
        configureAnalysis()
    }

    func notifyTrackChanged() {
        if let analysis {
            analysis.notifyTrackChanged()
        } else {
            trackChangePending = true
        }
    }

    func handleSystemWake() {
        guard !stopped else { return }
        wakeTask?.cancel()
        stopSession()
        setStatus(.idle)
        wakeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self else { return }
            self.wakeTask = nil
            self.readOutput()
            self.reconcile()
        }
    }

    func handleAppDidBecomeActive() {
        if status == .permissionRequired, config.masterEnabled, isPlaying { retry() }
    }

    func retry() {
        guard !stopped, status != .active else { return }
        stopSession()
        reconcile()
    }

    func shutdown() {
        guard !stopped else { return }
        stopped = true
        wakeTask?.cancel()
        wakeTask = nil
        pauseTask?.cancel()
        pauseTask = nil
        outputListeners.forEach { $0.remove() }
        systemListeners.forEach { $0.remove() }
        outputListeners.removeAll()
        systemListeners.removeAll()
        stopSession()
        setStatus(.idle)
    }

    private func listenToHAL() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        systemListeners = [
            HALListener(object: system, selector: kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
                self?.outputChanged()
            },
            HALListener(object: system, selector: kAudioHardwarePropertyProcessObjectList) { [weak self] in
                self?.processesChanged()
            }
        ]
    }

    private func processesChanged() {
        guard !stopped, config.masterEnabled else { return }
        let current = Self.ownedProcesses()
        guard current != targets else { return }
        targets = current
        stopSession()
        if isPlaying { reconcile() } else { setStatus(.idle) }
    }

    private func outputChanged() {
        guard !stopped else { return }
        let previous = output
        readOutput()
        guard output != previous else { return }
        stopSession()
        if isPlaying { reconcile() } else { setStatus(.idle) }
    }

    private func readOutput() {
        let id: AudioObjectID = HAL.value(AudioObjectID(kAudioObjectSystemObject),
                                          kAudioHardwarePropertyDefaultOutputDevice, initial: 0) ?? 0
        if id != watchedOutputID {
            outputListeners.forEach { $0.remove() }
            outputListeners.removeAll()
            watchedOutputID = id
            if id != kAudioObjectUnknown {
                outputListeners = [kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyDeviceIsAlive].map {
                    HALListener(object: id, selector: $0) { [weak self] in self?.outputChanged() }
                }
            }
        }
        output = OutputRoute(id)
    }

    private func reconcile() {
        guard !stopped, config.masterEnabled, isPlaying, wakeTask == nil, session == nil else { return }
        targets = Self.ownedProcesses()
        guard let targets else {
            setStatus(.unavailable)
            return
        }
        guard !targets.isEmpty else {
            setStatus(.probing)
            return
        }
        readOutput()
        setStatus(.probing)
        if permissionVerified {
            guard let output else {
                setStatus(.unavailable)
                return
            }
            launch(targets: targets, output: output)
        } else {
            launch(targets: targets, output: nil)
        }
    }

    private func launch(targets: [AudioObjectID], output: OutputRoute?) {
        let tap = TapSession(probe: output == nil)
        if tap.probe {
            Self.log.info("Starting process tap probe for targets \(String(describing: targets), privacy: .public)")
        }
        do {
            try tap.start(targets: targets, output: output, parameters: parameters)
            session = tap
            if let render = tap.render, let output {
                let sessionID = tap.id
                analysis = ProcessTapAnalysis(
                    render: render, sampleRate: tap.sampleRate,
                    publish: { [weak self] frame, revision in
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.session?.id == sessionID, self.telemetryEnabled, self.isPlaying,
                                  self.analysis?.configurationRevision == revision else { return }
                            self.store?.receiveTelemetry(frame)
                        }
                    },
                    onOneShotPreset: { [weak self] preset, revision in
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.session?.id == sessionID, self.isPlaying,
                                  self.analysis?.configurationRevision == revision else { return }
                            self.store?.lockAudioFallbackPreset(preset)
                        }
                    }
                )
                if trackChangePending {
                    analysis?.notifyTrackChanged()
                    trackChangePending = false
                }
                configureAnalysis()
                Self.log.info("Started active DSP for targets \(String(describing: targets), privacy: .public), output UID \(output.uid, privacy: .public), sample rate \(tap.sampleRate) Hz")
                setStatus(.active, sampleRate: tap.sampleRate)
            }
            startWatch()
        } catch {
            tap.close()
            let failure = error as? HALFailure
            Self.log.error("Could not start process tap: \(String(describing: error), privacy: .public)")
            if failure?.isPermissionError == true {
                permissionVerified = false
                Self.log.info("Process tap permission required after a HAL error")
                setStatus(.permissionRequired)
            } else {
                setStatus(.unavailable)
            }
        }
    }

    private var parameters: NativeDSPParameters {
        NativeDSPParameters(config: config, headphone: headphone, adaptiveBands: AudioConfiguration.flatBands,
                            extraStereoWidth: 0, loudnessGainDB: 0, layer1Revision: layer1Revision,
                            smartPreset: smartPreset)
    }

    private func configureAnalysis() {
        analysis?.configure(config: config, parameters: parameters, isPlaying: isPlaying,
                            telemetryEnabled: telemetryEnabled, needsAudioFallback: needsAudioFallback)
    }

    private func startWatch() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // Poll an RT-safe latch. The callback never has to schedule work or retain a closure.
        timer.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.pollSignal() } }
        watchTimer = timer
        timer.activate()
    }

    private func pollSignal() {
        guard let session, let hasSignal = session.signal.hasSignal else { return }
        if hasSignal {
            if session.probe {
                Self.log.info("Process tap probe verified live PCM")
                permissionVerified = true
                stopSession()
                if isPlaying { reconcile() } else { setStatus(.idle) }
            } else {
                stopWatch()
            }
            return
        }

        let now = DispatchTime.now()
        if let probeDeadline, now >= probeDeadline {
            stopSession()
            return
        }

        guard isPlaying, targets?.contains(where: Self.isRunningOutput) == true else {
            runningOutputSince = nil
            return
        }
        if runningOutputSince == nil { runningOutputSince = now }
        guard let since = runningOutputSince else { return }

        if session.probe, status == .probing, now >= since + .seconds(2) {
            probeDeadline = since + .seconds(15)
            Self.log.info("Process tap permission required after probe timeout")
            setStatus(.permissionRequired)
        } else if !session.probe, now >= since + .seconds(3) {
            stopSession()
            permissionVerified = false
            Self.log.info("Process tap permission required after active watchdog timeout")
            setStatus(.permissionRequired)
        }
    }

    private func stopWatch() {
        watchTimer?.cancel()
        watchTimer = nil
        runningOutputSince = nil
        probeDeadline = nil
    }

    private func stopSession() {
        stopWatch()
        analysis?.stop()
        analysis = nil
        session?.close()
        session = nil
    }

    private func setStatus(_ status: AudioEngineStatus, sampleRate: Double? = nil) {
        self.status = status
        store?.updateEngineStatus(status, sampleRate: sampleRate)
    }

    private static func isRunningOutput(_ id: AudioObjectID) -> Bool {
        HAL.value(id, kAudioProcessPropertyIsRunningOutput, initial: UInt32(0)) == 1
    }

    private typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t

    private static let responsiblePID: ResponsiblePID? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
                                "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsiblePID.self)
    }()

    private static func ownedProcesses() -> [AudioObjectID]? {
        let host = getpid()
        let objects = HAL.objectList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        return objects?.filter { id in
            guard let pid: pid_t = HAL.value(id, kAudioProcessPropertyPID, initial: 0), pid > 0, pid != host
            else { return false }
            if let responsiblePID { return responsiblePID(pid) == host }
            return isDescendant(pid, of: host)
        }.sorted()
    }

    private static func isDescendant(_ pid: pid_t, of host: pid_t) -> Bool {
        var current = pid
        for _ in 0..<8 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(current, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
            let parent = pid_t(info.pbi_ppid)
            if parent == host { return true }
            guard parent > 1, parent != current else { break }
            current = parent
        }
        return false
    }
}

@available(macOS 14.2, *)
private struct OutputRoute: Equatable {
    let id: AudioObjectID
    let uid: String
    let rate: Double

    init?(_ id: AudioObjectID) {
        guard id != kAudioObjectUnknown,
              HAL.value(id, kAudioDevicePropertyDeviceIsAlive, initial: UInt32(0)) == 1,
              let uid = HAL.deviceUID(id),
              let rate: Double = HAL.value(id, kAudioDevicePropertyNominalSampleRate, initial: 0),
              rate.isFinite, rate > 0,
              HAL.hasOutputChannels(id) else { return nil }
        self.id = id
        self.uid = uid
        self.rate = rate
    }
}

@available(macOS 14.2, *)
@MainActor
private final class TapSession {
    let id = UUID()
    let probe: Bool
    let signal = ProcessTapSignal()
    private(set) var render: RenderKernel?
    private(set) var sampleRate = 0.0
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var startAttempted = false

    init(probe: Bool) { self.probe = probe }

    func start(targets: [AudioObjectID], output: OutputRoute?, parameters: NativeDSPParameters) throws {
        let name = probe ? "\(AppIdentity.appName) Audio Probe" : "\(AppIdentity.appName) Audio Engine"
        let description = CATapDescription(stereoMixdownOfProcesses: targets)
        let uuid = UUID()
        description.name = name
        description.uuid = uuid
        description.isPrivate = true
        description.muteBehavior = probe ? .unmuted : .mutedWhenTapped
        try HALFailure.check(AudioHardwareCreateProcessTap(description, &tapID), "create process tap")

        var aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: "\(AppIdentity.bundleID).audio-engine.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: uuid.uuidString, kAudioSubTapDriftCompensationKey: true] as [String: Any]
            ]
        ]
        if let output {
            aggregate[kAudioAggregateDeviceMainSubDeviceKey] = output.uid
            aggregate[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: output.uid]]
        }
        try HALFailure.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &deviceID),
                             "create aggregate device")
        guard let tapFormat = HAL.value(tapID, kAudioTapPropertyFormat, initial: AudioStreamBasicDescription()),
              HAL.isNativeFloat32PCM(tapFormat) else {
            throw HALFailure(operation: "validate tap format", status: kAudioDeviceUnsupportedFormatError)
        }
        if let inputStreams = HAL.objectList(deviceID, kAudioDevicePropertyStreams,
                                             scope: kAudioDevicePropertyScopeInput),
           !inputStreams.isEmpty,
           !inputStreams.lazy.compactMap(HAL.virtualStreamFormat).contains(where: HAL.isNativeFloat32PCM) {
            throw HALFailure(operation: "validate aggregate input format", status: kAudioDeviceUnsupportedFormatError)
        }
        if !probe {
            guard let outputStreams = HAL.objectList(deviceID, kAudioDevicePropertyStreams,
                                                     scope: kAudioDevicePropertyScopeOutput),
                  let outputFormat = outputStreams.lazy.compactMap(HAL.virtualStreamFormat)
                      .first(where: { $0.mChannelsPerFrame > 0 }),
                  HAL.isNativeFloat32PCM(outputFormat),
                  let rate: Double = HAL.value(deviceID, kAudioDevicePropertyNominalSampleRate, initial: 0),
                  rate.isFinite, (1000...1_000_000).contains(rate) else {
                throw HALFailure(operation: "validate aggregate output format or sample rate",
                                 status: kAudioDeviceUnsupportedFormatError)
            }
            sampleRate = rate
            render = RenderKernel(sampleRate: rate, parameters: parameters, signal: signal)
        }
        let callback = probe ? ProcessTapSignal.ioProc : RenderKernel.ioProc
        try HALFailure.check(AudioDeviceCreateIOProcID(deviceID, callback, render?.context ?? signal.context, &ioProc),
                             "register IOProc")
        guard let ioProc else {
            throw HALFailure(operation: "register IOProc", status: kAudioHardwareUnspecifiedError)
        }
        startAttempted = true
        try HALFailure.check(AudioDeviceStart(deviceID, ioProc), "start IOProc")
    }

    func close() {
        var callbackRemoved = true
        if let ioProc {
            if startAttempted { HALFailure.logIfFailed(AudioDeviceStop(deviceID, ioProc), "stop IOProc") }
            callbackRemoved = HALFailure.logIfFailed(AudioDeviceDestroyIOProcID(deviceID, ioProc), "destroy IOProc")
            self.ioProc = nil
        }
        if deviceID != kAudioObjectUnknown {
            HALFailure.logIfFailed(AudioHardwareDestroyAggregateDevice(deviceID), "destroy aggregate")
            deviceID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            HALFailure.logIfFailed(AudioHardwareDestroyProcessTap(tapID), "destroy process tap")
            tapID = kAudioObjectUnknown
        }
        // A driver that rejects IOProc removal may still call the raw context.
        // Retain its storage until process exit in that exceptional case.
        if !callbackRemoved { _ = Unmanaged.passRetained(self) }
    }
}

@available(macOS 14.2, *)
@MainActor
private struct HALListener {
    private let object: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let block: AudioObjectPropertyListenerBlock
    private let installed: Bool

    init(object: AudioObjectID, selector: AudioObjectPropertySelector, action: @escaping @MainActor () -> Void) {
        self.object = object
        address = HAL.address(selector)
        block = { _, _ in MainActor.assumeIsolated { action() } }
        installed = HALFailure.logIfFailed(AudioObjectAddPropertyListenerBlock(object, &address, .main, block),
                                           "add HAL listener \(selector)")
    }

    func remove() {
        guard installed else { return }
        var address = address
        HALFailure.logIfFailed(AudioObjectRemovePropertyListenerBlock(object, &address, .main, block),
                               "remove HAL listener \(address.mSelector)")
    }
}

@available(macOS 14.2, *)
private enum HAL {
    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func value<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                         initial: T) -> T? {
        var address = address(selector)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return status == noErr && size == MemoryLayout<T>.size ? value : nil
    }

    static func objectList(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                           scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID]? {
        var address = address(selector, scope: scope)
        let stride = UInt32(MemoryLayout<AudioObjectID>.stride)
        // Process/stream lists can grow between the size and data queries.
        for _ in 0..<2 {
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr else { return nil }
            if size == 0 { return [] }
            guard size.isMultiple(of: stride) else { return nil }
            var ids = [AudioObjectID](repeating: 0, count: Int(size / stride))
            let status = ids.withUnsafeMutableBytes {
                AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0.baseAddress!)
            }
            if status == noErr { return Array(ids.prefix(Int(size / stride))) }
        }
        return nil
    }

    static func deviceUID(_ object: AudioObjectID) -> String? {
        var address = address(kAudioDevicePropertyDeviceUID)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: uid))
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }

    static func hasOutputChannels(_ object: AudioObjectID) -> Bool {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size else { return false }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size),
                                                       alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, buffer) == noErr else { return false }
        return UnsafeMutableAudioBufferListPointer(buffer.assumingMemoryBound(to: AudioBufferList.self))
            .contains { $0.mNumberChannels > 0 }
    }

    static func virtualStreamFormat(_ stream: AudioObjectID) -> AudioStreamBasicDescription? {
        value(stream, kAudioStreamPropertyVirtualFormat, initial: AudioStreamBasicDescription())
    }

    static func isNativeFloat32PCM(_ format: AudioStreamBasicDescription) -> Bool {
        let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let channelsPerBuffer = interleaved ? format.mChannelsPerFrame : 1
        return format.mFormatID == kAudioFormatLinearPCM && format.mFormatFlags & kAudioFormatFlagIsFloat != 0
            && format.mFormatFlags & kAudioFormatFlagIsBigEndian == kAudioFormatFlagsNativeEndian
            && format.mBitsPerChannel == 32 && format.mChannelsPerFrame > 0
            && UInt64(format.mBytesPerFrame) == 4 * UInt64(channelsPerBuffer)
    }
}

@available(macOS 14.2, *)
private struct HALFailure: Error {
    let operation: String
    let status: OSStatus

    var isPermissionError: Bool {
        status == kAudioDevicePermissionsError || status == -54 || status == 0x7065726D // 'perm'
    }

    static func check(_ status: OSStatus, _ operation: String) throws {
        if status != noErr { throw Self(operation: operation, status: status) }
    }

    @discardableResult
    static func logIfFailed(_ status: OSStatus, _ operation: String) -> Bool {
        if status == noErr { return true }
        Logger(subsystem: AppIdentity.logSubsystem, category: "ProcessTap")
            .error("\(operation, privacy: .public) failed (OSStatus \(status))")
        return false
    }
}
