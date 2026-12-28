import CoreAudio
import Foundation
import Observation

/// Output devices: what's connected, which one plays, and switching between them.
/// AirPods and other Bluetooth headphones show up here the moment they connect,
/// so this needs no Bluetooth permission.
@MainActor
@Observable
final class AudioDeviceService {
    enum Transport: Equatable {
        case builtIn, bluetooth, usb, airPlay, display, virtual, aggregate, other
    }

    struct Device: Identifiable, Equatable {
        let id: AudioObjectID
        let uid: String
        let name: String
        let transport: Transport

        /// SF Symbol for the device, guessed from its name and how it's connected.
        var symbol: String {
            let lower = name.lowercased()
            if lower.contains("airpods max") { return "airpodsmax" }
            if lower.contains("airpods pro") { return "airpodspro" }
            if lower.contains("airpods") { return "airpods.gen3" }
            if lower.contains("beats") { return "beats.headphones" }
            if lower.contains("homepod") { return "homepod.fill" }
            switch transport {
            case .builtIn: return "laptopcomputer"
            case .bluetooth: return lower.contains("speaker") ? "hifispeaker.fill" : "headphones"
            case .airPlay: return "airplay.audio"
            case .display: return "display"
            case .usb: return lower.contains("headset") || lower.contains("headphone") ? "headphones" : "hifispeaker.fill"
            case .virtual, .aggregate, .other: return "speaker.wave.2.fill"
            }
        }
    }

    enum Event {
        case connected(Device)
        case switched(to: Device)
    }

    private(set) var outputs: [Device] = []
    private(set) var defaultOutputID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    var defaultOutput: Device? { outputs.first { $0.id == defaultOutputID } }

    @ObservationIgnored var onEvent: ((Event) -> Void)?
    @ObservationIgnored private var started = false

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    func start() {
        guard !started else { return }
        started = true
        outputs = Self.outputDevices()
        defaultOutputID = Self.defaultOutput()

        // Block listeners run on the main queue. They are added once for the app's lifetime,
        // so there's no removal to get wrong.
        var devices = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(Self.system, &devices, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }
        var output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(Self.system, &output, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.defaultChanged() }
        }
    }

    func select(_ device: Device) {
        var id = device.id
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(Self.system, &address, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &id)
    }

    private func devicesChanged() {
        let previous = Set(outputs.map(\.uid))
        outputs = Self.outputDevices()
        for device in outputs where !previous.contains(device.uid) && device.transport != .virtual && device.transport != .aggregate {
            onEvent?(.connected(device))
        }
    }

    private func defaultChanged() {
        let id = Self.defaultOutput()
        guard id != defaultOutputID else { return }
        defaultOutputID = id
        if outputs.first(where: { $0.id == id }) == nil { outputs = Self.outputDevices() }
        if let device = defaultOutput { onEvent?(.switched(to: device)) }
    }

    // MARK: CoreAudio reads

    private static func outputDevices() -> [Device] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasOutputStreams(id), let name = string(id, kAudioObjectPropertyName),
                  let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            return Device(id: id, uid: uid, name: name, transport: transport(id))
        }
    }

    private static func defaultOutput() -> AudioObjectID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(system, &address, 0, nil, &size, &id)
        return id
    }

    private static func hasOutputStreams(_ id: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              let string = value?.takeRetainedValue() else { return nil }
        return string as String
    }

    private static func transport(_ id: AudioObjectID) -> Transport {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return .other }
        switch value {
        case kAudioDeviceTransportTypeBuiltIn: return .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return .bluetooth
        case kAudioDeviceTransportTypeUSB: return .usb
        case kAudioDeviceTransportTypeAirPlay: return .airPlay
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return .display
        case kAudioDeviceTransportTypeVirtual: return .virtual
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: return .aggregate
        default: return .other
        }
    }
}
