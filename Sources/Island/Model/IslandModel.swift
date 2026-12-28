import AppKit
import AVFoundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Size and corners of the island for one presentation.
struct IslandMetrics: Equatable {
    /// Full frame, including the curved "fillets" that flare into the bezel at the top.
    var size: CGSize
    /// Radius of those top fillets (curving outward, the opposite of a rounded corner).
    var earRadius: CGFloat
    var bottomRadius: CGFloat
    /// From the notch's centre to the island's (negative is left). Only an island beside a bubble is
    /// off-centre: it keeps its leading side and pulls the other back to the idle edge.
    var offsetX: CGFloat = 0

    var bodyWidth: CGFloat { size.width - 2 * earRadius }
    var area: CGFloat { size.width * size.height }
}

/// The island's state machine, modelled on the Mac Dynamic Island (MacBook Pro with PROLED XDR):
/// a black pill around the camera that shows compact Live Activities, short system pills,
/// alerts with actions, and opens into expanded activities or Spotlight-style search.
@MainActor
@Observable
final class IslandModel {
    /// Ongoing things that can live in the island.
    enum Activity: String, CaseIterable, Hashable {
        case timer, clockTimer, calendar, download, stopwatch, music

        /// Whether the island traces a progress bar along its lower edge for this activity.
        var tracesProgress: Bool {
            switch self {
            case .timer, .clockTimer, .download: true
            case .calendar, .stopwatch, .music: false
            }
        }

        /// What the Hide menu item calls it.
        var title: String {
            switch self {
            case .timer: "Timer"
            case .clockTimer: "Clock Timer"
            case .calendar: "Meeting"
            case .download: "Downloads"
            case .stopwatch: "Stopwatch"
            case .music: "Music"
            }
        }
    }

    /// What the open island shows.
    enum Panel: Hashable {
        case home
        case voice
        case activity(Activity)
        case search
        case shelf
        /// The trackpad's top-edge buttons, while a finger slides along that edge.
        case edgeButtons
    }

    enum Mode: Equatable {
        case idle
        case peek
        case compact(Activity)
        case pill(Pill)
        case alert(IslandAlert)
        case expanded(Panel)

        /// Identity for cross-fades: value changes (a volume level, a countdown) keep the key.
        var key: String {
            switch self {
            case .idle: "idle"
            case .peek: "peek"
            case .compact(let activity): "compact.\(activity.rawValue)"
            case .pill(let pill): "pill.\(pill.id)"
            case .alert(let alert): "alert.\(alert.id)"
            case .expanded(.activity(let activity)): "expanded.\(activity.rawValue)"
            case .expanded(.home): "expanded.home"
            case .expanded(.voice): "expanded.voice"
            case .expanded(.search): "expanded.search"
            case .expanded(.shelf): "expanded.shelf"
            case .expanded(.edgeButtons): "expanded.edgeButtons"
            }
        }

        var isExpanded: Bool {
            if case .expanded = self { return true }
            return false
        }

        var isCompact: Bool {
            if case .compact = self { return true }
            return false
        }
    }

    // MARK: State

    private(set) var geometry = NotchGeometry.fallback
    private(set) var hovering = false
    private(set) var panel: Panel?
    private(set) var pill: Pill?
    private(set) var alert: IslandAlert?
    private(set) var dropTargeted = false
    private(set) var isFileDragging = false
    /// False while there is no display to show the island on; it then ignores the pointer.
    private(set) var isPresented = true
    /// Set when the island opened because the pointer rested on it (not a click).
    private(set) var openedByHover = false
    private var musicLingering = false
    /// True while a menu the island opened (the audio output picker) is on screen. The pointer is
    /// then in the menu, outside the island, and the island must not close under it.
    @ObservationIgnored private(set) var holdingForMenu = false
    /// Activities the user swiped away or hid from the menu, each remembering which run was hidden.
    /// A hidden activity stays out of the island until that run ends: the next run, or opening it
    /// on purpose, is a different run.
    private(set) var hidden: [Activity: HiddenRun] = [:]

    /// What identifies a run of an activity: when the island first saw it, and (for timers, the
    /// stopwatch, clock timers and meetings, which can be replaced without ever being idle) which
    /// one it is.
    struct HiddenRun: Equatable {
        let stamp: Date
        let token: String
    }
    /// How the island follows the fingers (and a press) while it is being swiped or clicked.
    let swipeFeedback = SwipeFeedback()

    let prefs = Prefs.shared
    let nowPlaying = NowPlayingService()
    let timer = TimerService()
    let stopwatch = StopwatchService()
    let shelf = ShelfStore()
    let battery = BatteryService()
    let search = SearchService()
    let assistant = AssistantService()
    let voice = VoiceService()
    let history = ChatHistory()
    let usage = UsageStats()
    let clipboard = ClipboardHistory()
    let audioLevels = AudioLevelService()
    /// True from the voice shortcut until the answer has been read (or the user dismisses it).
    private(set) var voiceSession = false
    @ObservationIgnored private let speaker = AnswerSpeaker()
    @ObservationIgnored private var voiceEndTask: Task<Void, Never>?
    @ObservationIgnored var onVoiceSessionChange: ((Bool) -> Void)?
    let clock = ClockSyncService()
    let appleTimer = AppleTimerService()
    /// The latest timer started from Search or Home, so the panel it opens matches where it went.
    @ObservationIgnored private var timerStart: Task<Bool, Never>?
    /// Clock's timers before that one started, so its panel waits for the new one and not an older one.
    @ObservationIgnored private var clockIDsBeforeTimer: Set<String> = []
    let audioDevices = AudioDeviceService()
    let privacy = PrivacyService()
    let calendar = CalendarService()
    let downloads = DownloadsService()
    @ObservationIgnored let volume = VolumeService()
    @ObservationIgnored let brightness = BrightnessService()
    /// Hold a key and the trackpad's edges become volume, brightness, scrubbing, buttons and shapes.
    let edges = TrackpadEdges()
    @ObservationIgnored private let system = SystemEvents()

    /// Opens Island's window, on a page or where it was last.
    @ObservationIgnored var openWindow: ((AppPage?) -> Void)?
    func openSettings() { openWindow?(nil) }
    /// Called when the island needs (or no longer needs) keyboard focus, e.g. for search.
    @ObservationIgnored var onKeyboardFocusChange: ((Bool) -> Void)?
    /// Called after the island changes shape, so the window can re-check what's under a still pointer.
    @ObservationIgnored var onLayoutChange: (() -> Void)?

    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    @ObservationIgnored private var collapseTask: Task<Void, Never>?
    @ObservationIgnored private var pillTask: Task<Void, Never>?
    @ObservationIgnored private var alertTask: Task<Void, Never>?
    @ObservationIgnored private var lingerTask: Task<Void, Never>?
    @ObservationIgnored private var lowBatteryWarned: Set<Int> = []
    @ObservationIgnored private var searchEndTask: Task<Void, Never>?
    /// When each running activity started or was last opened; drives which one leads.
    @ObservationIgnored private var activitySince: [Activity: Date] = [:]
    @ObservationIgnored private var lastConnected: (uid: String, at: Date)?

    // MARK: Lifecycle

