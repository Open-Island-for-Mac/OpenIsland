import AppKit
import CoreGraphics
import Foundation
import os

/// The built-in display's brightness, through the private DisplayServices framework that the
/// brightness keys and Control Center use. Reading and setting it needs no permission.
enum Brightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetLevel = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias Can = @convention(c) (CGDirectDisplayID) -> Bool

    /// The display, an observer token handed back with each call, and the callback.
    private typealias Register = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?, CFNotificationCallback) -> Int32
    private typealias Unregister = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?) -> Int32

    private struct API: @unchecked Sendable {
        let get: Get
        let set: SetLevel
        let can: Can?
        let register: Register?
        let unregister: Unregister?
    }

    private static let api: API? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
              let get = dlsym(handle, "DisplayServicesGetBrightness"),
              let set = dlsym(handle, "DisplayServicesSetBrightness") else { return nil }
        return API(get: unsafeBitCast(get, to: Get.self), set: unsafeBitCast(set, to: SetLevel.self),
                   can: dlsym(handle, "DisplayServicesCanChangeBrightness").map { unsafeBitCast($0, to: Can.self) },
                   register: dlsym(handle, "DisplayServicesRegisterForBrightnessChangeNotifications")
                       .map { unsafeBitCast($0, to: Register.self) },
                   unregister: dlsym(handle, "DisplayServicesUnregisterForBrightnessChangeNotifications")
                       .map { unsafeBitCast($0, to: Unregister.self) })
    }()

    /// Asks DisplayServices to call `callback` whenever `display`'s brightness changes, by any
    /// means: the keys, Control Center, auto-brightness. One call per change, after it is applied.
    fileprivate static func observe(_ display: CGDirectDisplayID, _ callback: CFNotificationCallback) -> Bool {
        guard let register = api?.register else { return false }
        return register(display, UnsafeRawPointer(bitPattern: UInt(display)), callback) == 0
    }

    fileprivate static func stopObserving(_ display: CGDirectDisplayID) {
        _ = api?.unregister?(display, UnsafeRawPointer(bitPattern: UInt(display)))
    }

    /// The MacBook's own screen, when it is on.
    static var builtInDisplay: CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsActive($0) != 0 }
    }

    static var isAvailable: Bool {
        guard let api, let display = builtInDisplay else { return false }
        return api.can?(display) ?? true
    }

    /// 0…1, or nil when there is no built-in display to read.
    static func level() -> Float? {
        guard let api, let display = builtInDisplay else { return nil }
        var value: Float = 0
        guard api.get(display, &value) == 0 else { return nil }
        return value
    }

    /// Sets the level and returns it, or nil when there is no built-in display to set.
    @discardableResult
    static func set(_ value: Float) -> Float? {
        guard let api, let display = builtInDisplay else { return nil }
        let level = min(max(value, 0), 1)
        let now = ProcessInfo.processInfo.systemUptime
        ownWrites.withLock { writes in
            writes.removeAll { now - $0.at > ownWindow }
            writes.append((level, now))
        }
        return api.set(display, level) == 0 ? level : nil
    }

    /// The levels Open Island set itself lately (the trackpad's edge slider, many a second), and
    /// when. Their change callbacks follow, from another thread.
    private static let ownWrites = OSAllocatedUnfairLock<[(level: Float, at: TimeInterval)]>(initialState: [])
    private static let ownWindow: TimeInterval = 0.5
    private static let ownMatch: Float = 0.000001

    /// Whether a change to `level` is one of Open Island's own writes, not the keys'. Each write
    /// answers for one callback.
    fileprivate static func isOwnWrite(_ level: Float, at time: TimeInterval) -> Bool {
        ownWrites.withLock { writes in
            writes.removeAll { time - $0.at > ownWindow }
            guard let match = writes.firstIndex(where: { abs($0.level - level) < ownMatch }) else { return false }
            writes.remove(at: match)
            return true
        }
    }

    /// When DisplayServices last called back, stamped on its own thread, so the main actor can
    /// tell a reading is still on its way to it.
    fileprivate static let lastCallback = OSAllocatedUnfairLock<TimeInterval>(initialState: 0)

    /// Whether a screen other than the MacBook's own has a brightness DisplayServices can set (an
    /// Apple display, say). The keys may be aimed at it instead.
    fileprivate static var anotherDisplayHasBrightness: Bool {
        guard let can = api?.can else { return false }
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 && can($0) }
    }

    /// The MacBook's own screen while it is connected, even asleep or mirrored, for listening to.
    fileprivate static var builtInOnline: CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
}

