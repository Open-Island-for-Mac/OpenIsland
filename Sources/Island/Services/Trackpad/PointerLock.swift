import AppKit
import ApplicationServices
import Synchronization

/// Keeps the pointer still, and swallows the trackpad's clicks, while a finger is using an edge.
///
/// With Accessibility allowed, an event tap at the head of the HID stream drops pointer movement,
/// clicks and scrolling while a gesture lasts, and clicks for a moment after (tap-to-click sends its
/// click as the finger lifts). The tap exists only then: it is made as a gesture starts and taken
/// down half a second after it ends. So nothing sits in the pointer's way the rest of the time, and
/// taking Accessibility away can't catch a tap in place. It runs on its own thread, so a busy
/// island never slows the pointer down.
///
/// Without Accessibility, and until the tap is ready, the pointer is detached from the trackpad
/// instead (`CGAssociateMouseAndMouseCursorPosition`); taps still click then.
///
/// Every hold lasts a fraction of a second unless renewed, and expiry is checked off the main
/// thread, so neither a stalled trackpad nor a busy island can leave the pointer stuck.
@MainActor
final class PointerLock {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows macOS's own prompt, which leads to Privacy & Security › Accessibility.
    static func askForTrust() {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 won't read from a global var.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    private var trustCheckedAt: Double = -10
    private var trustedCache = false

    /// Holds the pointer for `seconds` from now. Called on every trackpad frame of a gesture, so it
    /// does as little as it can.
    func engage(for seconds: Double = 0.4) {
        let now = ProcessInfo.processInfo.systemUptime
        PointerTap.shared.engage(until: now + seconds, useTap: trusted(at: now))
    }

    /// Lets the pointer go, but keeps dropping clicks for `tail` seconds: tap-to-click sends its click
    /// as the finger lifts.
    func release(after tail: Double = 0.3) {
        PointerTap.shared.release(clicksFor: tail)
    }

    /// Lets go at once and takes the tap down, for quitting or turning the feature off.
    func releaseNow() {
        PointerTap.shared.releaseNow()
    }

    /// Asking macOS is an IPC call; once a second is plenty.
    private func trusted(at now: Double) -> Bool {
        if now - trustCheckedAt > 1 {
            trustCheckedAt = now
            trustedCache = Self.isTrusted
        }
        return trustedCache
    }
}

/// The event tap, its thread and the watch that ends every hold. State is shared behind a lock.
final class PointerTap: Sendable {
    static let shared = PointerTap()

    private struct State: @unchecked Sendable {
        /// Movement, clicks and scrolling are dropped until this time.
        var holdUntil: Double = 0
        /// Clicks alone are dropped until this time: the tail after a lift.
        var clicksUntil: Double = 0
        /// Buttons whose press was dropped, and when, so their release is dropped too (and no other is).
        var droppedButtons: [Int64: Double] = [:]
        var tap: CFMachPort?
        var runLoop: CFRunLoop?
        var installing = false
        /// Bumped whenever the tap is taken down, so a thread still making one throws it away.
        var generation = 0
        var failedAt: Double = -100
        /// The pointer is detached from the trackpad (the fallback without a tap).
        var detached = false
        var watching = false
    }

    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "Open Island pointer watch", qos: .userInteractive)

    /// After a gesture the tap stays this long, in case another follows straight away.
    private static let linger = 0.5
    /// A failed tap (Accessibility taken away, say) isn't tried again for this long.
    private static let retryAfter = 5.0

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    var isInstalled: Bool { state.withLock { $0.tap != nil } }

    func engage(until time: Double, useTap: Bool) {
        let now = Self.now
        let install = state.withLock { state -> Int? in
            state.holdUntil = max(state.holdUntil, time)
            state.clicksUntil = max(state.clicksUntil, time)
            // Until there's a tap, detach the pointer instead.
            if state.tap == nil, !state.detached {
                CGAssociateMouseAndMouseCursorPosition(0)
                state.detached = true
            }
            guard useTap, state.tap == nil, !state.installing, now - state.failedAt > Self.retryAfter else { return nil }
            state.installing = true
            return state.generation
        }
        if let install { startTap(generation: install) }
        watch()
    }

    func release(clicksFor tail: Double) {
        let now = Self.now
        state.withLock { state in
            state.holdUntil = 0
            state.clicksUntil = now + tail
            Self.reattach(&state)
        }
        watch()
    }

    func releaseNow() {
        let old = state.withLock { state -> (CFMachPort?, CFRunLoop?) in
            state.holdUntil = 0
            state.clicksUntil = 0
            state.droppedButtons = [:]
            Self.reattach(&state)
            return Self.takeTap(&state)
        }
        Self.tearDown(old)
    }

    private static func reattach(_ state: inout State) {
        guard state.detached else { return }
        CGAssociateMouseAndMouseCursorPosition(1)
        state.detached = false
    }