    func start() {
        nowPlaying.onPlayingChange = { [weak self] playing in self?.playbackChanged(playing) }
        timer.onFinish = { [weak self] in self?.timerFinished() }
        battery.onChange = { [weak self] old, new in self?.batteryChanged(from: old, to: new) }
        volume.onChange = { [weak self] level, muted in self?.volumeChanged(level: level, muted: muted) }
        brightness.onChange = { [weak self] level in self?.brightnessChanged(level) }
        system.onLowPowerChange = { [weak self] on in self?.lowPowerChanged(on) }
        search.onFinished = { [weak self] in self?.collapse() }
        search.onAction = { [weak self] action in self?.perform(action) }
        search.onAsk = { [weak self] question in self?.assistant.ask(question) }
        search.onUsed = { [weak self] result in self?.usage.record(result) }
        search.clipboard = clipboard
        usage.start()
        appleTimer.isWanted = { [weak self] in self?.prefs.appleTimers == true && self?.prefs.clockMirror == true }
        appleTimer.refresh()
        search.assistantAvailable = { [weak self] in
            guard let self else { return false }
            return self.prefs.assistant && self.assistant.isAvailable
        }
        assistant.actions = AssistantActions(
            startTimer: { [weak self] seconds in await self?.startTimer(seconds: seconds) ?? false },
            openApp: { [weak self] name in self?.search.openApp(named: name) ?? false },
            playMusic: { query in await MusicControl.play(query) },
            playback: { [weak self] action in self?.controlPlayback(action) ?? "Playback controls aren't available." },
            setVolume: { percent in await MusicControl.setVolume(percent) },
            runShortcut: { [weak self] name in self?.search.runShortcut(named: name) ?? "Shortcuts aren't available." },
            addReminder: { text in
                guard case .script(let source) = AppActions.reminder(text).target,
                      await MusicControl.osascript(source) != nil else { return "Couldn't add that reminder." }
                return "Added “\(text)” to Reminders."
            })
        assistant.onComplete = { [weak self] answer in self?.answerFinished(answer) }
        // Voice mode reads each sentence as soon as it is written, as Siri does.
        assistant.onPartial = { [weak self] answer in
            guard let self, self.voiceSession, self.prefs.speakAnswers else { return }
            self.speaker.stream(answer)
        }
        voice.onHeard = { [weak self] question in self?.assistant.ask(question) }
        voice.onNoSpeech = { [weak self] in self?.scheduleVoiceEnd(after: 0.4) }
        // A failure stays readable for a few seconds, then voice mode closes.
        voice.onFailed = { [weak self] in if self?.voiceSession == true { self?.scheduleVoiceEnd(after: 6) } }
        assistant.onFailed = { [weak self] in if self?.voiceSession == true { self?.scheduleVoiceEnd(after: 6) } }
        clock.onFinished = { [weak self] timer in self?.clockTimerFinished(timer) }
        audioDevices.onEvent = { [weak self] event in self?.audioEvent(event) }
        privacy.onChange = { [weak self] kind, on in self?.privacyChanged(kind, on) }
        calendar.onStartingSoon = { [weak self] event in self?.meetingStarting(event) }
        downloads.onFinished = { [weak self] url in self?.downloadFinished(url) }

        edges.attach(self)
        battery.start()
        volume.start()
        brightness.start()
        system.start()
        audioDevices.start()
        privacy.start()
        applyPrefs()
    }

    func stop() {
        nowPlaying.stop()
        edges.stop()
        brightness.stop()
    }

    func applyPrefs() {
        nowPlaying.setEnabled(prefs.nowPlaying)
        brightness.setKeyLogEnabled(prefs.brightness)
        clock.setEnabled(prefs.clockMirror)
        calendar.setEnabled(prefs.calendar)
        downloads.setEnabled(prefs.downloads)
        updateAudioLevels()
        search.includeFiles = prefs.searchFiles
        search.includeShortcuts = prefs.searchShortcuts
        search.includeWeb = prefs.searchWeb
        search.webEngine = SearchService.WebEngine(rawValue: prefs.webSearchEngine) ?? .google
        assistant.toolsEnabled = prefs.assistantTools
        usage.learnsFromLaunches = prefs.learnFromAppLaunches
        clipboard.setEnabled(prefs.clipboardHistory)
        edges.update(enabled: prefs.trackpadEdges, key: prefs.edgeKeyChoice)
    }

    /// Listen to the music only while it plays and the visuals can use it.
    private func updateAudioLevels() {
        audioLevels.setActive(prefs.nowPlaying && prefs.musicReactive && nowPlaying.isPlaying)
    }

    /// Returns false when there is no display to show the island on.
    func updateGeometry() -> Bool {
        guard let resolved = NotchGeometry.resolve(allowWithoutNotch: prefs.showWithoutNotch) else {
            if isPresented {
                isPresented = false
                hovering = false
                hoverTask?.cancel()
                collapse()
                clearPill()
            }
            return false
        }
        isPresented = true
        if resolved != geometry { geometry = resolved }
        return true
    }

    private func perform(_ action: SearchService.Action) {
        switch action {
        case .startTimer(let seconds):
            clockIDsBeforeTimer = Set(clock.timers.map(\.id))
            timerStart = Task { await startTimer(seconds: seconds) }
        case .startStopwatch:
            if !stopwatch.isActive {
                stopwatch.reset()
                stopwatch.start()
            } else if !stopwatch.isRunning {
                stopwatch.start()
            }
        case .openShelf:
            open(.shelf)
            return
        case .startVoice:
            toggleVoice()
            return
        case .enableClipboard:
            prefs.clipboardHistory = true
            clipboard.setEnabled(true)
            clipboard.requestAccess()   // macOS asks here, once, and lists Open Island under Paste from Other Apps
            search.refresh()
            return
        case .openSettings: openSettings()
        case .quit: NSApp.terminate(nil)
        case .openSearch:
            clearPill()
            open(.search)
        case .playPause: nowPlaying.togglePlayPause()
        case .nextTrack: nowPlaying.next()
        case .previousTrack: nowPlaying.previous()
        case .toggleMute: volume.toggleMute()
        }
    }

    // MARK: Timers

    /// Starts a countdown in Clock when the one-time shortcut is set up (so Clock and Siri list it and
    /// it rings with Clock's sound), otherwise as the island's own timer. True means it went to Clock.
    @discardableResult
    func startTimer(seconds: TimeInterval) async -> Bool {
        let began = Date()
        // Clock timers only count down in the island while the mirror is on, so without it keep the island's own.
        if prefs.appleTimers, prefs.clockMirror, await appleTimer.start(seconds: seconds) {
            clock.refresh()
            return true
        }
        // The island's own timer, less any real time spent trying Clock first.
        let spent = Date().timeIntervalSince(began)
        timer.start(seconds: spent > 0.5 ? max(1, seconds - spent) : seconds)
        return false
    }

    /// Opens the panel of the timer just started: Clock's once it has saved its timer, else the island's.
    private func openStartedTimer() {
        let start = timerStart
        let before = clockIDsBeforeTimer
        Task {
            guard await start?.value ?? false else {
                open(.activity(.timer))
                return
            }
            // Clock saves the new timer a moment after the shortcut returns.
            for _ in 0..<20 {
                clock.refresh()
                if clock.timers.contains(where: { !before.contains($0.id) }) { break }
                try? await Task.sleep(for: .milliseconds(150))
            }
            if clock.primary != nil { open(.activity(.clockTimer)) }
        }
    }

    // MARK: Home