/// One brightness change, as DisplayServices reported it, with what the person was doing then.
private struct BrightnessReading: Sendable {
    let level: Float
    /// Seconds since boot, which (unlike the wall clock) never jumps.
    let at: TimeInterval
    /// Seconds since the last keyboard, trackpad or mouse input.
    let idle: CFTimeInterval
    /// Option and Shift were held: the keys move a quarter step.
    let fine: Bool
    let own: Bool
}

/// DisplayServices' callback. It may run on any thread, so it only reads what it needs at the
/// moment of the change (later the level may have moved again) and hands that to the main actor.
private func brightnessDidChange(_: CFNotificationCenter?, _: UnsafeMutableRawPointer?, _: CFNotificationName?,
                                 _: UnsafeRawPointer?, _ info: CFDictionary?) {
    let sent = info.flatMap { ($0 as NSDictionary)["value"] }
    guard let level = (sent as? NSNumber)?.floatValue ?? (sent as? String).flatMap(Float.init) ?? Brightness.level()
    else { return }
    let at = ProcessInfo.processInfo.systemUptime
    Brightness.lastCallback.withLock { $0 = at }
    let flags = CGEventSource.flagsState(.hidSystemState)
    let reading = BrightnessReading(
        level: level, at: at,
        idle: CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!),
        fine: flags.contains(.maskAlternate) && flags.contains(.maskShift),
        own: Brightness.isOwnWrite(level, at: at))
    DispatchQueue.main.async { MainActor.assumeIsolated { BrightnessService.current?.changed(reading) } }
}

/// Reports the built-in display's brightness when someone changes it with the brightness keys,
/// so the island can show its level bar as it does for volume. Everything else is left out:
/// auto-brightness, the Control Center slider, macOS dimming an untouched Mac, the screen
/// waking, and Open Island's own trackpad slider (which shows its own bar).
///
/// What a key press looks like, measured on this Mac: one callback per press, and the level
/// moves by exactly 1/16 (1/64 with Option-Shift), to a float's last digit. From a level between
/// steps it either keeps the step or lands on the next one; both count. A press at full or zero
/// brightness changes nothing and gets no callback at all; ControlCenter's log reports those
/// (`BrightnessKeyLog`). A press doesn't touch the keyboard's idle clock, and the idle clocks
/// only move every half second, so no rule leans on them to spot a press.
@MainActor
final class BrightnessService {
    var onChange: ((Float) -> Void)?

    private var display: CGDirectDisplayID?
    /// The built-in display went away; register again when it is back, even as the same display.
    private var lostDisplay = false
    private var last: Float?
    private var lastReadingAt: TimeInterval = 0
    /// macOS dimming an untouched Mac: the level it dimmed from, and where it has got to.
    private var dim: (from: Float, to: Float)?
    /// Times in seconds since boot. Right after a wake, only key steps count.
    private var quietUntil: TimeInterval = 0
    /// A change that couldn't be a key press arrived lately: macOS or a slider is moving the level.
    private var glidingUntil: TimeInterval = 0
    private var displaySignature: [UInt64] = []
    private var observers: [NSObjectProtocol] = []

    /// DisplayServices' callback is a C function with no context, so it finds the service here.
    fileprivate static weak var current: BrightnessService?

    /// How far from an exact step a key press can be: its float error is under 4e-7.
    private static let tolerance: Float = 0.000002
    /// Moves smaller than this are the tail of a glide, never a key.
    private static let noise: Float = 0.00001
    /// How long after a change that isn't a key press to keep treating changes as not the keys'.
    private static let glide: TimeInterval = 0.5
    /// No input for this long, and a downward change that isn't a key step is macOS dimming.
    private static let idleSeconds: CFTimeInterval = 15
    /// Callbacks closer together than this are a stream (Control Center's slider calls back every
    /// frame), not separate key presses.
    private static let streamGap: TimeInterval = 0.05

