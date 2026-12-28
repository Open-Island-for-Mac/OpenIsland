import AudioToolbox
import CoreAudio
import Foundation

/// Reports output volume / mute changes on the default output device (no permission needed).
@MainActor
final class VolumeService {
    var onChange: ((Float, Bool) -> Void)?

    private var device = AudioObjectID(kAudioObjectUnknown)
    private var started = false
    private var last: (volume: Float, muted: Bool)?
    private var clientData: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    private static var defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    private static var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)

    private static var muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)

    func start() {
        guard !started else { return }
        started = true
        var address = Self.defaultDeviceAddress
        AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &address, volumeDeviceChanged, clientData)
        bindDefaultDevice()
    }

    fileprivate func bindDefaultDevice() {
        // Listeners are C functions plus this object as client data, so removal finds them again.
        if device != kAudioObjectUnknown {
            var volume = Self.volumeAddress
            var mute = Self.muteAddress
            AudioObjectRemovePropertyListener(device, &volume, volumeValueChanged, clientData)
            AudioObjectRemovePropertyListener(device, &mute, volumeValueChanged, clientData)
        }

        device = Self.defaultOutputDevice()
        guard device != kAudioObjectUnknown else { return }

        var volume = Self.volumeAddress
        var mute = Self.muteAddress
        if AudioObjectHasProperty(device, &volume) {
            AudioObjectAddPropertyListener(device, &volume, volumeValueChanged, clientData)
        }
        if AudioObjectHasProperty(device, &mute) {
            AudioObjectAddPropertyListener(device, &mute, volumeValueChanged, clientData)
        }
        last = read()   // a device switch shouldn't flash the HUD
    }

    /// Sets the output volume (0…1), as dragging the island's volume slider does. Raising it
    /// above zero unmutes, as the keyboard keys do.
    func setVolume(_ value: Float) {
        guard device != kAudioObjectUnknown else { return }
        var address = Self.volumeAddress
        guard AudioObjectHasProperty(device, &address) else { return }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return }
        var level = Float32(max(0, min(1, value)))
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &level)
        if level > 0 { setMuted(false) }
    }

    /// The output volume (0…1) and whether it is muted, as macOS has them now.
    var current: (volume: Float, muted: Bool)? { read() }

    /// False for outputs macOS can't change the volume of (most HDMI and DisplayPort screens).
    var canSetVolume: Bool {
        guard device != kAudioObjectUnknown else { return false }
        var address = Self.volumeAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    /// Mutes or unmutes, as the mute key does.
    func toggleMute() {
        guard device != kAudioObjectUnknown, let now = read() else { return }
        setMuted(!now.muted)
    }

    private func setMuted(_ muted: Bool) {
        var address = Self.muteAddress
        guard AudioObjectHasProperty(device, &address) else { return }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return }
        var value = UInt32(muted ? 1 : 0)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    fileprivate func valueChanged() {
        guard let current = read() else { return }
        if let last, abs(last.volume - current.volume) < 0.001, last.muted == current.muted { return }
        last = current
        onChange?(current.volume, current.muted)
    }

    private func read() -> (volume: Float, muted: Bool)? {
        var volumeAddress = Self.volumeAddress
        guard AudioObjectHasProperty(device, &volumeAddress) else { return nil }
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &volume) == noErr else { return nil }

        var muteAddress = Self.muteAddress
        var muted = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectHasProperty(device, &muteAddress) {
            _ = AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &size, &muted)
        }
        return (volume, muted != 0)
    }

    private static func defaultOutputDevice() -> AudioObjectID {
        var address = defaultDeviceAddress
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr ? device : AudioObjectID(kAudioObjectUnknown)
    }
}

// CoreAudio calls these on its own thread; hop to the main actor.
private func volumeDeviceChanged(_ object: AudioObjectID, _ count: UInt32,
                                 _ addresses: UnsafePointer<AudioObjectPropertyAddress>,
                                 _ clientData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let clientData else { return noErr }
    let service = Unmanaged<VolumeService>.fromOpaque(clientData).takeUnretainedValue()
    DispatchQueue.main.async { MainActor.assumeIsolated { service.bindDefaultDevice() } }
    return noErr
}

private func volumeValueChanged(_ object: AudioObjectID, _ count: UInt32,
                                _ addresses: UnsafePointer<AudioObjectPropertyAddress>,
                                _ clientData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let clientData else { return noErr }
    let service = Unmanaged<VolumeService>.fromOpaque(clientData).takeUnretainedValue()
    DispatchQueue.main.async { MainActor.assumeIsolated { service.valueChanged() } }
    return noErr
}