    /// Four things for Home: what you use most around this time of day, then sensible starters.
    var homeTiles: [SearchService.Result] {
        var tiles = usage.suggestions(limit: 4)
        let shelfTile = SearchService.Result(id: "a:shelf", section: .actions, title: "Open the Shelf", subtitle: "Open Island",
                                             icon: .symbol("tray.full.fill", .accent), target: .action(.openShelf))
        // Files waiting on the Shelf earn a tile; an empty Shelf only appears if you use it.
        if !shelf.items.isEmpty, !tiles.contains(where: { $0.id == shelfTile.id }) {
            tiles = [shelfTile] + tiles.prefix(3)
        }
        var starters: [SearchService.Result] = [
            .init(id: "a:timer:600", section: .actions, title: "Start a 10 minutes timer", subtitle: "Timer",
                  icon: .symbol("timer", .timer), target: .action(.startTimer(600))),
            .init(id: "a:stopwatch", section: .actions, title: "Start the stopwatch", subtitle: "Stopwatch",
                  icon: .symbol("stopwatch.fill", .timer), target: .action(.startStopwatch)),
        ]
        if assistant.isAvailable, prefs.voiceHotKey {
            starters.insert(.init(id: "a:voice", section: .actions, title: "Talk to Apple Intelligence", subtitle: "⌥ ⇧ Space",
                                  icon: .symbol("waveform", .indigo), target: .action(.startVoice)), at: 0)
        }
        let notes = URL(fileURLWithPath: "/System/Applications/Notes.app")
        starters.append(.init(id: "app:" + notes.path, section: .apps, title: "Notes", subtitle: "Application",
                              icon: .file(notes), target: .app(notes)))
        for starter in starters where tiles.count < 4 && !tiles.contains(where: { $0.id == starter.id }) {
            tiles.append(starter)
        }
        return tiles
    }

    func runTile(_ result: SearchService.Result) {
        search.activate(result)
        switch result.target {
        case .action(.startTimer): openStartedTimer()
        case .action(.startStopwatch): open(.activity(.stopwatch))
        default: break
        }
    }

    // MARK: Activities

    var musicVisible: Bool {
        prefs.nowPlaying && nowPlaying.track != nil && (nowPlaying.isPlaying || musicLingering)
    }

    /// The glow behind the island: a vivid colour from the art.
    var musicTint: Color {
        Color(nsColor: prefs.artworkTint ? nowPlaying.accent : .white)
    }

    /// The waveform, bar by bar: muted colours from the art, as Apple's are (white without album colours).
    var musicBarColors: [Color] {
        (prefs.artworkTint ? nowPlaying.waveColors : NowPlayingService.plainWave).map { Color(nsColor: $0) }
    }

    func isActive(_ activity: Activity) -> Bool {
        switch activity {
        case .timer: timer.isActive
        case .stopwatch: stopwatch.isActive
        case .music: musicVisible
        case .clockTimer: prefs.clockMirror && clock.primary != nil
        case .calendar: prefs.calendar && calendar.live != nil
        case .download: prefs.downloads && !downloads.active.isEmpty
        }
    }

