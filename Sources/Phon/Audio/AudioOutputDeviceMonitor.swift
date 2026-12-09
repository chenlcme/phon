import CoreAudio
import Foundation
import PhonCore
import Observation
import os

@MainActor @Observable
final class AudioOutputDeviceMonitor {
    private static let speakerSource: UInt32 = 0x6973706B // ispk
    private static let headphoneSource: UInt32 = 0x6864706E // hdpn
    private static let log = Logger(subsystem: AppIdentity.logSubsystem, category: "CoreAudio")

    private(set) var currentDevice: AudioOutputDevice?
    @ObservationIgnored var onOutputDeviceChanged: ((_ previous: AudioOutputDevice?, _ current: AudioOutputDevice) -> Void)?
    @ObservationIgnored private var defaultListener: PropertyListener?
    @ObservationIgnored private var deviceListeners: [PropertyListener] = []
    @ObservationIgnored private var monitoredDeviceID = kAudioObjectUnknown

    func start() {
        guard defaultListener == nil else { return }
        defaultListener = listen(on: AudioObjectID(kAudioObjectSystemObject),
                                 to: Self.address(kAudioHardwarePropertyDefaultOutputDevice))
        refresh()
    }

    func stop() {
        defaultListener = nil
        deviceListeners.removeAll()
        monitoredDeviceID = kAudioObjectUnknown
        currentDevice = nil
    }

    private func refresh() {
        guard let deviceID = Self.uint32Property(
            on: AudioObjectID(kAudioObjectSystemObject), address: Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        ), deviceID != kAudioObjectUnknown else { return }

        if monitoredDeviceID != deviceID {
            monitoredDeviceID = deviceID
            deviceListeners = [kAudioDevicePropertyDataSource, kAudioDevicePropertyJackIsConnected,
                               kAudioObjectPropertyName].compactMap { selector in
                let scope = selector == kAudioObjectPropertyName ? kAudioObjectPropertyScopeGlobal : kAudioDevicePropertyScopeOutput
                return listen(on: deviceID, to: Self.address(selector, scope: scope))
            }
        }

        guard let uid = Self.stringProperty(on: deviceID, selector: kAudioDevicePropertyDeviceUID),
              let name = Self.stringProperty(on: deviceID, selector: kAudioObjectPropertyName),
              let transport = Self.uint32Property(on: deviceID, address: Self.address(kAudioDevicePropertyTransportType))
        else { return }
        let source = Self.uint32Property(on: deviceID, address: Self.address(
            kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput
        ))
        let jackConnected = Self.uint32Property(on: deviceID, address: Self.address(
            kAudioDevicePropertyJackIsConnected, scope: kAudioDevicePropertyScopeOutput
        )) == 1

        // Some Macs keep one HAL UID and change the data source; others expose
        // a separate output named External Headphones even with built-in transport.
        let builtIn = transport == kAudioDeviceTransportTypeBuiltIn
        let nameDescribesHeadphones = name.localizedCaseInsensitiveContains("headphone")
        let isJack = builtIn && (source == Self.headphoneSource
            || (source != Self.speakerSource && (nameDescribesHeadphones || jackConnected)))
        let sharedJack = isJack && !nameDescribesHeadphones
        let next = AudioOutputDevice(uid: sharedJack ? uid + "#headphone-jack" : uid,
                                     name: sharedJack ? L10n.text(.wiredHeadphones) : name,
                                     isBuiltInSpeaker: builtIn && !isJack,
                                     isHeadphoneOrExternal: !builtIn || isJack)

        let previous = currentDevice
        guard previous != next else { return }
        currentDevice = next
        onOutputDeviceChanged?(previous, next)
    }

    private func listen(on object: AudioObjectID, to address: AudioObjectPropertyAddress) -> PropertyListener? {
        var address = address
        guard AudioObjectHasProperty(object, &address) else { return nil }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            // HAL delivers this listener on DispatchQueue.main.
            MainActor.assumeIsolated { self?.refresh() }
        }
        let status = AudioObjectAddPropertyListenerBlock(object, &address, .main, block)
        guard status == noErr else {
            Self.log.error("Cannot register audio device listener (\(status))")
            return nil
        }
        return PropertyListener(object: object, address: address, block: block)
    }

    private static func address(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func uint32Property(on object: AudioObjectID, address: AudioObjectPropertyAddress) -> UInt32? {
        var address = address
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func stringProperty(on object: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private final class PropertyListener {
        let object: AudioObjectID
        let address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock

        init(object: AudioObjectID, address: AudioObjectPropertyAddress, block: @escaping AudioObjectPropertyListenerBlock) {
            self.object = object
            self.address = address
            self.block = block
        }

        deinit {
            var address = address
            AudioObjectRemovePropertyListenerBlock(object, &address, .main, block)
        }
    }
}