    /// ControlCenter's record of the brightness keys: presses at full or zero, which DisplayServices
    /// never reports, and a check on the changes it does.
    private let keys = BrightnessKeyLog()
    /// Brightness alerts are on. The log is only followed while the built-in display is there too.
    private var keyLogWanted = false
    /// The last press ControlCenter logged and when it arrived, until a change shown for it.
    private var recentPress: (up: Bool, at: TimeInterval)?
    /// A logged press's change arrives within this (about 60 ms, measured).
    private static let pressWindow: TimeInterval = 0.25

    func start() {
        guard observers.isEmpty else { return }
        Self.current = self
        keys.onPress = { [weak self] up, at in self?.pressed(up: up, at: at) }
        displaySignature = Self.signature()
        bind(again: false)
        // Waking, closing the lid or plugging in a screen can take the built-in display away and
        // back, and the screen brightens by itself as it wakes.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.displaysChanged(woke: true) }
            })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.displaysChanged(woke: false) }
            })
    }

    /// Follows ControlCenter's log for the brightness keys while brightness alerts are on. It only
    /// adds bars: for presses at full or zero, and for presses whose change looks like macOS's own.
    func setKeyLogEnabled(_ on: Bool) {
        keyLogWanted = on
        updateKeyLog()
    }

    /// Without the built-in display (a Mac with none, or a closed lid) no press could show anything.
    private func updateKeyLog() {
        keys.setEnabled(keyLogWanted && Brightness.builtInOnline != nil)
    }

    func stop() {
        keyLogWanted = false
        keys.stop()
    }

    /// Sets the level for Open Island's own slider, which shows its own bar. A level the screen
    /// is already at isn't written: DisplayServices wouldn't call back for it, and the record of
    /// the write would be left to swallow a key press landing there. The write's own callback
    /// moves `last`, in order with any key press that came first.
    func set(_ value: Float) {
        let level = min(max(value, 0), 1)
        if let current = Brightness.level(), abs(current - level) < Self.tolerance { return }
        Brightness.set(level)
    }

    private var rebind: DispatchWorkItem?
    /// A wake asked for a fresh registration; a display change right after it mustn't cancel that.
    private var rebindAgain = false

    /// These come in bursts; the last one decides, once the displays have settled. Screen
    /// parameters also change for reasons that leave the displays as they were; those are skipped.
    private func displaysChanged(woke: Bool) {
        let now = Self.signature()
        guard woke || now != displaySignature else { return }
        displaySignature = now
        if Brightness.builtInOnline == nil { lostDisplay = true }
        rebindAgain = rebindAgain || woke
        settle(for: 2)
        rebind?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.bind(again: self.rebindAgain)
                self.rebindAgain = false
                self.settle(for: 1)
            }
        }
        rebind = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Which displays are online, and whether each is active and awake.
    private static func signature() -> [UInt64] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return [] }
        return displays.prefix(Int(count)).map {
            UInt64($0) << 2 | (CGDisplayIsActive($0) != 0 ? 2 : 0) | (CGDisplayIsAsleep($0) != 0 ? 1 : 0)
        }.sorted()
    }

    /// Listens to the built-in display. While it is away (lid closed, mid-reconfiguration) the
    /// old registration stays; when it comes back, or after a wake, it is registered afresh.
    private func bind(again: Bool) {
        updateKeyLog()
        guard let now = Brightness.builtInOnline else {
            lostDisplay = true
            return
        }
        guard now != display || lostDisplay || again else { return }
        if let display { Brightness.stopObserving(display) }
        display = nil
        guard Brightness.observe(now, brightnessDidChange) else {
            // DisplayServices may not be ready yet after a wake. Try again shortly, a few times.
            lostDisplay = true
            guard bindRetries < 3 else { return }
            bindRetries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                MainActor.assumeIsolated { self?.bind(again: true) }
            }
            return
        }
        display = now
        lostDisplay = false
        bindRetries = 0
        resync()
    }

    private var bindRetries = 0

    /// Ignores all but key steps for a moment (the screen brightening as it wakes).
    private func settle(for seconds: TimeInterval) {
        quietUntil = max(quietUntil, ProcessInfo.processInfo.systemUptime + seconds)
        resync()
    }

    /// Reads the level afresh, unless a reading is on its way: it may be a press whose change
    /// would then be lost.
    private func resync() {
        let now = ProcessInfo.processInfo.systemUptime
        let lastCallback = Brightness.lastCallback.withLock { $0 }
        guard now - max(lastCallback, lastReadingAt) > Self.streamGap, let level = Brightness.level() else { return }
        last = level
    }

    fileprivate func changed(_ reading: BrightnessReading) {
        let level = reading.level
        guard level.isFinite else { return }
        let now = reading.at
        let gap = now - lastReadingAt
        lastReadingAt = now
        // Open Island's own slider: follow it, so the next key press is measured from there.
        if reading.own {
            last = level
            return
        }
        guard let previous = last else {
            last = level
            return
        }
        last = level
        let delta = level - previous
        let calm = now >= quietUntil && now >= glidingUntil

        // No change. A key press at full or zero doesn't call back (`pressed(up:)` covers it), so
        // this is something else; a stream of them is something holding the level at an end.
        guard abs(delta) >= Self.tolerance else {
            let end = level >= 1 - Self.tolerance || level <= Self.tolerance
            if end, gap < Self.streamGap { glidingUntil = max(glidingUntil, now + Self.glide) }
            return
        }
        // The tail of a glide.
        guard abs(delta) >= Self.noise else {
            glidingUntil = max(glidingUntil, now + Self.glide)
            if let dim, abs(previous - dim.to) < Self.noise { self.dim = (dim.from, level) }
            return
        }

        // ControlCenter logged a press this way a moment ago. Its change still has a key's shape (a
        // step, or a landing on one), but not its timing: it may come mid-glide, after a long idle
        // or right after a wake, when a landing alone could be macOS's.
        let logged = recentPress.map { now - $0.at < Self.pressWindow && $0.up == (delta > 0) } ?? false

        let wholeStep = abs(abs(delta) - 1.0 / 16) < Self.tolerance
        let quarterStep = abs(abs(delta) - 1.0 / 64) < Self.tolerance
        let keyStep = wholeStep || (quarterStep && reading.fine)

        // An untouched Mac dims itself, in one change or a glide. Remember from where.
        if !keyStep, !logged, delta < 0, reading.idle > Self.idleSeconds {
            if let dim, abs(previous - dim.to) < Self.noise {
                self.dim = (dim.from, level)
            } else {
                dim = (previous, level)
            }
            glidingUntil = max(glidingUntil, now + Self.glide)
            return
        }
        // The screen coming back from that dim, straight from where it got to.
        if let dim {
            self.dim = nil
            if abs(previous - dim.to) < Self.noise, abs(level - dim.from) < 0.001 {
                glidingUntil = max(glidingUntil, now + Self.glide)
                return
            }
        }

        if keyStep {
            if logged { recentPress = nil }
            onChange?(level)
            return
        }
        // A press from between steps lands on the next one.
        let step: Float = reading.fine ? 1.0 / 64 : 1.0 / 16
        // (`last` follows a drift too small to show, so a landing can be a hair over one step.)
        let landed = abs(delta) < step + Self.noise && Self.isMultiple(level, of: step)
        guard landed else {
            glidingUntil = max(glidingUntil, now + Self.glide)
            return
        }
        if logged {
            recentPress = nil
            onChange?(level)
        } else if calm {
            onChange?(level)
        }
    }

    /// ControlCenter acted on a brightness key. Its change, if any, follows in about 60 ms and is
    /// shown from `changed(_:)`. A press at the end it pushes against changes nothing, so it is
    /// shown here. (A press that just took the level there may be seen here too, after its change:
    /// the same level shows twice.)
    private func pressed(up: Bool, at time: TimeInterval) {
        // The line doesn't say which screen the key was for. Control aims it at another screen.
        guard !CGEventSource.flagsState(.hidSystemState).contains(.maskControl) else { return }
        recentPress = (up, time)
        guard let level = Brightness.level(), up ? level >= 1 - Self.tolerance : level <= Self.tolerance
        else { return }
        // Another keyboard may aim the keys at another screen too: with a second screen whose
        // brightness can change, a press that changed nothing here may have been for it.
        guard !Brightness.anotherDisplayHasBrightness else { return }
        onChange?(level)
    }

    private static func isMultiple(_ value: Float, of step: Float) -> Bool {
        let steps = value / step
        return abs(steps - steps.rounded()) * step < tolerance
    }
}
