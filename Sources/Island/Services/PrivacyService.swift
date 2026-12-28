import CoreAudio
import CoreMediaIO
import Foundation
import Observation
import os

/// Whether any app is using the camera or a microphone, like the iPhone's green and orange dots.
/// Reads "is running somewhere" device properties, which need no camera or microphone permission.
@MainActor
@Observable
final class PrivacyService {
    enum Kind { case camera, microphone }

    private(set) var cameraInUse = false
    private(set) var microphoneInUse = false
    @ObservationIgnored var onChange: ((Kind, Bool) -> Void)?

    @ObservationIgnored private var started = false
    @ObservationIgnored private var watchedCameras: Set<CMIOObjectID> = []
    @ObservationIgnored private var watchedMics: Set<AudioObjectID> = []
    @ObservationIgnored private var watchedProcesses: Set<AudioObjectID> = []
    @ObservationIgnored private var offCheck: DispatchWorkItem?
    private static let log = Logger(subsystem: "io.github.open-island-for-mac.openisland", category: "privacy")
    /// Apple's own listeners (Siri's "Hey Siri" detector, dictation) aren't someone using the mic.
    private static let ignoredInputBundles = ["com.apple.CoreSpeech", "com.apple.corespeechd", "com.apple.siri",
                                              "com.apple.assistantd", "com.apple.SpeechRecognitionCore", "com.apple.dictation",
                                              // Control Center's Now Playing service reports itself as recording all the time.
                                              "com.apple.MediaRemoteUIService"]

    func start() {
        guard !started else { return }
        started = true

        var cmioDevices = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                                    mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                                    mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &cmioDevices, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.watchCameras() }
        }
        var audioDevices = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                      mScope: kAudioObjectPropertyScopeGlobal,
                                                      mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &audioDevices, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.watchMicrophones() }
        }
        var processes = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                   mScope: kAudioObjectPropertyScopeGlobal,
                                                   mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &processes, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.watchMicrophones() }
        }
        watchCameras()
        watchMicrophones()
    }

    // MARK: Camera (CoreMediaIO)

    private func watchCameras() {
        for id in Self.cameraIDs() where !watchedCameras.contains(id) {
            watchedCameras.insert(id)
            var address = Self.cameraRunningAddress
            CMIOObjectAddPropertyListenerBlock(id, &address, .main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateCamera() }
            }
        }
        updateCamera()
    }

    private func updateCamera() {
        let running = Self.cameraIDs().contains { id in
            var address = Self.cameraRunningAddress
            var value: UInt32 = 0
            var used: UInt32 = 0
            return CMIOObjectGetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &value) == 0 && value != 0
        }
        guard running != cameraInUse else { return }
        cameraInUse = running
        onChange?(.camera, running)
    }

    private static var cameraRunningAddress: CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
    }

    private static func cameraIDs() -> [CMIOObjectID] {
        var address = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == 0, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &ids) == 0 else { return [] }
        return ids
    }

    // MARK: Microphone (CoreAudio)

    private func watchMicrophones() {
        for id in Self.inputDeviceIDs() where !watchedMics.contains(id) {
            watchedMics.insert(id)
            var address = Self.micRunningAddress
            AudioObjectAddPropertyListenerBlock(id, &address, .main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateMicrophone() }
            }
        }
        for id in Self.processIDs() where !watchedProcesses.contains(id) {
            watchedProcesses.insert(id)
            var address = Self.processInputAddress
            AudioObjectAddPropertyListenerBlock(id, &address, .main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateMicrophone() }
            }
        }
        updateMicrophone()
    }

    private func updateMicrophone() {
        // Both have to agree. Per app, because a device-wide check also fires for Open Island's own music
        // listener and for headsets whose input runs alongside their output; and the microphone itself
        // has to be running, because a system service can claim to be recording while it is not.
        let running = Self.someInputDeviceRuns() && Self.someAppUsesInput()
        if running {
            offCheck?.cancel()
            offCheck = nil
            setMicrophone(true)
        } else if microphoneInUse, offCheck == nil {
            // An app that restarts its stream would blink the dot; look again after a moment.
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.offCheck = nil
                    if !(Self.someInputDeviceRuns() && Self.someAppUsesInput()) { self.setMicrophone(false) }
                }
            }
            offCheck = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
        }
    }

    private func setMicrophone(_ running: Bool) {
        guard running != microphoneInUse else { return }
        microphoneInUse = running
        // `log show --last 10m --predicate 'subsystem == "io.github.open-island-for-mac.openisland" AND category == "privacy"'`
        Self.log.notice("microphone \(running ? "on" : "off", privacy: .public): \(Self.describeInputProcesses(), privacy: .public)")
        onChange?(.microphone, running)
    }

    /// Which apps have an input stream open, for the log when the dot changes.
    private static func describeInputProcesses() -> String {
        let list = processIDs().compactMap { id -> String? in
            var address = processInputAddress
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &running) == noErr, running != 0 else { return nil }
            var pidAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal,
                                                        mElement: kAudioObjectPropertyElementMain)
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            _ = AudioObjectGetPropertyData(id, &pidAddress, 0, nil, &pidSize, &pid)
            return "\(bundleID(of: id).isEmpty ? "(no bundle id)" : bundleID(of: id)) pid \(pid)"
        }
        return (list.isEmpty ? "no process has an input stream" : list.joined(separator: ", "))
            + "; input device running: \(someInputDeviceRuns())"
    }

    private static func bundleID(of id: AudioObjectID) -> String {
        var bundleAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                                       mScope: kAudioObjectPropertyScopeGlobal,
                                                       mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var valueSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        return AudioObjectGetPropertyData(id, &bundleAddress, 0, nil, &valueSize, &value) == noErr
            ? (value?.takeRetainedValue() as String?) ?? "" : ""
    }

    private static var micRunningAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static var processInputAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningInput,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func processIDs() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func someInputDeviceRuns() -> Bool {
        inputDeviceIDs().contains { id in
            var address = micRunningAddress
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &running) == noErr && running != 0
        }
    }

    private static func someAppUsesInput() -> Bool {
        let me = Bundle.main.bundleIdentifier ?? ""
        return processIDs().contains { id in
            var address = processInputAddress
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &running) == noErr, running != 0 else { return false }
            var bundleAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                                           mScope: kAudioObjectPropertyScopeGlobal,
                                                           mElement: kAudioObjectPropertyElementMain)
            var value: Unmanaged<CFString>?
            var valueSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let bundle = AudioObjectGetPropertyData(id, &bundleAddress, 0, nil, &valueSize, &value) == noErr
                ? (value?.takeRetainedValue() as String?) ?? "" : ""
            return bundle != me && !ignoredInputBundles.contains(where: bundle.hasPrefix)
        }
    }

    private static func inputDeviceIDs() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                     mScope: kAudioDevicePropertyScopeInput,
                                                     mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            return AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr && streamSize > 0
        }
    }
}

#if DEBUG
extension PrivacyService {
    func debugSet(camera: Bool, microphone: Bool) {
        cameraInUse = camera
        microphoneInUse = microphone
    }
}
#endif