    /// Running activities, most recent first: the one started (or opened) last takes the island,
    /// the rest step aside into bubbles, as HyperOS, OPPO and Huawei islands do.
    var activeActivities: [Activity] {
        let active = Activity.allCases.filter(isActive)
        let now = Date()
        for activity in active where activitySince[activity] == nil { activitySince[activity] = now }
        for activity in Array(activitySince.keys) where !active.contains(activity) { activitySince[activity] = nil }
        return active.enumerated()
            .sorted { lhs, rhs in
                let a = activitySince[lhs.element] ?? .distantPast
                let b = activitySince[rhs.element] ?? .distantPast
                return a != b ? a > b : lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// Running activities the user hasn't hidden: the ones the island shows while it is closed.
    var shownActivities: [Activity] {
        activeActivities.filter { !isHidden($0) }
    }

    func isHidden(_ activity: Activity) -> Bool {
        guard let run = hidden[activity] else { return false }
        return activitySince[activity] == run.stamp && runToken(activity) == run.token
    }

    var hasHiddenActivities: Bool {
        activeActivities.contains { isHidden($0) }
    }

    /// Which timer, stopwatch run, clock timer or meeting this is right now.
    private func runToken(_ activity: Activity) -> String {
        switch activity {
        case .timer: "timer \(timer.runID)"
        case .stopwatch: "stopwatch \(stopwatch.runID)"
        case .clockTimer: "clock \(clock.primary?.id ?? "")"
        case .calendar: "meeting \(calendar.live?.id ?? "")"
        case .music, .download: ""
        }
    }

    /// Swiping an activity sideways, or Control-click > Hide, as on Apple's Mac island: it leaves
    /// the island (the next one takes over) until it ends.
    func hide(_ activity: Activity) {
        guard isActive(activity) else { return }
        // Hiding the activity that is open closes it first (closing an activity you opened brings
        // it back, so this has to come before the hide).
        if panel == .activity(activity) { collapse() }
        _ = activeActivities   // makes sure the activity has its run stamp
        guard let stamp = activitySince[activity] else { return }
        hidden[activity] = HiddenRun(stamp: stamp, token: runToken(activity))
        // Runs that have ended can never match again.
        hidden = hidden.filter { activitySince[$0.key] == $0.value.stamp }
    }

    func showHiddenActivities() {
        hidden = [:]
    }

    private func unhide(_ activity: Activity) {
        hidden[activity] = nil
    }

    var mode: Mode {
        if let panel { return .expanded(panel) }
        if let alert { return .alert(alert) }
        if let pill { return .pill(pill) }
        if let first = shownActivities.first { return .compact(first) }
        return hovering ? .peek : .idle
    }

    /// Other running activities, shown as up to two detached circles next to the island
    /// (Apple's minimal presentation; HyperOS shows up to three islands at once).
    func minimalActivities(for mode: Mode) -> [Activity] {
        guard prefs.showActivityBubbles else { return [] }
        return switch mode {
        case .compact(let primary): Array(shownActivities.filter { $0 != primary }.prefix(2))
        case .pill: Array(shownActivities.prefix(2))
        default: []
        }
    }

    // MARK: Geometry

    /// The resting island is exactly as tall as the hardware notch and 10 pt wider each side, so it
    /// reads as the notch itself stretching sideways.
    var collapsedHeight: CGFloat { geometry.notchSize.height }
    /// Open panels keep a 4 pt band below the notch, so their content clears its bottom edge.
    var baseHeight: CGFloat { geometry.notchSize.height + 4 }
    /// A compact island that traces progress (a timer, a download) stands the same 4 pt below the
    /// notch. The bar runs along the island's lower edge, and at exactly the notch's height it
    /// landed on the notch's own edge and glitched. Everything else stays as tall as the notch.
    func compactHeight(for activity: Activity) -> CGFloat {
        activity.tracesProgress ? baseHeight : collapsedHeight
    }
    /// Detached bubbles float in the menu bar, `Layout.bubbleClearance` clear of the screen's top edge
    /// (Apple's are as tall as the island, which here would touch the edge).
    var bubbleDiameter: CGFloat { max(20, collapsedHeight - 2 * Layout.bubbleClearance) }
    /// The camera and microphone circles keep their own, smaller size: they are indicators, not
    /// activities (the iPhone's are smaller than its bubbles too).
    var privacyBubbleDiameter: CGFloat { max(20, collapsedHeight - 8) }
    let bubbleGap = Layout.bubbleGap

    /// Half the width a bubble measures its gap from: the body's side beside a collapsed island (the
    /// small top fillets don't crowd a bubble that floats below the edge), the fillet's tip beside an
    /// open one.
    private func bubbleAnchor(_ m: IslandMetrics) -> CGFloat {
        (m.earRadius > Layout.collapsedEar ? m.size.width : m.bodyWidth) / 2
    }

    /// Bubble i's centre from the notch's centre: right of the island (0) or left of it (1).
    func bubbleCenterX(_ index: Int, metrics m: IslandMetrics) -> CGFloat {
        let distance = bubbleAnchor(m) + bubbleGap + bubbleDiameter / 2
        return m.offsetX + (index == 0 ? distance : -distance)
    }

    /// Bubbles share the island's own centre line, as on the iPhone: lower beside a compact island
    /// that stands taller to trace its progress.
    func bubbleCenterY(for mode: Mode) -> CGFloat {
        if case .compact(let activity) = mode { return compactHeight(for: activity) / 2 }
        return collapsedHeight / 2
    }

    /// Whether the camera and microphone circles show beside the island. The island's own listening
    /// isn't news (macOS shows its own indicator), so not during a voice session.
    func privacyBubblesShown(for mode: Mode) -> Bool {
        prefs.privacyDots && (privacy.cameraInUse || privacy.microphoneInUse) && mode != .expanded(.search) && !voiceSession
    }

    /// The centre of the camera and microphone circles, taken together: right of the island, after
    /// the activity bubble on that side.
    func privacyBubblesCenterX(count: Int, mode: Mode, metrics m: IslandMetrics) -> CGFloat {
        let activity = minimalActivities(for: mode).isEmpty ? 0 : bubbleDiameter + bubbleGap
        let start = m.offsetX + bubbleAnchor(m) + bubbleGap + activity
        return start + privacyBubblesWidth(count: count) / 2
    }

    /// The camera and microphone circles side by side, `bubbleGap` apart.
    func privacyBubblesWidth(count: Int) -> CGFloat {
        CGFloat(count) * privacyBubbleDiameter + CGFloat(max(0, count - 1)) * bubbleGap
    }

    /// The iPhone's two at once: while another activity shows as a bubble, the compact island keeps
    /// only its leading side (music its art, a timer its dial) and its other side returns to the idle
    /// edge. Camera and microphone circles are indicators and leave the island as it is.
    func dropsTrailing(_ mode: Mode) -> Bool {
        guard mode.isCompact else { return false }
        return !minimalActivities(for: mode).isEmpty
    }

    /// The leading side of an island that dropped its trailing one: its glyph concentric with the end,
    /// then a clear gap from the notch. Music keeps its own wing, so its left edge holds still as the
    /// bubble arrives, as the iPhone's does. Whole points, so the off-centre edges stay on pixels.
    func attachedWing(for activity: Activity) -> CGFloat {
        let base = (Layout.capInset(height: compactHeight(for: activity)) + Layout.compactGlyph + Space.xxs
            + Layout.notchMargin).rounded(.up)
        return activity == .music ? max(base, wing(for: .music)) : base
    }

    /// Room between the island and the search results panel.
    let searchPanelGap: CGFloat = Space.s
    var searchPanelHeight: CGFloat {
        guard assistant.isActive else { return search.panelHeight }
        // Grow with the answer, roughly 62 characters a line.
        let lines = max(2, assistant.answer.count / 62 + assistant.answer.filter { $0 == "\n" }.count + 1)
        return min(340, 120 + CGFloat(lines) * 18)
    }

    func wing(for activity: Activity) -> CGFloat {
        switch activity {
        // Art 10 pt from the end and from the notch, as the iPhone's sits on the idle outline.
        case .music: Layout.collapsedInset + Layout.compactArt + Layout.notchMargin
        case .timer: timeWing(longest: max(timer.total, timer.remaining(at: .now)))
        case .clockTimer: timeWing(longest: clock.primary.map { max($0.duration, $0.remaining(at: .now)) } ?? 0)
        case .stopwatch: Self.labelWing(StopwatchService.format(stopwatch.elapsed(at: .now)), size: 15, floor: 66)
        case .calendar: Self.labelWing(calendar.live.map { CalendarText.relative($0, now: calendar.now) } ?? "", size: 14, floor: 70)
        case .download: 58
        }
    }

    /// A wing wide enough for its text, measured in the island's own type, with the text margin
    /// on the outside and a clear gap from the notch on the inside.
    private static func labelWing(_ text: String, size: CGFloat, floor: CGFloat) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        return max(floor, Layout.collapsedInset + width + Layout.notchMargin)
    }

    /// A timer's compact wing, sized from the run's whole length: with tabular digits that is the
    /// widest the countdown gets, so the island keeps its width as it counts down. The other side
    /// holds the dial, concentric with the end.
    private func timeWing(longest: TimeInterval) -> CGFloat {
        let digits = Self.textWidth(TimerService.format(longest), Self.timeCompactFont)
        let dial = Layout.capInset(height: baseHeight) + Layout.compactGlyph + Layout.notchMargin
        return max(dial, Layout.timerCompactInset + digits + Layout.notchMargin)
    }

    /// The open timer's capsule: its two buttons in the left wing, its countdown right of the notch.
    /// The name beside the countdown tucks under the notch, below the camera, as Apple's sits under
    /// the iPhone's; a long one may reach to `Space.l` inside the notch's far edge before the island
    /// widens for it. Sized from the run's length, like the compact wing.
    private func timerCapsuleWidth(longest: TimeInterval, title: String) -> CGFloat {
        let notch = geometry.notchSize.width
        let buttons = Layout.openInset + 2 * Layout.timerButton + Space.s + Space.xs
        let digits = Self.textWidth(TimerService.format(longest), Self.timeLargeFont)
        let label = min(Layout.timerLabelMax, Self.textWidth(title, Self.timeLabelFont))
        let countdown = Space.xs + digits + Layout.timerDigitsInset
        return notch + 2 * max(buttons, countdown, countdown + Space.xs + label + Space.l - notch)
    }

    /// Apple's finished-timer alert: the title in the left wing, round buttons in the right one.
    private func capsuleAlertWidth(_ alert: IslandAlert) -> CGFloat {
        let title = min(220, Self.textWidth(alert.title, Self.alertTitleFont))
        let count = CGFloat([alert.primary, alert.secondary].compactMap { $0 }.count)
        let buttons = Space.xs + count * Layout.timerButton + max(0, count - 1) * Space.s + Layout.openInset
        return geometry.notchSize.width + 2 * max(Layout.timerTextInset + title + Space.xs, buttons)
    }

    // The timer type (Typo.timeCompact, timeLarge, timeLabel, alertTitleLarge), for measuring.
    private static let timeCompactFont = NSFont.monospacedDigitSystemFont(ofSize: 15.5, weight: .medium)
    private static let timeLargeFont = NSFont.monospacedDigitSystemFont(ofSize: 42, weight: .light)
    private static let timeLabelFont = NSFont.systemFont(ofSize: 15.5, weight: .medium)
    private static let alertTitleFont = NSFont.systemFont(ofSize: 27, weight: .medium)
    private static let pillTitleFont = NSFont.systemFont(ofSize: 13.5, weight: .regular)   // Typo.pillTitle

    private static func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Wide pills grow to fit their label (device names can be long), within reason.
    func wing(for pill: Pill) -> CGFloat {
        if pill.id == "volume" || pill.id == "brightness" { return 128 }   // room for the slider
        if case .battery = pill.accessory {
            // Apple's charging pill: one width whatever the percent, wider only for a long title.
            let title = pill.title.map { Self.textWidth($0, Self.pillTitleFont) } ?? 0
            return max(Layout.batteryPillWing, Layout.pillTextInset + title + Layout.notchMargin)
        }
        guard let title = pill.title else { return 60 }
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let text = (title as NSString).size(withAttributes: [.font: font]).width
        return min(max(128, Space.m + 24 + Space.s + text + Space.m), 210)
    }

    /// Close to Siri AI's 420 pt chat width, with room for the band either side of the camera.
    let voicePanelWidth: CGFloat = 460

    /// The voice panel fits what was said, then the answer, measured in the panel's own type.
    private var voiceContentHeight: CGFloat {
        let width = voicePanelWidth - 2 * Layout.openInset
        let text: CGFloat
        switch voice.phase {
        case .listening where voice.transcript.isEmpty && voice.isFollowUp && !assistant.answer.isEmpty:
            text = 15 + Space.xs + Self.textHeight(assistant.answer, size: 13, weight: .regular, width: width, lineSpacing: 3)
        case .listening:
            text = Self.textHeight(voice.transcript.isEmpty ? "Ask anything…" : voice.transcript, size: 17, weight: .bold, width: width)
        case .failed(let reason):
            text = Self.textHeight(reason, size: 13, weight: .regular, width: width)
        case .idle, .finished:
            let answer: CGFloat = switch assistant.state {
            case .failed(let reason): Self.textHeight(reason, size: 13, weight: .regular, width: width)
            case .idle: 20
            case .thinking where assistant.answer.isEmpty: 20
            default: Self.textHeight(assistant.answer, size: 13.5, weight: .regular, width: width, lineSpacing: 3)
            }
            text = 15 + Space.xs + answer   // the question on one line above it
        }
        return min(320, Space.xs + text + Layout.openInset + 2)
    }

    private static func textHeight(_ text: String, size: CGFloat, weight: NSFont.Weight, width: CGFloat, lineSpacing: CGFloat = 0) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        let bounds = (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                     options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                     attributes: [.font: font, .paragraphStyle: style])
        return ceil(bounds.height)
    }