    private static func takeTap(_ state: inout State) -> (CFMachPort?, CFRunLoop?) {
        let old = (state.tap, state.runLoop)
        state.tap = nil
        state.runLoop = nil
        state.installing = false
        state.droppedButtons = [:]
        state.generation += 1
        return old
    }

    private static func tearDown(_ old: (CFMachPort?, CFRunLoop?)) {
        if let tap = old.0 {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoop = old.1 { CFRunLoopStop(runLoop) }
    }

    // MARK: Watch

    /// Ticks every tenth of a second while anything is held or the tap is up, on a queue of its own.
    private func watch() {
        let start = state.withLock { state -> Bool in
            guard !state.watching else { return false }
            state.watching = true
            return true
        }
        guard start else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.setEventHandler { [weak timer] in
            if !PointerTap.shared.tick() { timer?.cancel() }
        }
        timer.resume()
    }

    /// Ends what has expired. Returns false once there is nothing left to watch.
    private func tick() -> Bool {
        let now = Self.now
        let (old, keepGoing) = state.withLock { state -> ((CFMachPort?, CFRunLoop?), Bool) in
            if now >= state.holdUntil { Self.reattach(&state) }
            // A release that hasn't come in three seconds isn't coming.
            state.droppedButtons = state.droppedButtons.filter { now - $0.value < 3 }
            let quietSince = max(state.holdUntil, state.clicksUntil)
            var old: (CFMachPort?, CFRunLoop?) = (nil, nil)
            if state.tap != nil || state.installing, now >= quietSince + Self.linger, state.droppedButtons.isEmpty {
                old = Self.takeTap(&state)
            }
            let keepGoing = state.detached || state.tap != nil || state.installing || now < quietSince
            if !keepGoing { state.watching = false }
            return (old, keepGoing)
        }
        Self.tearDown(old)
        return keepGoing
    }

    // MARK: Tap

    /// Makes the tap on a thread of its own, which runs its run loop until the tap is taken down.
    private func startTap(generation: Int) {
        let thread = Thread {
            let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                        .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged,
                                        .otherMouseDragged, .scrollWheel]
            var mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
            // Force Touch pressure and the trackpad's gesture events (NSEvent types 29 to 34).
            for raw in [29, 30, 31, 32, 34] as [UInt64] { mask |= CGEventMask(1) << raw }
            let shared = PointerTap.shared
            guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                              eventsOfInterest: mask, callback: pointerTapCallback, userInfo: nil) else {
                shared.state.withLock { state in
                    if state.generation == generation { state.installing = false }
                    state.failedAt = PointerTap.now
                }
                return
            }
            guard let runLoop = CFRunLoopGetCurrent() else {
                CFMachPortInvalidate(tap)
                return
            }
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(runLoop, source, .commonModes)
            let keep = shared.state.withLock { state -> Bool in
                // Taken down while it was being made: the gesture is over.
                guard state.generation == generation, state.installing else { return false }
                state.tap = tap
                state.runLoop = runLoop
                state.installing = false
                // With the tap in place, the pointer needn't be detached any more.
                Self.reattach(&state)
                return true
            }
            guard keep else {
                CFMachPortInvalidate(tap)
                return
            }
            CFRunLoopRun()
        }
        thread.name = "Open Island pointer hold"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// macOS turned the tap off because it was slow; turn it back on. Releases that passed while it
    /// was off can't be dropped any more.
    fileprivate func reenable() {
        let tap = state.withLock { state -> CFMachPort? in
            state.droppedButtons = [:]
            return state.tap
        }
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// macOS turned the tap off for the user's sake (secure input, say). Leave it off; the watch
    /// takes it down.
    fileprivate func disabledByUser() {
        state.withLock { $0.droppedButtons = [:] }
    }

    /// For every pointer event: true drops it. Runs on the tap's thread and must be quick.
    fileprivate func shouldDrop(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        let now = Self.now
        return state.withLock { state in
            switch type {
            case .leftMouseUp, .rightMouseUp, .otherMouseUp:
                return state.droppedButtons.removeValue(forKey: button) != nil
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                guard now < state.clicksUntil else { return false }
                state.droppedButtons[button] = now
                return true
            case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
                return now < state.holdUntil || state.droppedButtons[button] != nil
            default:
                return now < state.holdUntil
            }
        }
    }
}

private let pointerTapCallback: CGEventTapCallBack = { _, type, event, _ in
    switch type {
    case .tapDisabledByTimeout:
        PointerTap.shared.reenable()
        return Unmanaged.passUnretained(event)
    case .tapDisabledByUserInput:
        PointerTap.shared.disabledByUser()
        return Unmanaged.passUnretained(event)
    default:
        return PointerTap.shared.shouldDrop(type, event) ? nil : Unmanaged.passUnretained(event)
    }
}
