import AppKit
import Synchronization

/// The key you hold to use the trackpad's edges.
enum EdgeKey: String, CaseIterable, Identifiable, Sendable {
    case fn, rightCommand, rightOption

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fn: "fn (🌐)"
        case .rightCommand: "Right ⌘ Command"
        case .rightOption: "Right ⌥ Option"
        }
    }

    /// The short name in sentences, such as "Hold fn".
    var shortName: String {
        switch self {
        case .fn: "fn"
        case .rightCommand: "right ⌘"
        case .rightOption: "right ⌥"
        }
    }

    /// Whether the key is down now.
    ///
    /// fn is read from the key itself (key code 63), not from the fn flag: macOS also sets that flag
    /// for the arrow keys and the top row, and it can stay set for seconds after, which turned the
    /// edges on while nobody was holding fn. The right-hand keys are told apart by the device bits
    /// macOS keeps in the flags' low byte (NX_DEVICERCMDKEYMASK and NX_DEVICERALTKEYMASK).
    func isHeld() -> Bool {
        switch self {
        case .fn:
            return CGEventSource.keyState(.hidSystemState, key: 63)
        case .rightCommand:
            let flags = CGEventSource.flagsState(.hidSystemState)
            return flags.contains(.maskCommand) && flags.rawValue & 0x10 != 0
        case .rightOption:
            let flags = CGEventSource.flagsState(.hidSystemState)
            return flags.contains(.maskAlternate) && flags.rawValue & 0x40 != 0
        }
    }
}

/// Reads the fingers on the trackpad through Apple's private MultitouchSupport framework, the way
/// BetterTouchTool and MiddleClick do. It needs no permission and changes nothing.
///
/// Frames arrive about a hundred times a second on the framework's own thread. Only the ones the
/// edge controls need (the key is held, or a gesture is under way) are handed on, so a normal
/// trackpad costs almost nothing.
final class MultitouchMonitor: Sendable {
    static let shared = MultitouchMonitor()

    struct Surface: Sendable, Equatable {
        let widthMM: Double
        let heightMM: Double
        let builtIn: Bool
    }

    typealias Handler = @Sendable (TouchFrame, Surface, UInt) -> Void

    private struct State: @unchecked Sendable {
        /// Holds the devices; they live as long as the list does.
        var list: CFArray?
        var devices: [UnsafeMutableRawPointer] = []
        var surfaces: [UInt: Surface] = [:]
        var key: EdgeKey = .fn
        var listening = false
        var handler: Handler?
        var lastFrameAt: Double = 0
    }

    private let state = Mutex(State())

    /// The trackpads in use, for Settings.
    var surfaces: [Surface] { state.withLock { Array($0.surfaces.values) } }

    func setKey(_ key: EdgeKey) { state.withLock { $0.key = key } }

    /// Keep passing frames on while a gesture is under way, whether or not the key is still held.
    func setListening(_ on: Bool) { state.withLock { $0.listening = on } }

    /// When the framework last sent a frame (system uptime). Read on its own thread, so a busy
    /// main thread doesn't make a live trackpad look stalled.
    var lastFrameAt: Double { state.withLock { $0.lastFrameAt } }