    func contentHeight(for panel: Panel) -> CGFloat {
        switch panel {
        case .activity(.music): Layout.nowPlayingHeight - baseHeight
        case .activity(.calendar): 132
        case .activity(.download): CGFloat(12 + 36 * min(3, max(1, downloads.active.count)))
        case .activity: 100
        case .home: 122
        case .voice: voiceContentHeight
        case .search: 52
        case .shelf: 120
        case .edgeButtons: 56 + Space.xs + Layout.openInset
        }
    }

    func metrics(for mode: Mode) -> IslandMetrics {
        let w = geometry.notchSize.width
        let h = baseHeight
        let rest = collapsedHeight
        // Flush with the top of the screen (square top corners melt into the bezel), rounded below.
        // Collapsed states always clear the notch by `Layout.notchMargin` on each side.
        let margin = Layout.notchMargin
        switch mode {
        case .idle:
            return collapsed(width: w + 2 * margin, height: rest)
        case .peek:
            return collapsed(width: w + 2 * margin + 16, height: rest + 3)
        case .compact(let activity):
            let height = compactHeight(for: activity)
            guard dropsTrailing(mode) else {
                return collapsed(width: w + 2 * max(margin, wing(for: activity)), height: height)
            }
            // Beside a bubble: the leading side only, the other back at the idle edge, so the island
            // sits off-centre and shrinks from the bubble's side alone.
            let leading = max(margin, attachedWing(for: activity))
            var m = collapsed(width: w + leading + margin, height: height)
            m.offsetX = (margin - leading) / 2
            return m
        case .pill(let pill):
            return collapsed(width: w + 2 * max(margin, wing(for: pill)), height: rest)
        case .alert(let alert) where alert.style == .capsule:
            return timerCapsule(width: capsuleAlertWidth(alert))
        case .alert:
            return open(width: max(w + 230, 412), height: h + 96)
        case .expanded(.search):
            return open(width: 600, height: h + contentHeight(for: .search))
        case .expanded(.voice):
            return open(width: voicePanelWidth, height: h + contentHeight(for: .voice))
        case .expanded(.shelf):
            return open(width: 520, height: h + contentHeight(for: .shelf))
        case .expanded(.activity(.music)):
            // Apple's boxier Now Playing, narrower and taller than the other activities.
            return open(width: Layout.nowPlayingWidth(notch: w), height: h + contentHeight(for: .activity(.music)),
                        radius: Layout.nowPlayingRadius)
        case .expanded(.activity(.timer)):
            // Apple's one-row timer: no band, just a capsule hung from the top edge.
            return timerCapsule(width: timerCapsuleWidth(longest: max(timer.total, timer.remaining(at: .now)), title: "Timer"))
        case .expanded(.activity(.clockTimer)):
            let clockTimer = clock.primary
            return timerCapsule(width: timerCapsuleWidth(longest: clockTimer.map { max($0.duration, $0.remaining(at: .now)) } ?? 0,
                                                         title: clockTimer?.islandTitle ?? "Timer"))
        case .expanded(let panel):
            return open(width: 452, height: h + contentHeight(for: panel))
        }
    }

    /// An open timer or its finished alert: flat on top like every open state, its bottom corners
    /// the semicircle ends of Apple's capsule.
    private func timerCapsule(width: CGFloat) -> IslandMetrics {
        open(width: width, height: Layout.timerCapsuleHeight, radius: Layout.timerCapsuleHeight / 2)
    }

    /// `width` is the body; the fillets are added outside it, so the body alone covers the notch.
    private func collapsed(width: CGFloat, height: CGFloat) -> IslandMetrics {
        let ear = Layout.collapsedEar
        return IslandMetrics(size: CGSize(width: width + 2 * ear, height: height), earRadius: ear, bottomRadius: height / 2)
    }

    private func open(width: CGFloat, height: CGFloat, radius: CGFloat = Layout.openRadius) -> IslandMetrics {
        let ear = Layout.openEar
        return IslandMetrics(size: CGSize(width: width + 2 * ear, height: height), earRadius: ear, bottomRadius: radius)
    }

    // MARK: Hit testing (screen coordinates)

    /// Where clicks go to the island: exactly what is drawn.
    func contains(_ point: NSPoint) -> Bool {
        guard isPresented else { return false }
        // The island itself: its real outline, not its bounding box, so the strips beside its
        // rounded sides click through to whatever is underneath.
        let m = metrics(for: mode)
        let local = CGPoint(x: point.x - (geometry.centerX + m.offsetX - m.size.width / 2), y: max(0.5, geometry.screenTop - point.y))
        if IslandShape(earRadius: m.earRadius, bottomRadius: m.bottomRadius).path(in: CGRect(origin: .zero, size: m.size)).contains(local) {
            return true
        }
        return islandRects(forgiving: false).dropFirst().contains { $0.contains(point) }
    }

    /// Where the pointer counts as "on" the island for hover: a little more forgiving when open,
    /// so it doesn't snap shut as the pointer brushes the edge.
    func hoverContains(_ point: NSPoint) -> Bool {
        isPresented && islandRects(forgiving: true).contains { $0.contains(point) }
    }

    /// Just the island's own body (not its bubbles or the search results), for swipe gestures.
    func bodyContains(_ point: NSPoint) -> Bool {
        isPresented && islandRects(forgiving: false).first.map { $0.contains(point) } == true
    }

    /// The hardware notch itself, where there is nothing else to click.
    func notchContains(_ point: NSPoint) -> Bool {
        isPresented && geometry.hasNotch && geometry.notchRect.insetBy(dx: -4, dy: -1).contains(point)
    }

    private func islandRects(forgiving: Bool) -> [CGRect] {
        let mode = self.mode
        let m = metrics(for: mode)
        var main = CGRect(x: geometry.centerX + m.offsetX - m.size.width / 2, y: geometry.screenTop - m.size.height,
                          width: m.size.width, height: m.size.height)
        if forgiving {
            switch mode {
            case .expanded, .alert: main = main.insetBy(dx: -12, dy: -12)
            case .idle: main = main.insetBy(dx: -2, dy: -2)
            default: break
            }
        }
        // The pointer can't go above the screen, but include the top edge row.
        main.size.height += 1
        var rects = [main]
        if mode == .expanded(.search) {
            rects.append(CGRect(x: geometry.centerX - m.size.width / 2,
                                y: geometry.screenTop - m.size.height - searchPanelGap - searchPanelHeight,
                                width: m.size.width, height: searchPanelHeight + searchPanelGap))
        }
        let d = bubbleDiameter
        let centerY = bubbleCenterY(for: mode)
        for index in minimalActivities(for: mode).indices {
            let centerX = geometry.centerX + bubbleCenterX(index, metrics: m)
            rects.append(CGRect(x: centerX - d / 2, y: geometry.screenTop - centerY - d / 2, width: d, height: d))
        }
        return rects
    }

