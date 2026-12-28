import AppKit
import IOKit
import Observation

/// Hold a key, and the trackpad's edges become controls:
/// - slide along the right edge for volume, the left edge for brightness
/// - slide along the bottom edge to move back or forward through what's playing
/// - slide across the top edge and lift to choose one of its buttons
/// - tap near the top to play or pause, or a top corner to mute
/// - draw a shape in the middle to run what you gave it
/// Let go of the key, and the trackpad is a trackpad again.
@MainActor
@Observable
final class TrackpadEdges {
    enum Status: Equatable {
        case off
        case noTrackpad
        case ready(String)

        var text: String {
            switch self {
            case .off: "Off"
            case .noTrackpad: "No trackpad found"
            case .ready(let text): text
            }
        }
    }

    /// The top edge's buttons, while the island shows them.
    private(set) var buttons: [SearchService.Result] = []
    /// The button under the finger.
    private(set) var selected: Int?
    private(set) var status: Status = .off

    @ObservationIgnored private weak var model: IslandModel?
    @ObservationIgnored private var engine = EdgeGestureEngine()
    @ObservationIgnored private let pointer = PointerLock()
    /// The trackpad the gesture under way is on (a Magic Trackpad and the built-in one can both be in use).
    @ObservationIgnored private var device: UInt?
    @ObservationIgnored private var holdingPointer = false
    @ObservationIgnored private var lastFrameAt: Double = 0
    @ObservationIgnored private var watchdog: Timer?
    @ObservationIgnored private var running = false
    /// The island is covered for the system (the Mac is locked, say): the edges do nothing then.
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var key: EdgeKey = .fn
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var notifyPort: IONotificationPortRef?
    @ObservationIgnored private var pendingRestart: DispatchWorkItem?
    @ObservationIgnored private var volumeSettable = true

    @ObservationIgnored private var volume: Float = 0
    @ObservationIgnored private var brightness: Float = 0
    @ObservationIgnored private var step = 0
    @ObservationIgnored private var scrub: Scrub?

    private struct Scrub {
        let start: Double
        let duration: Double
        /// Seconds the full width of the trackpad moves.
        let perWidth: Double
        var offset: Double = 0
        var seekedAt: Double = 0
        var seeked: Double?

        var target: Double { min(max(0, start + offset), duration) }
    }

    /// Sliding 60% of the trackpad's height runs a slider from one end to the other.
    private static let sliderGain = 1 / 0.6
    /// Haptic detents, as many as the volume keys have steps.
    private static let steps = 16