    /// Starts reading every trackpad. Returns how many were found.
    @discardableResult
    func start(handler: @escaping Handler) -> Int {
        stop()
        guard let api = MultitouchAPI.shared else { return 0 }
        guard let list = api.createList()?.takeRetainedValue() else { return 0 }
        var devices: [UnsafeMutableRawPointer] = []
        var surfaces: [UInt: Surface] = [:]
        for index in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            var width: Int32 = 0, height: Int32 = 0
            _ = api.dimensions(device, &width, &height)
            let surface = Surface(widthMM: Double(width) / 100, heightMM: Double(height) / 100, builtIn: api.isBuiltIn(device))
            // A Magic Mouse is a multitouch device too; only trackpads are wider than tall and this big.
            guard surface.builtIn || (surface.widthMM > surface.heightMM && surface.widthMM >= 90) else { continue }
            guard surface.widthMM > 0, surface.heightMM > 0 else { continue }
            devices.append(device)
            surfaces[UInt(bitPattern: device)] = surface
        }
        state.withLock {
            $0.list = list
            $0.devices = devices
            $0.surfaces = surfaces
            $0.handler = handler
        }
        for device in devices {
            api.register(device, multitouchFrame)
            _ = api.start(device, 0)
        }
        return devices.count
    }

    func stop() {
        let devices = state.withLock { state -> [UnsafeMutableRawPointer] in
            let devices = state.devices
            state.devices = []
            state.surfaces = [:]
            state.handler = nil
            state.listening = false
            return devices
        }
        if let api = MultitouchAPI.shared {
            for device in devices {
                api.unregister(device, multitouchFrame)
                _ = api.stop(device)
            }
        }
        state.withLock { $0.list = nil }
    }

    /// Called on the framework's thread for every frame.
    fileprivate func receive(device: UnsafeMutableRawPointer?, touches: UnsafeMutableRawPointer?, count: Int, time: Double) {
        guard let device else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let (key, listening, handler, surface) = state.withLock { state in
            state.lastFrameAt = now
            return (state.key, state.listening, state.handler, state.surfaces[UInt(bitPattern: device)])
        }
        guard let handler, let surface else { return }
        let held = key.isHeld()
        guard held || listening else { return }
        var points: [TouchPoint] = []
        if let touches, count > 0 {
            points.reserveCapacity(count)
            for index in 0..<count {
                let touch = touches.advanced(by: index * MultitouchAPI.touchStride)
                // 3 makes contact, 4 is touching; hovering, lifting and lingering fingers don't count.
                let phase = touch.load(fromByteOffset: MultitouchAPI.phaseOffset, as: Int32.self)
                guard phase == 3 || phase == 4 else { continue }
                let id = touch.load(fromByteOffset: MultitouchAPI.idOffset, as: Int32.self)
                let x = touch.load(fromByteOffset: MultitouchAPI.positionOffset, as: Float.self)
                let y = touch.load(fromByteOffset: MultitouchAPI.positionOffset + 4, as: Float.self)
                points.append(TouchPoint(id: id, x: Double(min(max(x, 0), 1)), y: Double(min(max(y, 0), 1))))
            }
        }
        handler(TouchFrame(time: time, touches: points, keyHeld: held), surface, UInt(bitPattern: device))
    }
}

/// The C callback can't capture anything, so it goes through the shared monitor.
private let multitouchFrame: MultitouchAPI.FrameCallback = { device, touches, count, time, _ in
    MultitouchMonitor.shared.receive(device: device, touches: touches, count: Int(count), time: time)
    return 0
}

/// The private framework's functions, looked up once.
private struct MultitouchAPI: @unchecked Sendable {
    typealias FrameCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    typealias IsBuiltIn = @convention(c) (UnsafeMutableRawPointer) -> Bool
    typealias Dimensions = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
    typealias Register = @convention(c) (UnsafeMutableRawPointer, FrameCallback) -> Void
    typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Int32

    /// Layout of one touch (MTTouch, 96 bytes): frame, timestamp, path index, phase, finger and hand,
    /// then the normalised position (0…1, y up).
    static let touchStride = 96
    static let idOffset = 16
    static let phaseOffset = 20
    static let positionOffset = 32

    let createList: CreateList
    let isBuiltIn: IsBuiltIn
    let dimensions: Dimensions
    let register: Register
    let unregister: Register
    let start: Start
    let stop: Stop

    static let shared: MultitouchAPI? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let createList = dlsym(handle, "MTDeviceCreateList"),
              let isBuiltIn = dlsym(handle, "MTDeviceIsBuiltIn"),
              let dimensions = dlsym(handle, "MTDeviceGetSensorSurfaceDimensions"),
              let register = dlsym(handle, "MTRegisterContactFrameCallback"),
              let unregister = dlsym(handle, "MTUnregisterContactFrameCallback"),
              let start = dlsym(handle, "MTDeviceStart"),
              let stop = dlsym(handle, "MTDeviceStop") else { return nil }
        return MultitouchAPI(createList: unsafeBitCast(createList, to: CreateList.self),
                             isBuiltIn: unsafeBitCast(isBuiltIn, to: IsBuiltIn.self),
                             dimensions: unsafeBitCast(dimensions, to: Dimensions.self),
                             register: unsafeBitCast(register, to: Register.self),
                             unregister: unsafeBitCast(unregister, to: Register.self),
                             start: unsafeBitCast(start, to: Start.self),
                             stop: unsafeBitCast(stop, to: Stop.self))
    }()
}