    /// Dragging a file into this strip (the menu bar either side of the notch) opens the shelf.
    /// It stays inside the menu bar so drops aimed at window title bars and tab strips are left alone.
    var dragActivationZone: CGRect {
        let n = geometry.notchRect
        return CGRect(x: n.minX - 30, y: n.minY - 2, width: n.width + 60, height: n.height + 3)
    }

    // MARK: Opening and closing

    /// Pointer entered or left the island. `buttonDown` is true while a mouse button is held,
    /// e.g. another app's drag passing by, which shouldn't open anything.
    func pointerMoved(inside: Bool, buttonDown: Bool = false) {
        guard inside != hovering else { return }
        hovering = inside
        if inside {
            collapseTask?.cancel()
            if !buttonDown { armHoverOpen() }
        } else {
            hoverTask?.cancel()
            if panel != nil, panel != .search, panel != .voice, !isFileDragging, !buttonDown, !holdingForMenu {
                scheduleCollapse(after: 0.35)
            }
        }
    }

    /// Resting the pointer on the island opens whatever it shows: the running activity, or Home.
    /// Pills that follow a finger on the trackpad: opening the island on hover would hide them mid-slide.
    private static let holdsHover: Set<String> = ["volume", "brightness", "edge.scrub", "edge.shape"]

