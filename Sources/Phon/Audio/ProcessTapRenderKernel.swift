import CoreAudio
import PhonCore
import os

@available(macOS 14.2, *)
private struct RenderBufferList {
    let count: Int
    private let buffers: UnsafePointer<AudioBuffer>

    init(_ list: UnsafePointer<AudioBufferList>) {
        count = Int(list.pointee.mNumberBuffers)
        let offset = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers)!
        buffers = UnsafeRawPointer(list).advanced(by: offset).assumingMemoryBound(to: AudioBuffer.self)
    }

    subscript(_ index: Int) -> AudioBuffer { buffers[index] }
}

@available(macOS 14.2, *)
final class ProcessTapSignal {
    fileprivate let slot: UnsafeMutablePointer<Slot>

    fileprivate struct Slot {
        var lock = os_unfair_lock()
        var seen = false

        @discardableResult
        mutating func observe(_ buffers: RenderBufferList) -> Bool {
            guard os_unfair_lock_trylock(&lock) else { return false }
            defer { os_unfair_lock_unlock(&lock) }
            if !seen {
                scan: for bufferIndex in 0..<buffers.count {
                    let buffer = buffers[bufferIndex]
                    guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    for index in 0..<(Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride) {
                        let value = samples[index]
                        if value.isFinite && abs(value) > 1e-6 {
                            seen = true
                            break scan
                        }
                    }
                }
            }
            return seen
        }
    }

    init() {
        slot = .allocate(capacity: 1)
        slot.initialize(to: Slot())
    }

    deinit {
        slot.deinitialize(count: 1)
        slot.deallocate()
    }

    var context: UnsafeMutableRawPointer { UnsafeMutableRawPointer(slot) }

    var hasSignal: Bool? {
        guard os_unfair_lock_trylock(&slot.pointee.lock) else { return nil }
        defer { os_unfair_lock_unlock(&slot.pointee.lock) }
        return slot.pointee.seen
    }

    static let ioProc: AudioDeviceIOProc = { _, _, input, _, _, _, context in
        if let context {
            context.assumingMemoryBound(to: Slot.self).pointee.observe(RenderBufferList(input))
        }
        return noErr
    }
}

@available(macOS 14.2, *)
final class RenderKernel: @unchecked Sendable {
    // The HAL callback borrows raw storage, with no Swift object lifetime calls.
    // Only the IOProc mutates RenderState. Both mailboxes have separate storage.
    private let state: UnsafeMutablePointer<RenderState>
    private let parameters: UnsafeMutablePointer<ParameterSlot>
    private let meter: UnsafeMutablePointer<MeterSlot>
    private let dryRing: UnsafeMutablePointer<Float>
    private let wetRing: UnsafeMutablePointer<Float>
    private static let capacity = 4096

    init(sampleRate: Double, parameters initial: NativeDSPParameters, signal: ProcessTapSignal) {
        parameters = .allocate(capacity: 1)
        parameters.initialize(to: ParameterSlot(value: initial))
        dryRing = .allocate(capacity: Self.capacity)
        wetRing = .allocate(capacity: Self.capacity)
        dryRing.initialize(repeating: 0, count: Self.capacity)
        wetRing.initialize(repeating: 0, count: Self.capacity)
        meter = .allocate(capacity: 1)
        meter.initialize(to: MeterSlot(dry: dryRing, wet: wetRing))
        state = .allocate(capacity: 1)
        state.initialize(to: RenderState(dsp: NativeAudioDSP(sampleRate: sampleRate, parameters: initial),
                                         parameters: parameters, meter: meter, signal: signal.slot))
    }

    deinit {
        state.deinitialize(count: 1)
        state.deallocate()
        parameters.deinitialize(count: 1)
        parameters.deallocate()
        meter.deinitialize(count: 1)
        meter.deallocate()
        dryRing.deallocate()
        wetRing.deallocate()
    }

    var context: UnsafeMutableRawPointer { UnsafeMutableRawPointer(state) }

    func publish(_ snapshot: NativeDSPParameters, meterEnabled: Bool) {
        os_unfair_lock_lock(&parameters.pointee.lock)
        parameters.pointee.value = snapshot
        parameters.pointee.meterEnabled = meterEnabled
        parameters.pointee.pending = true
        os_unfair_lock_unlock(&parameters.pointee.lock)
    }

    /// Returns the peak reduction since the last complete read.
    func copyLatest(dry: UnsafeMutableBufferPointer<Float>, wet: UnsafeMutableBufferPointer<Float>) -> Double? {
        os_unfair_lock_lock(&meter.pointee.lock)
        defer { os_unfair_lock_unlock(&meter.pointee.lock) }
        let count = dry.count
        guard meter.pointee.count >= count else { return nil }
        let start = (meter.pointee.writeIndex - count) & (Self.capacity - 1)
        let first = min(count, Self.capacity - start)
        if let dryBase = dry.baseAddress, let wetBase = wet.baseAddress {
            dryBase.update(from: dryRing + start, count: first)
            wetBase.update(from: wetRing + start, count: first)
            (dryBase + first).update(from: dryRing, count: count - first)
            (wetBase + first).update(from: wetRing, count: count - first)
        }
        let minimum = meter.pointee.minReductionDB
        meter.pointee.minReductionDB = 0
        return minimum
    }