    func attach(_ model: IslandModel) {
        self.model = model
        EdgeRouter.shared = self
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // The trackpad's driver restarts after sleep, and its old device stops sending frames.
            MainActor.assumeIsolated { self?.scheduleRestart() }
        }
        watchForTrackpads()
    }

    /// While the island is covered for the system (the Mac is locked, a screen is being shared),
    /// the edges do nothing, and whatever was under way ends without running.
    func setSuspended(_ on: Bool) {
        guard suspended != on else { return }
        suspended = on
        if on { finishGesture() }
    }

    /// Follows the settings: on or off, and which key.
    func update(enabled: Bool, key: EdgeKey) {
        self.key = key
        MultitouchMonitor.shared.setKey(key)
        if enabled, !running {
            running = true
            restart()
        } else if !enabled, running {
            running = false
            finishGesture()
            MultitouchMonitor.shared.stop()
            status = .off
        }
    }

    func stop() {
        update(enabled: false, key: key)
        pendingRestart?.cancel()
        pointer.releaseNow()
    }

    private func restart() {
        guard running else { return }
        finishGesture()
        let found = MultitouchMonitor.shared.start { frame, surface, device in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { EdgeRouter.shared?.handle(frame, surface: surface, device: device) }
            }
        }
        status = found == 0 ? .noTrackpad : .ready(Self.describe(MultitouchMonitor.shared.surfaces))
    }

    /// Lists the trackpads again once things settle (a driver takes a moment to attach), and never
    /// in the middle of a gesture.
    fileprivate func scheduleRestart(after delay: Double = 1.5) {
        pendingRestart?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.running else { return }
                if self.engine.isIdle { self.restart() } else { self.scheduleRestart(after: 1) }
            }
        }
        pendingRestart = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// A trackpad connecting or going away (a Magic Trackpad over Bluetooth, the built-in one's
    /// driver after sleep) lists them all again.
    private func watchForTrackpads() {
        guard notifyPort == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notifyPort = port
        IONotificationPortSetDispatchQueue(port, .main)
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            guard IOServiceAddMatchingNotification(port, type, IOServiceMatching("AppleMultitouchDevice"),
                                                   trackpadsChanged, nil, &iterator) == KERN_SUCCESS else { continue }
            // The ones already there; draining also arms the notification.
            drainServices(iterator)
        }
    }

    private static func describe(_ surfaces: [MultitouchMonitor.Surface]) -> String {
        surfaces.sorted { $0.builtIn && !$1.builtIn }.map { surface in
            let size = "\(Int(surface.widthMM.rounded())) × \(Int(surface.heightMM.rounded())) mm"
            return (surface.builtIn ? "Built-in, " : "Magic Trackpad, ") + size
        }.joined(separator: "; ")
    }

    // MARK: Frames

    fileprivate func handle(_ frame: TouchFrame, surface: MultitouchMonitor.Surface, device id: UInt) {
        guard running, !suspended else { return }
        if engine.isIdle {
            device = id
            engine.config.widthMM = surface.widthMM
            engine.config.heightMM = surface.heightMM
        } else if device != id {
            return   // the other trackpad, while this one is busy
        }
        lastFrameAt = ProcessInfo.processInfo.systemUptime
        for event in engine.feed(frame) { apply(event) }
        if holdingPointer { pointer.engage() }
        MultitouchMonitor.shared.setListening(!engine.isIdle)
        watch()
    }

    /// If frames stop mid-gesture (the trackpad went to sleep, the app was busy), treat it as a lift.
    private func watch() {
        guard !engine.isIdle else {
            watchdog?.invalidate()
            watchdog = nil
            return
        }
        guard watchdog == nil else { return }
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.engine.isIdle else { return }
                // Frames still reaching the framework mean the trackpad is fine and the island was
                // only busy: they'll be handled in a moment.
                let now = ProcessInfo.processInfo.systemUptime
                if now - MultitouchMonitor.shared.lastFrameAt > 0.4, now - self.lastFrameAt > 0.4 { self.finishGesture() }
            }
        }
    }

    /// Ends whatever is under way without running anything: a button under the finger or a shape
    /// half drawn is let go, not chosen.
    private func finishGesture() {
        for event in engine.cancel() { apply(event) }
        MultitouchMonitor.shared.setListening(false)
        watchdog?.invalidate()
        watchdog = nil
        if holdingPointer {
            holdingPointer = false
            pointer.release()
        }
    }

    // MARK: Gestures

    private func apply(_ event: EdgeGestureEngine.Event) {
        guard let model else { return }
        switch event {
        case .touched:
            holdingPointer = model.prefs.edgeHoldsPointer
            if holdingPointer { pointer.engage() }

        case .began(.right):
            volumeSettable = model.volume.canSetVolume
            guard volumeSettable else {
                model.showEdgePill(Pill(id: "edge.volume.fixed", glyph: .symbol("speaker.slash.fill", tint: Palette.textSecondary),
                                        title: "This output's volume can't be changed", duration: 1.8))
                return
            }
            volume = model.volume.current?.volume ?? 0.5
            step = Self.step(volume)
        case .began(.left):
            guard let level = Brightness.level() else {
                brightness = -1
                model.showEdgePill(Pill(id: "edge.brightness.none", glyph: .symbol("sun.max.fill", tint: Palette.textSecondary),
                                        title: "No built-in display", duration: 1.6))
                return
            }
            brightness = level
            step = Self.step(brightness)
        case .began(.bottom):
            startScrub()
        case .began(.top):
            showButtons()
        case .began(.middle):
            model.showEdgePill(Pill(id: "edge.shape", glyph: .symbol("scribble", tint: .white), title: "Draw a shape", duration: 30))

        case .slid(.right, let delta):
            guard volumeSettable else { return }
            volume = Self.clamp(volume + Float(delta * Self.sliderGain))
            model.volume.setVolume(volume)
            model.showVolumeLevel(volume, muted: false)
            detent(for: volume)
        case .slid(.left, let delta):
            guard brightness >= 0 else { return }
            brightness = Self.clamp(brightness + Float(delta * Self.sliderGain))
            model.brightness.set(brightness)
            model.showBrightnessLevel(brightness)
            detent(for: brightness)
        case .slid(.bottom, let delta):
            moveScrub(by: delta)
        case .slid:
            break

        case .pointed(let x):
            select(x)
        case .chose(let x):
            choose(x)

        case .tapped(.top):
            playPause()
        case .tapped(.corner):
            model.volume.toggleMute()
            if let now = model.volume.current { model.showVolumeLevel(now.volume, muted: now.muted) }
            model.edgeHaptic(.generic)

        case .drew(let path):
            runShape(path)

        case .ended(let zone):
            switch zone {
            case .bottom: finishScrub()
            case .top: hideButtons()
            case .middle: model.clearEdgePill("edge.shape")
            default: break
            }
            if holdingPointer {
                holdingPointer = false
                pointer.release()
            }
        }
    }

    private static func clamp(_ value: Float) -> Float { min(max(value, 0), 1) }
    private static func step(_ level: Float) -> Int { Int((level * Float(steps)).rounded(.down)) }

    /// A light tick for every step a slider passes, as the volume keys move.
    private func detent(for level: Float) {
        let now = Self.step(level)
        guard now != step else { return }
        step = now
        model?.edgeHaptic(.levelChange)
    }

    // MARK: Scrubbing

    private func startScrub() {
        guard let model else { return }
        // Without Now Playing, the island doesn't know what's playing or where it is.
        guard model.prefs.nowPlaying else {
            scrub = nil
            model.showEdgePill(Pill(id: "edge.scrub", glyph: .symbol("play.slash.fill", tint: Palette.textSecondary),
                                    title: "Turn on Now Playing to scrub", duration: 1.8))
            return
        }
        guard let track = model.nowPlaying.track, track.duration > 1 else {
            scrub = nil
            model.showEdgePill(Pill(id: "edge.scrub", glyph: .symbol("play.slash.fill", tint: Palette.textSecondary),
                                    title: "Nothing playing", duration: 1.6))
            return
        }
        scrub = Scrub(start: model.nowPlaying.elapsed(at: Date()), duration: track.duration,
                      perWidth: min(max(track.duration / 4, 30), 180))
        showScrub()
    }

    private func moveScrub(by delta: Double) {
        guard var current = scrub else { return }
        current.offset += delta * current.perWidth
        // Past either end, coming back moves it again straight away.
        current.offset = min(max(current.offset, -current.start), current.duration - current.start)
        let now = ProcessInfo.processInfo.systemUptime
        // Seeking as you go, but not so often that the player stutters.
        if now - current.seekedAt > 0.3 {
            model?.nowPlaying.seek(to: current.target)
            current.seekedAt = now
            current.seeked = current.target
        }
        scrub = current
        showScrub()
    }

    private func finishScrub() {
        guard let current = scrub else { return }
        if current.seeked != current.target { model?.nowPlaying.seek(to: current.target) }
        scrub = nil
    }

    private func showScrub() {
        guard let current = scrub else { return }
        let forward = current.offset >= 0
        let offset = Self.clock(abs(current.offset))
        model?.showEdgePill(Pill(id: "edge.scrub", glyph: .symbol(forward ? "goforward" : "gobackward", tint: .white),
                                 title: "\(Self.clock(current.target)) of \(Self.clock(current.duration))",
                                 accessory: .text((forward ? "+" : "−") + offset, tint: Palette.textSecondary),
                                 duration: 1.6))
    }

    private static func clock(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3600, minutes = total / 60 % 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    // MARK: Play, pause

    private func playPause() {
        guard let model else { return }
        // With Now Playing on, an empty player stays empty: the play key would open Music instead.
        if model.prefs.nowPlaying, model.nowPlaying.track == nil {
            model.showEdgePill(Pill(id: "edge.play", glyph: .symbol("play.slash.fill", tint: Palette.textSecondary),
                                    title: "Nothing playing", duration: 1.4))
            return
        }
        guard model.prefs.nowPlaying else {
            // Nothing tells the island what's playing, so it can't say which way it went.
            MediaRemote.send(.togglePlayPause)
            model.showEdgePill(Pill(id: "edge.play", glyph: .symbol("playpause.fill", tint: .white), title: "Play / Pause", duration: 1.2))
            model.edgeHaptic(.generic)
            return
        }
        model.nowPlaying.togglePlayPause()
        let playing = model.nowPlaying.isPlaying
        model.showEdgePill(Pill(id: "edge.play", glyph: .symbol(playing ? "play.fill" : "pause.fill", tint: .white),
                                title: model.nowPlaying.track?.title ?? (playing ? "Playing" : "Paused"), duration: 1.4))
        model.edgeHaptic(.generic)
    }

    // MARK: Top edge buttons

    private func showButtons() {
        guard let model else { return }
        buttons = model.prefs.edgeButtons.compactMap { $0 }
        selected = nil
        guard !buttons.isEmpty else {
            model.showEdgePill(Pill(id: "edge.buttons", glyph: .symbol("rectangle.grid.1x2", tint: Palette.textSecondary),
                                    title: "No buttons set up", duration: 1.6))
            return
        }
        model.openEdgeButtons()
    }

    private func select(_ x: Double) {
        guard !buttons.isEmpty else { return }
        let index = min(buttons.count - 1, max(0, Int(x * Double(buttons.count))))
        guard index != selected else { return }
        selected = index
        model?.edgeHaptic(.alignment)
    }

    private func choose(_ x: Double) {
        // Something else closed the buttons (an alert, say): lifting runs nothing you can't see.
        guard let model, model.panel == .edgeButtons else {
            selected = nil
            return
        }
        select(x)
        guard let index = selected, buttons.indices.contains(index) else { return }
        let result = buttons[index]
        hideButtons()
        // In its own turn: a mode change and the action's own animation in one turn can freeze the island.
        DispatchQueue.main.async { [weak model] in model?.runEdgeAction(result) }
    }

    private func hideButtons() {
        guard let model else { return }
        if model.panel == .edgeButtons { model.collapse() }
        selected = nil
    }

    // MARK: Shapes

    private func runShape(_ path: [CGPoint]) {
        guard let model else { return }
        guard let match = ShapeRecognizer.recognize(path) else {
            model.showEdgePill(Pill(id: "edge.shape.done", glyph: .symbol("questionmark", tint: Palette.textSecondary),
                                    title: "Didn't catch that shape", duration: 1.6))
            return
        }
        guard let action = model.prefs.edgeShapes[match.shape.rawValue] else {
            model.showEdgePill(Pill(id: "edge.shape.done", glyph: .symbol(match.shape.symbol, tint: Palette.textSecondary),
                                    title: "\(match.shape.title) does nothing yet", duration: 1.8))
            return
        }
        model.showEdgePill(Pill(id: "edge.shape.done", glyph: .symbol(match.shape.symbol, tint: .white),
                                title: action.edgeTitle, duration: 1.4))
        model.edgeHaptic(.generic)
        DispatchQueue.main.async { [weak model] in model?.runEdgeAction(action) }
    }
}

#if DEBUG
extension TrackpadEdges {
    func debugSet(buttons: [SearchService.Result], selected: Int?) {
        self.buttons = buttons
        self.selected = selected
    }
}
#endif

/// Frames arrive through a C callback; this finds the controller they belong to.
@MainActor
private enum EdgeRouter {
    static weak var shared: TrackpadEdges?
}

private func drainServices(_ iterator: io_iterator_t) {
    while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
}

/// IOKit calls this on the main queue when a multitouch device appears or goes away.
private let trackpadsChanged: IOServiceMatchingCallback = { _, iterator in
    drainServices(iterator)
    MainActor.assumeIsolated { EdgeRouter.shared?.scheduleRestart() }
}