    private func armHoverOpen() {
        guard prefs.openOnHover, hovering, panel == nil, alert == nil, !Self.holdsHover.contains(pill?.id ?? "") else { return }
        hoverTask?.cancel()
        let delay = max(0.05, prefs.hoverDelay)
        hoverTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.hovering, self.panel == nil, self.alert == nil,
                  !Self.holdsHover.contains(self.pill?.id ?? "") else { return }
            self.clearPill()
            self.open(self.defaultPanel, byHover: true)
        }
    }

    /// Two fingers have started a swipe on the island: a hover-open that is still pending would
    /// change what the swipe does half way, so it waits.
    func swipeBegan() {
        hoverTask?.cancel()
    }

    /// The swipe is over. If it did nothing, the pointer is still resting on the island, so hover-open
    /// starts waiting again.
    func swipeEnded(handled: Bool) {
        if !handled { armHoverOpen() }
    }

    /// What opening the island shows: the most important running activity, otherwise Home.
    var defaultPanel: Panel {
        shownActivities.first.map { .activity($0) } ?? .home
    }

    /// The pointer has rested on a hover-opened island without doing anything for a while.
    func pointerIdle() {
        guard openedByHover, panel != nil, panel != .search, !holdingForMenu else { return }
        collapse()
    }

    /// Click (or tap) on the island.
    func tapped() {
        switch mode {
        case .expanded:
            return
        case .alert:
            return   // alerts are answered with their buttons
        case .pill:
            clearPill()
            open(defaultPanel)
        case .compact(let activity):
            open(.activity(activity))
        case .idle, .peek:
            open(.home)
        }
    }

    func open(_ target: Panel, byHover: Bool = false) {
        guard isPresented else { return }
        collapseTask?.cancel()
        hoverTask?.cancel()
        let previous = panel
        // Leaving voice for another panel ends the conversation, glow and microphone with it.
        if previous == .voice, target != .voice, voiceSession { endVoiceSession() }
        openedByHover = byHover
        panel = target
        // Opening an activity on purpose makes it the one the island leads with afterwards.
        if case .activity(let activity) = target, !byHover { activitySince[activity] = Date() }
        if target == .search, previous != .search {
            searchEndTask?.cancel()
            search.begin()
            if prefs.assistant { assistant.prewarm() }
            onKeyboardFocusChange?(true)
        } else if previous == .search, target != .search {
            endSearchAfterAnimation()
            onKeyboardFocusChange?(false)
        }
        if previous == nil { haptic() }
        // Opened from a menu or shortcut with the pointer elsewhere: don't stay open forever.
        // The trackpad's buttons close when the finger lifts, however long it rests.
        if !hovering, !isFileDragging, target != .search, target != .voice, target != .edgeButtons { scheduleCollapse(after: 5) }
    }

    func collapse() {
        collapseTask?.cancel()
        if voiceSession { endVoiceSession() }
        guard panel != nil else { return }
        let hadSearch = panel == .search
        // Having looked at a hidden activity brings it back to the island.
        if case .activity(let activity) = panel { unhide(activity) }
        panel = nil
        openedByHover = false
        dropTargeted = false
        if hadSearch {
            endSearchAfterAnimation()
            onKeyboardFocusChange?(false)
        }
    }

    /// What a two-finger swipe does on the island as it is now, or nil when that direction does
    /// nothing (the island then only gives a little, resisting, as it is pulled).
    ///
    /// - closed with an activity: down opens it, sideways hides it
    /// - closed and idle: down opens Home, or Search if the setting says so
    /// - a short pill: down opens, sideways sends it away (not the volume bar, which is a slider)
    /// - open: up closes it, sideways moves between the running activities and Home
    func swipeAction(_ direction: SwipeDirection) -> SwipeAction? {
        let sideways = direction == .left || direction == .right
        switch mode {
        case .idle, .peek:
            return direction == .down ? (prefs.swipeDownOpensSearch ? .openSearch : .open) : nil
        case .compact(let activity):
            if direction == .down { return .open }
            return sideways ? .hide(activity) : nil
        case .pill(let pill):
            if direction == .down { return prefs.swipeDownOpensSearch && shownActivities.isEmpty ? .openSearch : .open }
            return sideways && pill.id != "volume" ? .dismissPill : nil
        case .alert:
            return nil   // alerts are answered with their buttons
        case .expanded(let panel):
            if direction == .up { return .close }
            guard sideways, pages.count > 1, pages.contains(panel) else { return nil }
            return .page(direction == .left ? 1 : -1)
        }
    }

    /// Two-finger swipe on the island. Returns whether it did something.
    @discardableResult
    func swiped(_ direction: SwipeDirection) -> Bool {
        guard let action = swipeAction(direction) else { return false }
        switch action {
        case .open:
            tapped()   // opening buzzes by itself
        case .openSearch:
            clearPill()
            open(.search)
        case .close:
            collapse()
            haptic()
        case .page(let step):
            let pages = self.pages
            guard let current = panel, let index = pages.firstIndex(of: current) else { return false }
            let next = pages[(index + step + pages.count) % pages.count]
            panel = next
            haptic()
        case .hide(let activity):
            hide(activity)
            haptic()
        case .dismissPill:
            clearPill()
            haptic()
        }
        return true
    }

    /// The panels a sideways swipe moves between: every running activity, then Home.
    var pages: [Panel] {
        activeActivities.map { .activity($0) } + [.home]
    }

    enum SwipeDirection { case up, down, left, right }

    enum SwipeAction: Equatable {
        case open, openSearch, close
        /// Move to the next (1) or previous (-1) page.
        case page(Int)
        case hide(Activity)
        case dismissPill
    }

    /// Keep the results on screen while they fade out, then clear them.
    private func endSearchAfterAnimation() {
        searchEndTask?.cancel()
        searchEndTask = Task { [weak self] in
            try? await Task.sleep(for: Motion.teardownDelay)
            guard let self, !Task.isCancelled, self.panel != .search else { return }
            self.search.end()
            self.assistant.reset()
        }
    }

    private func scheduleCollapse(after delay: TimeInterval) {
        collapseTask?.cancel()
        collapseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, !self.hovering, !self.isFileDragging, !self.holdingForMenu else { return }
            self.collapse()
        }
    }

    /// A menu from inside the island is about to track (it runs until the menu closes).
    func menuWillOpen() {
        holdingForMenu = true
        collapseTask?.cancel()
        hoverTask?.cancel()
    }

    /// The menu has closed: if the pointer is no longer on the island, it closes as after any exit.
    func menuDidClose() {
        holdingForMenu = false
        if !hovering, panel != nil, panel != .search, panel != .voice, !isFileDragging {
            scheduleCollapse(after: 0.35)
        }
    }

    /// At most one tap every 0.3 s, so a fast run of swipes or opens doesn't buzz like an alarm.
    @ObservationIgnored private var lastHaptic = Date.distantPast

    private func haptic() {
        guard prefs.haptics else { return }
        let now = Date()
        guard now.timeIntervalSince(lastHaptic) > 0.3 else { return }
        lastHaptic = now
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    // MARK: Voice assistant

    /// ⌥⇧Space: start listening; pressed again while listening, stop and answer; otherwise close.
    func toggleVoice() {
        if !voiceSession || panel != .voice {
            guard isPresented else { return }
            if voiceSession { endVoiceSession() }
            voiceEndTask?.cancel()
            speaker.stop()
            if prefs.speakAnswers { Task { await speaker.prepare() } }   // warms the Siri voice while you talk
            search.loadShortcutsIfNeeded()   // so "run my Morning shortcut" can find it
            assistant.reset()
            voiceSession = true
            onVoiceSessionChange?(true)
            open(.voice)
            Task { await voice.start() }
        } else if voice.phase == .listening {
            voice.finishListening()
        } else if case .failed = voice.phase {
            // "Press ⌥⇧Space and try again" means exactly that.
            voiceEndTask?.cancel()
            speaker.stop()
            assistant.reset()
            Task { await voice.start() }
        } else {
            collapse()
        }
    }

    private func answerFinished(_ answer: String) {
        if prefs.saveChats {
            history.add(question: assistant.question, answer: answer, source: voiceSession ? .voice : .search)
        }
        guard voiceSession else { return }
        voiceEndTask?.cancel()
        // Like Siri, keep the conversation going: once the answer has been read (or shown), listen
        // for a follow-up. The session remembers what was said, so "what about Mars?" works.
        if prefs.speakAnswers, !answer.isEmpty {
            speaker.onFinished = { [weak self] in self?.listenForFollowUp(after: 0.3) }
            speaker.finish(answer)
        } else {
            listenForFollowUp(after: 1.5)
        }
    }

    private func listenForFollowUp(after delay: Double) {
        voiceEndTask?.cancel()
        voiceEndTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.voiceSession else { return }
            await self.voice.start(followUp: true)
        }
    }

    private func scheduleVoiceEnd(after seconds: Double) {
        voiceEndTask?.cancel()
        voiceEndTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, self.voiceSession else { return }
            // Wait while the pointer rests on the island, then try again.
            if self.hovering { self.scheduleVoiceEnd(after: 1.5); return }
            self.collapse()
        }
    }

    private func endVoiceSession() {
        guard voiceSession else { return }
        voiceEndTask?.cancel()
        voice.stop()
        speaker.stop()
        assistant.reset()
        voiceSession = false
        onVoiceSessionChange?(false)
    }

    // MARK: Pills and alerts

    func show(_ value: Pill) {
        guard panel == nil else { return }
        pill = value
        pillTask?.cancel()
        let duration = value.duration
        pillTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            // The volume pill stays while the pointer is on it, so it can be dragged.
            while value.id == "volume", let self, self.hovering, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.4))
            }
            guard let self, !Task.isCancelled else { return }
            self.pill = nil
            self.armHoverOpen()   // the pointer may have been resting on the island meanwhile
        }
    }

    /// Before quitting: fold everything back into the notch.
    func prepareForExit() {
        if voiceSession { endVoiceSession() }
        collapse()
        clearPill()
        dismissAlert()
    }

    func clearPill() {
        pillTask?.cancel()
        pill = nil
    }

    func show(_ value: IslandAlert) {
        if panel != nil, panel != .search { collapse() }
        alert = value
        haptic()
        alertTask?.cancel()
        guard let duration = value.duration else { return }
        alertTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, !Task.isCancelled, self.alert?.id == value.id else { return }
            self.alert = nil
        }
    }

    func dismissAlert() {
        alertTask?.cancel()
        alert = nil
    }

    func perform(_ action: IslandAlert.Action) {
        dismissAlert()
        action.perform()
    }

    // MARK: File drag and drop

    func beginFileDrag() {
        guard !isFileDragging else { return }
        isFileDragging = true
        open(.shelf)
    }

    func endFileDrag() {
        guard isFileDragging else { return }
        isFileDragging = false
        dropTargeted = false
        if !hovering { scheduleCollapse(after: 0.8) }
    }

    func setDropTargeted(_ targeted: Bool) {
        dropTargeted = targeted
        if targeted, panel != .shelf { panel = .shelf }
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        for provider in files {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url else { return }
                Task { @MainActor in self?.shelf.add([url]) }
            }
        }
        panel = .shelf
        endFileDrag()
        return true
    }

    // MARK: Events from services

    /// The assistant's play / pause / next / previous.
    private func controlPlayback(_ action: String) -> String {
        let playing = nowPlaying.isPlaying
        switch action.lowercased() {
        case "pause":
            if playing { nowPlaying.togglePlayPause() }
            return "Paused."
        case "next":
            nowPlaying.next()
            return "Skipped to the next track."
        case "previous":
            nowPlaying.previous()
            return "Went back a track."
        default:
            if !playing { nowPlaying.togglePlayPause() }
            return "Playing."
        }
    }

    private func playbackChanged(_ playing: Bool) {
        updateAudioLevels()
        lingerTask?.cancel()
        if playing {
            musicLingering = false
        } else {
            // Keep the paused track around briefly, like the iPhone does.
            musicLingering = true
            lingerTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard let self, !Task.isCancelled else { return }
                self.musicLingering = false
            }
        }
    }

    private func timerFinished() {
        if !prefs.timerSound.isEmpty { NSSound(named: prefs.timerSound)?.play() }
        show(IslandAlert(
            id: "timer.done",
            glyph: .symbol("timer", tint: Palette.timer),
            title: "Timer",
            subtitle: "Time's up",
            primary: IslandAlert.Action(title: "Stop", role: .primary, symbol: "xmark") { [weak self] in self?.timer.acknowledge() },
            secondary: IslandAlert.Action(title: "Repeat", symbol: "arrow.clockwise", tint: Palette.timer,
                                          fill: Palette.timerFill) { [weak self] in self?.timer.restart() },
            duration: 60,
            style: .capsule,
            titleTint: Palette.timer))
    }

    private func clockTimerFinished(_ timer: ClockSyncService.ClockTimer) {
        // The Clock app plays its own alarm; the island just shows that it's done.
        show(Pill(id: "clock.done", glyph: .symbol("timer", tint: Palette.timer), title: timer.title,
                  accessory: .text("Done", tint: Palette.timer), duration: 5))
    }

    private func audioEvent(_ event: AudioDeviceService.Event) {
        if case .switched = event { audioLevels.restart() }
        guard prefs.audioDevices else { return }
        switch event {
        case .connected(let device):
            lastConnected = (device.uid, Date())
            show(Pill(id: "audio", glyph: .symbol(device.symbol, tint: .white), title: device.name,
                      accessory: .text("Connected", tint: Palette.textSecondary), duration: 3))
        case .switched(let device):
            // Connecting usually switches output too; one pill is enough.
            if let last = lastConnected, last.uid == device.uid, Date().timeIntervalSince(last.at) < 4 { return }
            show(Pill(id: "audio", glyph: .symbol(device.symbol, tint: .white), title: device.name,
                      accessory: .symbol("speaker.wave.2.fill", tint: Palette.textSecondary), duration: 2.5))
        }
    }

    private func privacyChanged(_ kind: PrivacyService.Kind, _ on: Bool) {
        guard prefs.privacyDots, on else { return }
        let camera = kind == .camera
        show(Pill(id: "privacy", glyph: .dot(camera ? Palette.camera : Palette.microphone),
                  title: camera ? "Camera" : "Microphone",
                  accessory: .symbol(camera ? "video.fill" : "mic.fill", tint: camera ? Palette.camera : Palette.microphone),
                  duration: 2.5))
    }

    private func meetingStarting(_ event: CalendarService.Event) {
        let time = event.start.formatted(date: .omitted, time: .shortened)
        let calendar = self.calendar
        show(IslandAlert(
            id: "meeting." + event.id,
            glyph: .symbol(event.joinURL == nil ? "calendar" : "video.fill", tint: event.color),
            title: event.title,
            subtitle: [time, event.location].compactMap { $0 }.joined(separator: " · "),
            primary: event.joinURL == nil
                ? IslandAlert.Action(title: "Open", role: .primary) { calendar.openCalendar() }
                : IslandAlert.Action(title: "Join", role: .primary) { calendar.join(event) },
            secondary: IslandAlert.Action(title: "Dismiss") {},
            duration: 90))
    }

    private func downloadFinished(_ url: URL) {
        show(Pill(id: "download", glyph: .file(url), title: url.lastPathComponent,
                  accessory: .symbol("checkmark.circle.fill", tint: Palette.success), duration: 3.5))
    }

    private func batteryChanged(from old: BatteryService.Snapshot?, to new: BatteryService.Snapshot) {
        guard prefs.battery, let old else { return }
        // Apple's colour rule: yellow in Low Power Mode, red at 20% or less even while charging,
        // green while charging, white otherwise.
        let tone = BatteryTone(percent: new.percent, charging: new.onAC, lowPower: battery.lowPowerMode)
        if new.onAC && !old.onAC {
            show(.battery("Charging", percent: new.percent, tone: tone, duration: 3))
        } else if !new.onAC && old.onAC {
            show(.battery("On Battery", percent: new.percent, tone: tone, duration: 2))
        }
        if new.onAC {
            lowBatteryWarned.removeAll()
            if new.isCharged && !old.isCharged && old.onAC {
                show(.battery("Charged", percent: 100,
                              tone: BatteryTone(percent: 100, charging: true, lowPower: battery.lowPowerMode), duration: 3))
            }
        } else if panel == nil,
                  let threshold = [5, 10, 20].first(where: { new.percent <= $0 && !lowBatteryWarned.contains($0) }) {
            // Level-triggered, and only marked as warned once actually shown.
            lowBatteryWarned.formUnion([5, 10, 20].filter { $0 >= threshold })
            show(.battery("Low Battery", percent: new.percent, tone: tone, duration: 4))
        }
    }

    private func volumeChanged(level: Float, muted: Bool) {
        guard prefs.volume, panel == nil else { return }
        show(Pill(id: "volume",
                  glyph: .symbol(muted ? "speaker.slash.fill" : "speaker.wave.3.fill", tint: .white),
                  title: nil, accessory: .level(muted ? 0 : Double(level), tint: .white), duration: 1.6))
    }

    /// The brightness keys (not macOS's own changes; BrightnessService tells them apart).
    private func brightnessChanged(_ level: Float) {
        guard prefs.brightness, panel == nil else { return }
        showBrightnessLevel(level)
    }

    // MARK: Trackpad edges

    /// The volume bar, whether or not volume changes show it by themselves.
    func showVolumeLevel(_ level: Float, muted: Bool) {
        show(Pill(id: "volume",
                  glyph: .symbol(muted ? "speaker.slash.fill" : "speaker.wave.3.fill", tint: .white),
                  title: nil, accessory: .level(muted ? 0 : Double(level), tint: .white), duration: 1.6))
    }

    func showBrightnessLevel(_ level: Float) {
        show(Pill(id: "brightness", glyph: .symbol(level < 0.35 ? "sun.min.fill" : "sun.max.fill", tint: .white),
                  title: nil, accessory: .level(Double(level), tint: .white), duration: 1.6))
    }

    func showEdgePill(_ value: Pill) { show(value) }

    /// Takes down a pill the edges put up, if it is still the one showing.
    func clearEdgePill(_ id: String) {
        if pill?.id == id { clearPill() }
    }

    func openEdgeButtons() {
        clearPill()
        open(.edgeButtons)
    }

    /// Runs an edge button or a shape's action, as Home runs its tiles.
    func runEdgeAction(_ result: SearchService.Result) {
        search.activate(result)
        switch result.target {
        case .action(.startTimer): openStartedTimer()
        case .action(.startStopwatch): open(.activity(.stopwatch))
        default: break
        }
    }

    @ObservationIgnored private var lastEdgeHaptic = Date.distantPast

    /// Detents and confirmations under the finger. Not throttled like the island's own taps, so a
    /// slider can tick at every step, but never faster than the trackpad can play them.
    func edgeHaptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        guard prefs.haptics else { return }
        let now = Date()
        guard now.timeIntervalSince(lastEdgeHaptic) > 0.03 else { return }
        lastEdgeHaptic = now
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    /// The unlock pill. AppDelegate shows it once the island has faded back in after unlocking.
    func unlocked() {
        guard prefs.unlock, panel == nil else { return }
        show(Pill(id: "unlock", glyph: .symbol("lock.open.fill", tint: .white), title: nil, accessory: .none, duration: 1.6))
    }

    /// Low Power Mode turning on shows the battery in yellow under "Low Power"; turning off shows it
    /// back in its usual colour with "Off" in place of the percent, so both fit the one battery-pill
    /// width ("Low Power Off" would widen it). A Mac with no battery gets the words alone.
    private func lowPowerChanged(_ on: Bool) {
        battery.lowPowerMode = on
        guard prefs.battery else { return }
        guard let snapshot = battery.snapshot else {
            let tint = on ? BatteryTone.lowPower.text : Palette.textPrimary
            show(Pill(id: "lowpower", glyph: .symbol("battery.75percent", tint: tint), title: "Low Power",
                      accessory: .text(on ? "On" : "Off", tint: tint), duration: 2.5))
            return
        }
        show(.battery("Low Power", id: "lowpower", percent: snapshot.percent,
                      tone: BatteryTone(percent: snapshot.percent, charging: snapshot.onAC, lowPower: on),
                      label: on ? nil : "Off"))
    }
}

#if DEBUG
extension IslandModel {
    /// Puts the model into a fixed state for `Island --snapshots` (debug builds only).
    func debugStage(geometry: NotchGeometry, panel: Panel? = nil, pill: Pill? = nil, alert: IslandAlert? = nil,
                    hovering: Bool = false, dropTargeted: Bool = false) {
        self.geometry = geometry
        self.panel = panel
        self.pill = pill
        self.alert = alert
        self.hovering = hovering
        self.dropTargeted = dropTargeted
    }

    func debugVoice(_ on: Bool) {
        voiceSession = on
    }

    /// Orders the running activities as listed: the first takes the island, the next become its
    /// bubbles. Call it once they are running.
    func debugOrder(_ order: [Activity]) {
        _ = activeActivities
        let now = Date()
        for (index, activity) in order.enumerated() { activitySince[activity] = now.addingTimeInterval(-Double(index)) }
    }
}
#endif
