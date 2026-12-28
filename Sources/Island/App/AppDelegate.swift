import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let showSettingsNotification = Notification.Name("io.github.open-island-for-mac.openisland.showSettings")

    private let model = IslandModel()
    private var panel: IslandPanel?
    private var catcher: DropCatcherPanel?
    private var mouse: MouseTracker?
    private var statusItem: StatusItemController?
    private var settings: SettingsWindowController?
    private var hotKey: HotKey?
    private var voiceHotKey: HotKey?
    private var glow: GlowPanel?
    private var pollTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private let cover = SystemCover()
    private let corners = ScreenCorners()
    private let fullscreen = FullscreenWindowController()
    private let mirror = NotchStripMirror.shared
    private var sigterm: DispatchSourceSignal?
    private var layoutWork: DispatchWorkItem?
    private var quitting = false
    private var quitReplied = false

    private var dragBaseline: Int?
    private var pressBeganInside = false
    private var lastPointer = NSPoint.zero
    private var lastPointerMove = Date()
    private var appBeforeSearch: NSRunningApplication?
    private var scrollMonitor: Any?
    /// Finger travel since the two-finger gesture began (right and down are positive).
    private var swipe = CGVector.zero
    /// A gesture is in progress and began on the island.
    private var swipeActive = false
    /// The direction it settled on; the other axis is ignored from then on.
    private var swipeAxis: SwipeAxis?
    /// It has already done its thing; the rest of the gesture is ignored.
    private var swipeHandled = false

    private enum SwipeAxis { case horizontal, vertical }
    /// Points of finger travel at which a swipe takes effect. Short enough to be quick, long enough
    /// that the island visibly follows the fingers on the way.
    private static let commitVertical: CGFloat = 36
    private static let commitHorizontal: CGFloat = 56

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier, Self.anotherCopyStillRunning(id) {
            // Opening Island again while it runs brings up the running copy's settings.
            DistributedNotificationCenter.default().postNotificationName(Self.showSettingsNotification, object: nil,
                                                                         userInfo: nil, deliverImmediately: true)
            NSApp.terminate(nil)
            return
        }

        let settings = SettingsWindowController(model: model)
        self.settings = settings
        model.openWindow = { page in settings.show(page) }
        model.onKeyboardFocusChange = { [weak self] wantsKeyboard in self?.setKeyboardFocus(wantsKeyboard) }
        model.onLayoutChange = { [weak self] in self?.handleMouse(NSEvent.mouseLocation, .mouseMoved) }
        model.onVoiceSessionChange = { [weak self] active in self?.setGlow(active) }
        model.start()

        let panel = IslandPanel()
        let host = IslandHostingView(rootView: IslandRootView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel

        let catcher = DropCatcherPanel()
        catcher.onDragEnter = { [weak self] in self?.fileDragEntered() }
        catcher.onDrop = { [weak self] urls in
            self?.model.shelf.add(urls)
            self?.model.endFileDrag()
        }
        self.catcher = catcher

        statusItem = StatusItemController(model: model) { [weak self] in self?.showFullscreenDemo() }
        mouse = MouseTracker { [weak self] point, type in self?.handleMouse(point, type) }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.handleScroll(event) }
            return event
        }
        applyPrefs()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleLayout() }
        })
        observers.append(center.addObserver(forName: Prefs.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyPrefs() }
        })
        // Lock, screen saver, sleep, user switching and logout: leave the screen to macOS at once,
        // and come back only after its unlock animation has finished.
        cover.onCover = { [weak self] in self?.hideForSystem() }
        cover.onUncover = { [weak self] afterUnlock in self?.showAfterSystem(afterUnlock: afterUnlock) }
        cover.start()
        if cover.isCovered { hideForSystem() }

        // `pkill` (and logout scripts) send SIGTERM: quit properly, with the closing animation.
        // terminate() waits for its reply in a nested run loop, so it must not run inside a
        // main-queue block (the reply is queued behind it). Hand it to the run loop instead, and
        // make sure a quit can never hang.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { exit(0) }
            RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        }
        source.activate()
        sigterm = source
        observers.append(DistributedNotificationCenter.default().addObserver(forName: Self.showSettingsNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { settings.show() }
        })
    }

    /// A copy that is quitting (with its closing animation) gets a moment to finish first.
    private static func anotherCopyStillRunning(_ id: String) -> Bool {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0 != .current }
        let deadline = Date().addingTimeInterval(1.5)
        while others.contains(where: { !$0.isTerminated }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return others.contains { !$0.isTerminated }
    }

    /// A way to see the full-screen window for yourself: it closes on Esc, a click, or after 12 seconds.
    private func showFullscreenDemo() {
        guard !cover.isCovered else { return }
        let seconds = 12.0
        let endsAt = Date().addingTimeInterval(seconds)
        let notch = model.geometry.hasNotch ? model.geometry.notchSize : .zero
        fullscreen.show(autoClose: seconds) { dismiss in
            FullscreenDemoView(notch: notch, endsAt: endsAt, dismiss: dismiss)
        }
    }

    @objc func showSettingsWindow(_ sender: Any?) {
        settings?.show()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings?.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }

    /// Quitting folds the island back into the notch, then fades it, instead of vanishing mid-frame.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let panel, panel.isVisible, panel.alphaValue > 0, !cover.isCovered, !quitting else { return .terminateNow }
        quitting = true
        model.prepareForExit()
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // While a quit waits, AppKit runs the run loop in its modal-panel mode, so these timers are
        // added for all common modes.
        let fade = Timer(timeInterval: reduce ? 0.05 : 0.42, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.15
                    panel.animator().alphaValue = 0
                    self?.glow?.animator().alphaValue = 0
                }, completionHandler: { MainActor.assumeIsolated { self?.finishQuit() } })
            }
        }
        // Never hold up a quit for long.
        let deadline = Timer(timeInterval: 1.0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishQuit() }
        }
        RunLoop.main.add(fade, forMode: .common)
        RunLoop.main.add(deadline, forMode: .common)
        return .terminateLater
    }

    private func finishQuit() {
        guard !quitReplied else { return }
        quitReplied = true
        catcher?.orderOut(nil)
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    // MARK: System transitions

    private func hideForSystem() {
        model.edges.setSuspended(true)
        model.collapse()
        model.clearPill()
        stopPolling()
        panel?.ignoresMouseEvents = true
        panel?.orderOut(nil)
        catcher?.orderOut(nil)
        glow?.orderOut(nil)
        corners.hide()
        fullscreen.close()
        mirror.update(enabled: false, geometry: model.geometry, covered: true)
    }

    private func showAfterSystem(afterUnlock: Bool) {
        model.edges.setSuspended(false)
        // A volume or brightness key pressed at the lock screen set a pill no one saw; don't fade it in.
        model.clearPill()
        guard let panel else { return }
        panel.alphaValue = 0
        layout()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.1 : 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        // The unlock pill waits until the island is back, so it never plays over macOS's own unlock.
        if afterUnlock {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                MainActor.assumeIsolated { self?.model.unlocked() }
            }
        }
    }

    /// Displays settle in a burst of changes (lid, wake, hot-plug); lay out once they stop.
    private func scheduleLayout() {
        layoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.layout() } }
        layoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func applyPrefs() {
        model.applyPrefs()
        statusItem?.setVisible(model.prefs.showMenuBarIcon)
        if model.prefs.searchHotKey, hotKey == nil {
            let combo = HotKey.optionSpace
            hotKey = HotKey(keyCode: combo.keyCode, modifiers: combo.modifiers) { [weak self] in
                guard let self else { return }
                self.model.panel == .search ? self.model.collapse() : self.model.open(.search)
            }
        } else if !model.prefs.searchHotKey, let hotKey {
            hotKey.unregister()
            self.hotKey = nil
        }
        if model.prefs.voiceHotKey, voiceHotKey == nil {
            let combo = HotKey.optionShiftSpace
            voiceHotKey = HotKey(keyCode: combo.keyCode, modifiers: combo.modifiers) { [weak self] in
                self?.model.toggleVoice()
            }
        } else if !model.prefs.voiceHotKey, let voiceHotKey {
            voiceHotKey.unregister()
            self.voiceHotKey = nil
        }
        layout()
    }

    /// Pins the island window to the top of the notched (or main) display.
    private func layout() {
        // The screen's corners don't depend on the island: they follow the displays and the setting.
        corners.update(enabled: model.prefs.roundedCorners, covered: cover.isCovered,
                       roundness: model.prefs.cornerRoundness, includeTop: model.prefs.roundTopCorners)
        guard let panel, let catcher else { return }
        guard model.updateGeometry() else {
            panel.orderOut(nil)
            catcher.orderOut(nil)
            mirror.update(enabled: false, geometry: model.geometry, covered: true)
            return
        }
        let g = model.geometry
        mirror.update(enabled: model.prefs.fillNotchStrip, geometry: g, covered: cover.isCovered)
        // Room for the largest state (search plus its results) and the shadow.
        let size = CGSize(width: 760, height: g.notchSize.height + 480)
        let frame = CGRect(x: g.centerX - size.width / 2, y: g.screenTop - size.height,
                           width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
        // Never bring the island back over a lock screen or screen saver.
        guard !cover.isCovered else { return }
        panel.orderFrontRegardless()

        if g.hasNotch {
            // Stay well inside the notch's rounded silhouette so the black never shows.
            let notch = g.notchRect
            let inside = CGRect(x: notch.minX + 14, y: notch.minY + 3, width: notch.width - 28, height: notch.height - 3)
            catcher.setFrame(inside, display: false)
            catcher.orderFrontRegardless()
        } else {
            catcher.orderOut(nil)
        }
    }

    // MARK: Voice glow

    /// The glow window exists only while the voice assistant runs, so it costs nothing otherwise.
    private func setGlow(_ active: Bool) {
        if active {
            let panel = glow ?? GlowPanel()
            if glow == nil {
                let host = NSHostingView(rootView: GlowView(model: model))
                host.sizingOptions = []
                panel.contentView = host
                glow = panel
            }
            panel.setFrame(model.geometry.screenFrame, display: true)
            panel.orderFrontRegardless()
        } else if let panel = glow {
            // Let the fade-out play before taking the window away.
            // Motion.glowOut is 0.7 s; keep the window a beat longer so the fade finishes on screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, !self.model.voiceSession else { return }
                panel.orderOut(nil)
            }
        }
    }

    // MARK: Keyboard

    /// Search needs the keyboard. Island never keeps focus otherwise, so typing in the
    /// user's app isn't interrupted by a click on the island.
    private func setKeyboardFocus(_ wantsKeyboard: Bool) {
        guard let panel else { return }
        if wantsKeyboard {
            let front = NSWorkspace.shared.frontmostApplication
            if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { appBeforeSearch = front }
            panel.allowsKey = true
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.allowsKey = false
            panel.resignKey()
            // NSApp.isActive reads true while a non-activating panel is key, so don't rely on it.
            if let previous = appBeforeSearch, !previous.isTerminated {
                previous.activate()
            } else {
                NSApp.deactivate()
            }
            appBeforeSearch = nil
        }
    }

    // MARK: Pointer

    private func handleMouse(_ point: NSPoint, _ type: NSEvent.EventType) {
        guard let panel else { return }
        guard model.isPresented else {
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
            return
        }
        if point != lastPointer {
            lastPointer = point
            lastPointerMove = Date()
        }
        let buttonDown = NSEvent.pressedMouseButtons & 1 != 0

        switch type {
        case .leftMouseDown:
            dragBaseline = NSPasteboard(name: .drag).changeCount
            pressBeganInside = model.contains(point)
            // The island swells under a held click (not a Control-click, which opens its menu).
            model.swipeFeedback.setPressed(pressBeganInside && model.bodyContains(point)
                                           && !NSEvent.modifierFlags.contains(.control))
            // (A menu the island opened takes its own clicks; the island stays open behind it.)
            if model.panel != nil, !pressBeganInside, !model.holdingForMenu {
                model.collapse()
            }
        case .leftMouseDragged:
            if !model.isFileDragging,
               model.dragActivationZone.contains(point),
               let baseline = dragBaseline,
               NSPasteboard(name: .drag).changeCount != baseline,
               Self.dragHasFiles() {
                model.beginFileDrag()
            }
        case .leftMouseUp:
            dragBaseline = nil
            pressBeganInside = false
        default:
            break
        }
        if !buttonDown {
            pressBeganInside = false
            // A menu or drag can swallow the mouse-up; never leave the island swollen.
            model.swipeFeedback.setPressed(false)
        }
        if model.isFileDragging, !buttonDown { model.endFileDrag() }

        // The island takes clicks wherever it is drawn, in every state, so it always responds
        // the same way; everywhere else clicks go straight through to the menu bar and windows.
        let capture = model.contains(point) || pressBeganInside
        if panel.ignoresMouseEvents == capture {
            panel.ignoresMouseEvents = !capture
        }

        // Another app's drag passing by shouldn't open the island; our own scrub shouldn't close it.
        model.pointerMoved(inside: model.hoverContains(point) || pressBeganInside,
                           buttonDown: buttonDown && !pressBeganInside)
        if model.openedByHover, Date().timeIntervalSince(lastPointerMove) > 12 {
            model.pointerIdle()
        }
        updatePolling()
    }

    /// Two-finger swipes on the island (see `IslandModel.swipeAction` for what each does). The
    /// island follows the fingers while they move, takes effect at the commit distance, and
    /// springs back if they lift before it.
    private func handleScroll(_ event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else { return }
        // The end of a gesture can arrive after the island has changed shape under the fingers,
        // so it is handled before anything checks where the pointer is.
        if event.phase == .ended || event.phase == .cancelled {
            endSwipe()
            return
        }
        // Fingers lifted and the trackpad is coasting: not a swipe.
        guard event.momentumPhase.isEmpty else { return }
        guard model.bodyContains(NSEvent.mouseLocation) else {
            if swipeActive { endSwipe() }
            return
        }
        if event.phase == .began {
            swipe = .zero
            swipeActive = true
            swipeAxis = nil
            swipeHandled = false
            model.swipeBegan()
        }
        guard swipeActive, !swipeHandled else { return }

        // Normalise to finger direction whatever the "natural scrolling" setting.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        swipe.dx += event.scrollingDeltaX * sign
        swipe.dy += event.scrollingDeltaY * sign

        // Settle on an axis once the fingers have clearly gone one way. Until the swipe takes
        // effect it can change its mind, if they turn out to have gone the other way far more.
        let across = abs(swipe.dx), down = abs(swipe.dy)
        switch swipeAxis {
        case nil:
            guard max(across, down) > 10 else { return }
            if down > across * 1.3 { swipeAxis = .vertical } else if across > down * 1.3 { swipeAxis = .horizontal } else { return }
        case .horizontal? where down > across * 2 && down > 16:
            swipeAxis = .vertical
        case .vertical? where across > down * 2 && across > 16:
            swipeAxis = .horizontal
        default:
            break
        }
        guard let axis = swipeAxis else { return }
        // The Shelf scrolls sideways by itself; that is not a swipe on the island.
        if axis == .horizontal, case .expanded(.shelf) = model.mode { return }

        let vertical = axis == .vertical
        let travel = vertical ? swipe.dy : swipe.dx
        let direction: IslandModel.SwipeDirection = vertical ? (travel > 0 ? .down : .up) : (travel > 0 ? .right : .left)
        let commit = vertical ? Self.commitVertical : Self.commitHorizontal
        let hasAction = model.swipeAction(direction) != nil

        if hasAction, abs(travel) >= commit {
            swipeHandled = true
            model.swiped(direction)
            // Springing back in the same run-loop turn as the island's own change makes SwiftUI
            // merge the two transactions and freezes the new content's entrance half way
            // (blurred, half faded), so the release gets a turn of its own.
            DispatchQueue.main.async { [feedback = model.swipeFeedback] in
                MainActor.assumeIsolated { feedback.release() }
            }
        } else {
            model.swipeFeedback.track(dx: vertical ? 0 : travel, dy: vertical ? travel : 0, commit: commit, hasAction: hasAction)
        }
    }

    private func endSwipe() {
        let handled = swipeHandled
        let wasActive = swipeActive
        swipe = .zero
        swipeActive = false
        swipeAxis = nil
        swipeHandled = false
        model.swipeFeedback.release()
        if wasActive { model.swipeEnded(handled: handled) }
    }

    private func fileDragEntered() {
        model.beginFileDrag()
        panel?.ignoresMouseEvents = false
        updatePolling()
    }

    /// Mouse monitors can go quiet (drags, other apps' tracking loops, a still pointer while the
    /// island changes under it), so while the island is open or hovered we also sample the pointer.
    private func updatePolling() {
        let needed = model.hovering || model.panel != nil || model.isFileDragging
        if needed, pollTimer == nil {
            let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleMouse(NSEvent.mouseLocation, .mouseMoved) }
            }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            pollTimer = timer
        } else if !needed {
            stopPolling()
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private static func dragHasFiles() -> Bool {
        NSPasteboard(name: .drag).types?.contains(.fileURL) ?? false
    }
}