    func clearMeter() {
        os_unfair_lock_lock(&meter.pointee.lock)
        meter.pointee.count = 0
        meter.pointee.minReductionDB = 0
        os_unfair_lock_unlock(&meter.pointee.lock)
    }

    static let ioProc: AudioDeviceIOProc = { _, _, input, _, output, _, context in
        if let context {
            context.assumingMemoryBound(to: RenderState.self).pointee.render(input: input, output: output)
        }
        return noErr
    }

    private struct ParameterSlot {
        var lock = os_unfair_lock()
        var value: NativeDSPParameters
        var meterEnabled = false
        var pending = false
    }

    private struct MeterSlot {
        var lock = os_unfair_lock()
        let dry: UnsafeMutablePointer<Float>
        let wet: UnsafeMutablePointer<Float>
        var writeIndex = 0
        var count = 0
        var minReductionDB = 0.0
    }

    private struct RenderState {
        var dsp: NativeAudioDSP
        let parameters: UnsafeMutablePointer<ParameterSlot>
        let meter: UnsafeMutablePointer<MeterSlot>
        let signal: UnsafeMutablePointer<ProcessTapSignal.Slot>
        var meterEnabled = false
        var sawSignal = false

        mutating func render(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
            if os_unfair_lock_trylock(&parameters.pointee.lock) {
                if parameters.pointee.pending {
                    let next = parameters.pointee.value
                    meterEnabled = parameters.pointee.meterEnabled
                    parameters.pointee.pending = false
                    os_unfair_lock_unlock(&parameters.pointee.lock)
                    dsp.setParameters(next)
                } else {
                    os_unfair_lock_unlock(&parameters.pointee.lock)
                }
            }

            let outputs = RenderBufferList(UnsafePointer(output))
            for index in 0..<outputs.count {
                let buffer = outputs[index]
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }

            let inputs = RenderBufferList(input)
            if !sawSignal { sawSignal = signal.pointee.observe(inputs) }

            let source = StereoBuffer(inputs)
            let destination = StereoBuffer(outputs)
            let count = min(source.frames, destination.frames)
            guard count > 0, let inL = source.left, let outL = destination.left else { return }
            let inR = source.right ?? inL
            let rightStride = source.right == nil ? source.leftStride : source.rightStride
            let writeMeter = meterEnabled && os_unfair_lock_trylock(&meter.pointee.lock)
            var writeIndex = writeMeter ? meter.pointee.writeIndex : 0
            for frame in 0..<count {
                let l = inL[frame * source.leftStride]
                let r = inR[frame * rightStride]
                let (left, right) = dsp.processFrame(left: Double(l), right: Double(r))
                let mono = Float(0.5 * left + 0.5 * right)
                if let outR = destination.right {
                    outL[frame * destination.leftStride] = Float(left)
                    outR[frame * destination.rightStride] = Float(right)
                } else {
                    outL[frame * destination.leftStride] = mono
                }

                if writeMeter {
                    let dryL = l.isFinite ? l : 0
                    let dryR = r.isFinite ? r : 0
                    meter.pointee.dry[writeIndex] = 0.5 * dryL + 0.5 * dryR
                    meter.pointee.wet[writeIndex] = mono
                    writeIndex = (writeIndex + 1) & (RenderKernel.capacity - 1)
                }
            }
            if writeMeter {
                meter.pointee.writeIndex = writeIndex
                meter.pointee.count = min(RenderKernel.capacity, meter.pointee.count + count)
                meter.pointee.minReductionDB = min(meter.pointee.minReductionDB, dsp.takeMinGainReductionDB())
                os_unfair_lock_unlock(&meter.pointee.lock)
            } else if !meterEnabled {
                dsp.takeMinGainReductionDB()
            }
        }
    }

    private struct StereoBuffer {
        var left: UnsafeMutablePointer<Float>?
        var right: UnsafeMutablePointer<Float>?
        var leftStride = 0
        var rightStride = 0
        var frames = 0

        init(_ buffers: RenderBufferList) {
            for index in 0..<buffers.count {
                let buffer = buffers[index]
                let channels = Int(buffer.mNumberChannels)
                guard channels > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let count = Int(buffer.mDataByteSize) / (channels * MemoryLayout<Float>.stride)
                guard count > 0 else { continue }
                if left == nil {
                    left = data
                    leftStride = channels
                    frames = count
                    if channels >= 2 {
                        right = data + 1
                        rightStride = channels
                        break
                    }
                } else {
                    right = data
                    rightStride = channels
                    frames = min(frames, count)
                    break
                }
            }
        }
    }
}
