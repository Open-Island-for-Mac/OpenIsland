import SwiftUI
import UniformTypeIdentifiers

/// The open island. The strip beside the camera carries a label and status (the expanded
/// Live Activity's leading and trailing regions); content sits below with concentric margins.
struct ExpandedView: View {
    let model: IslandModel
    let panel: IslandModel.Panel
    let morph: Namespace.ID

    var body: some View {
        Group {
            switch panel {
            case .activity(.music):
                // Apple's Now Playing has no band: the art sits beside the camera, the waveform on
                // the title's line.
                NowPlayingPanel(model: model, morph: morph)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Apple's timers have no band either: one row, buttons left of the camera, time right of it.
            case .activity(.timer):
                TimerPanel(timer: model.timer)
            case .activity(.clockTimer):
                ClockTimerPanel(model: model)
            default:
                VStack(spacing: 0) {
                    band
                        .padding(.horizontal, Layout.openInset)
                        .frame(height: model.baseHeight)
                    content
                        .padding(.horizontal, Layout.openInset)
                        .padding(.top, Space.xs)
                        .padding(.bottom, Layout.openInset)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        // Voice phases and assistant states change outside any transaction; animate them here so
        // the band (status, level bars) and the panel move together.
        .animation(Motion.resolved(Motion.content), value: model.voice.phase)
        .animation(Motion.resolved(Motion.content), value: model.assistant.state)
    }

    @ViewBuilder
    private var band: some View {
        let notch = model.geometry.notchSize
        HStack(spacing: 0) {
            HStack(spacing: Space.s) { bandLeading }
                .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: notch.width + Space.s)
            HStack(spacing: Space.s) { bandTrailing }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var bandLeading: some View {
        switch panel {
        case .activity(.stopwatch):
            BandLabel(symbol: "stopwatch", title: "Stopwatch", tint: Palette.timer)
        case .shelf:
            BandLabel(symbol: "tray.full.fill", title: "Shelf", tint: Palette.accent)
        case .voice:
            // Siri AI's orb, and only a status while it works: no "Listening…" label.
            let thinking = model.voice.phase != .listening && (model.assistant.state == .thinking || model.assistant.state == .idle)
            SiriOrb(size: 26, level: model.voice.phase == .listening ? model.voice.level : 0, thinking: thinking)
            if thinking {
                ShimmerText(text: "Working")
                    .transition(Materialize(blur: 3, scale: 0.96))
            }
        case .home:
            Text(Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                .font(Typo.caption)
                .foregroundStyle(Palette.textSecondary)
        case .activity(.calendar):
            BandLabel(symbol: "calendar", title: model.calendar.live.map { CalendarText.relative($0, now: model.calendar.now).sentenceCased } ?? "Calendar",
                      tint: model.calendar.live?.color ?? Palette.accent)
        case .activity(.download):
            BandLabel(symbol: "arrow.down.circle.fill", title: "Downloads", tint: Palette.accent)
        case .edgeButtons:
            BandLabel(symbol: "hand.point.up.left.fill", title: "Lift to choose", tint: Palette.accent)
        case .search, .activity:
            EmptyView()
        }
    }

    @ViewBuilder
    private var bandTrailing: some View {
        switch panel {
        case .shelf:
            if !model.shelf.items.isEmpty {
                Text("\(model.shelf.items.count) item\(model.shelf.items.count == 1 ? "" : "s")")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.textSecondary)
            }
        case .voice:
            if model.voice.phase == .listening {
                VoiceLevel(level: model.voice.level)
                    .transition(Materialize(blur: 3, scale: 0.6))
            } else if model.assistant.state == .answering || model.assistant.state == .done {
                SpeakingLevel()
                    .transition(Materialize(blur: 3, scale: 0.6))
            }
        default:
            BatteryIndicator(battery: model.battery)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch panel {
        case .activity(.stopwatch):
            StopwatchPanel(stopwatch: model.stopwatch, morph: morph)
        case .shelf:
            ShelfPanel(model: model)
        case .home:
            HomePanel(model: model)
        case .voice:
            VoicePanel(model: model)
        case .search:
            SearchBarSlot(model: model)
        case .activity(.calendar):
            CalendarPanel(calendar: model.calendar, morph: morph)
        case .activity(.download):
            DownloadsPanel(downloads: model.downloads)
        case .edgeButtons:
            EdgeButtonsPanel(model: model, edges: model.edges)
        case .activity:
            EmptyView()
        }
    }

    private var voiceStatus: String {
        switch model.voice.phase {
        case .listening: return "Listening…"
        case .failed: return "Voice"
        default:
            switch model.assistant.state {
            case .thinking, .idle: return "Thinking…"
            case .answering, .done: return "Apple Intelligence"
            case .failed: return "Apple Intelligence"
            }
        }
    }
}

private struct BandLabel: View {
    let symbol: String
    let title: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
        Text(title)
            .font(Typo.caption)
            .foregroundStyle(Palette.textSecondary)
    }
}

/// The open island's band plays the iPhone status bar's part: iOS 26's battery, with its bolt while
/// on power, coloured by the same rule as the battery pills.
struct BatteryIndicator: View {
    let battery: BatteryService

    var body: some View {
        if let snapshot = battery.snapshot {
            let tone = BatteryTone(percent: snapshot.percent, charging: snapshot.onAC, lowPower: battery.lowPowerMode)
            HStack(spacing: Space.xs) {
                Text("\(snapshot.percent)%")
                    .font(Typo.caption)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textSecondary)
                    .contentTransition(.numericText(value: Double(snapshot.percent)))
                    .animation(Motion.number, value: snapshot.percent)
                BatteryGlyph(level: Double(snapshot.percent) / 100, tone: tone, height: 10.5, bolt: snapshot.onAC)
            }
        }
    }
}

// MARK: - Now Playing

/// Apple's Now Playing, as an iPhone 15 Pro's island draws it, scaled to the notch: the art beside
/// the camera, title and artist with the waveform on the title's line, a neutral progress bar, then
/// five controls on an even pitch (favourite, back, play/pause, forward, output).
private struct NowPlayingPanel: View {
    let model: IslandModel
    let morph: Namespace.ID

    var body: some View {
        let player = model.nowPlaying
        if let track = player.track {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    Button { player.openSourceApp() } label: {
                        ArtworkView(image: player.artwork, size: Layout.nowPlayingArt, corner: 12, flexible: true)
                    }
                    .buttonStyle(PressStyle())
                    .help(player.sourceName.map { "Open \($0)" } ?? "Open the app that's playing")
                    // The art takes the morph's frame, so it grows out of the compact square; its
                    // own size is set after the effect.
                    .matchedGeometryEffect(id: "music.art", in: morph)
                    .frame(width: Layout.nowPlayingArt, height: Layout.nowPlayingArt)
                    .padding(.top, 24)

                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(track.title.isEmpty ? "Unknown Title" : track.title)
                            .font(Self.titleFont)
                            .foregroundStyle(Palette.textPrimary)
                        // The artist alone, as Apple shows it; the album only when there's no artist.
                        Text(track.artist.isEmpty ? track.album : track.artist)
                            .font(Self.artistFont)
                            .foregroundStyle(Palette.labelSecondary)
                    }
                    .lineLimit(1)
                    .padding(.leading, 18)
                    // The title's capitals start on the band's lower edge, clear of the notch.
                    .padding(.top, model.baseHeight - Self.capInset)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    AudioBars(playing: player.isPlaying, colors: model.musicBarColors, levels: model.audioLevels,
                              barWidth: 2.5, spacing: 2, maxHeight: 18)
                        .matchedGeometryEffect(id: "music.bars", in: morph)
                        .padding(.leading, 12)
                        // Centred a little above the title's baseline, as on the iPhone.
                        .padding(.top, model.baseHeight - 0.5)
                }
                .padding(.leading, Layout.nowPlayingInset)
                .padding(.trailing, 26)

                Group {
                    if track.duration > 0 {
                        Scrubber(player: player)
                    } else {
                        // Live radio has no length: keep the row, so the controls stay put.
                        Color.clear.frame(height: Scrubber.height)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 17)

                HStack(spacing: 0) {
                    favorite(player).frame(width: 60)
                    Spacer(minLength: 0)
                    SymbolButton(symbol: "backward.fill", size: 23.5, weight: .medium) { player.previous() }
                        .frame(width: 60)
                    Spacer(minLength: 0)
                    SymbolButton(symbol: player.isPlaying ? "pause.fill" : "play.fill", size: 36.5, weight: .medium) {
                        player.togglePlayPause()
                    }
                    .frame(width: 60)
                    Spacer(minLength: 0)
                    SymbolButton(symbol: "forward.fill", size: 23.5, weight: .medium) { player.next() }
                        .frame(width: 60)
                    Spacer(minLength: 0)
                    OutputPicker(model: model).frame(width: 60)
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .padding(.top, 11)

                Spacer(minLength: 0)
            }
            .onAppear { player.refreshFavorite() }
        } else {
            // No band above it, so it keeps clear of the notch and the edges itself.
            EmptyState(symbol: "music.note", title: "Nothing Playing",
                       detail: emptyDetail(player.helperState))
                .padding(.top, model.baseHeight)
                .padding(.horizontal, Layout.openInset)
                .padding(.bottom, Layout.openInset)
        }
    }

    private static let titleFont = Typo.font(15.5, .tap)
    private static let artistFont = Typo.font(15.5, .read)
    /// From the top of the title's line to the top of its capitals (SF Pro: ascender 0.967,
    /// cap height 0.705 of the size).
    private static let capInset: CGFloat = (0.967 - 0.705) * 15.5

    /// Apple's star, for Music only (other players can't be asked); filled white once it's a favourite.
    @ViewBuilder
    private func favorite(_ player: NowPlayingService) -> some View {
        if player.canFavorite {
            let on = player.isFavorite == true
            SymbolButton(symbol: on ? "star.fill" : "star", size: 20.5, weight: .medium,
                         tint: on ? Palette.textPrimary : Palette.textTertiary) {
                player.toggleFavorite()
            }
            .help(on ? "Remove from Favorites" : "Add to Favorites")
        } else {
            Color.clear
        }
    }

    private func emptyDetail(_ state: NowPlayingService.HelperState) -> String {
        switch state {
        case .running, .stopped: "Play something in Music, Spotify, Podcasts or a browser."
        case .unavailable(let reason): reason
        }
    }
}

/// Apple's progress bar: a neutral capsule whose played part ends square inside it, between the time
/// played and the time left. Both labels are as wide as this track's longest time, so the bar
/// doesn't jump when a digit is added (9:59 to 10:00).
private struct Scrubber: View {
    let player: NowPlayingService
    @State private var dragFraction: Double?

    static let height: CGFloat = 14

    var body: some View {
        let duration = player.track?.duration ?? 0
        let longest = Self.format(duration)
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let elapsed = dragFraction.map { $0 * duration } ?? player.elapsed(at: context.date)
            let fraction = duration > 0 ? min(1, elapsed / duration) : 0
            HStack(spacing: Space.s) {
                Text(Self.format(elapsed))
                    .fixedSize()
                    .frame(minWidth: Self.width(of: longest), alignment: .leading)
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.scrubTrack)
                        Rectangle()
                            .fill(Palette.scrubFill)
                            .frame(width: max(0, geometry.size.width * fraction))
                    }
                    .frame(height: dragFraction == nil ? 6.5 : 9)
                    .clipShape(Capsule())
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                dragFraction = min(max(0, value.location.x / geometry.size.width), 1)
                            }
                            .onEnded { value in
                                let target = min(max(0, value.location.x / geometry.size.width), 1)
                                player.seek(to: target * duration)
                                dragFraction = nil
                            })
                }
                .frame(height: Self.height)
                // A true minus, as Apple's.
                Text("\u{2212}" + Self.format(max(0, duration - elapsed)))
                    .fixedSize()
                    .frame(minWidth: Self.width(of: "\u{2212}" + longest), alignment: .trailing)
            }
            .font(Typo.caption)
            .monospacedDigit()
            .foregroundStyle(Palette.labelSecondary)
        }
        .animation(Motion.resolved(Motion.pressUp), value: dragFraction == nil)
    }

    private static func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// The width of a time in the labels' own type (Typo.caption, tabular digits).
    private static func width(of text: String) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}

/// Apple's AirPlay button: a menu of the Mac's outputs, the one playing ticked. A plain symbol until
/// it is clicked, so it draws in snapshots too.
private struct OutputPicker: View {
    let model: IslandModel

    var body: some View {
        SymbolButton(symbol: "airplay.audio", size: 19.5, weight: .regular, tint: Palette.textTertiary) {
            // After the click has finished, so the button isn't held down while the menu tracks.
            DispatchQueue.main.async { OutputMenu.show(model: model) }
        }
        .help("Choose where audio plays")
    }
}

@MainActor
private enum OutputMenu {
    /// The last menu and its actions, kept alive until the next one, however AppKit delivers the choice.
    private static var current: (menu: NSMenu, actions: [MenuAction])?

    static func show(model: IslandModel) {
        let devices = model.audioDevices
        let menu = NSMenu()
        menu.autoenablesItems = false
        var actions: [MenuAction] = []
        // Every output macOS's Sound menu lists, the user's own aggregate and virtual devices
        // included, but not Open Island's private listening device.
        let outputs = devices.outputs.filter { !$0.uid.hasPrefix(AudioLevelService.listeningDeviceUIDPrefix) }
        if outputs.isEmpty {
            let item = NSMenuItem(title: "No Outputs", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        for device in outputs {
            let action = MenuAction { devices.select(device) }
            let item = NSMenuItem(title: device.name, action: #selector(MenuAction.run), keyEquivalent: "")
            item.target = action
            item.image = NSImage(systemSymbolName: device.symbol, accessibilityDescription: nil)
            item.state = device.id == devices.defaultOutputID ? .on : .off
            menu.addItem(item)
            actions.append(action)
        }
        menu.addItem(.separator())
        let settings = MenuAction { SystemSettings.open("com.apple.Sound-Settings.extension") }
        let item = NSMenuItem(title: "Sound Settings…", action: #selector(MenuAction.run), keyEquivalent: "")
        item.target = settings
        menu.addItem(item)
        actions.append(settings)
        current = (menu, actions)

        // The menu tracks until it closes; meanwhile the pointer is outside the island.
        model.menuWillOpen()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        model.menuDidClose()
    }
}

@MainActor
private final class MenuAction: NSObject {
    private let handler: @MainActor () -> Void

    init(_ handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }

    @objc func run() { handler() }
}

// MARK: - Timer and stopwatch

/// Apple's open timer, as an iPhone 15 Pro's island draws it, scaled to the notch: one row, two flat
/// round buttons left of the camera, and the timer's name and countdown right of it on one
/// baseline. The page dots, when there are pages, sit below the camera between the two.
private struct TimerCapsule<Buttons: View>: View {
    let title: String
    let remaining: (Date) -> TimeInterval
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: Space.s) { buttons() }
                .padding(.leading, Layout.openInset)
            Spacer(minLength: Space.m)
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                Text(title)
                    .font(Typo.timeLabel)
                    .lineLimit(1)
                    .frame(maxWidth: Layout.timerLabelMax, alignment: .trailing)
                CountdownText(remaining: remaining)
                    .font(Typo.timeLarge)
                    .fixedSize()
                    .layoutPriority(1)
            }
            .foregroundStyle(Palette.timer)
            .padding(.trailing, Layout.timerDigitsInset)
            // SwiftUI centres the line, not the digits: up 1 pt, their capitals centre on the row
            // and the buttons, as Apple's do (measured).
            .offset(y: -1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The island's own timer: pause or resume on the orange disc, cancel on the grey one. Add 1 Minute
/// is in the island's Control-click menu.
private struct TimerPanel: View {
    let timer: TimerService

    var body: some View {
        TimerCapsule(title: "Timer", remaining: { timer.remaining(at: $0) }) {
            FilledCircle(symbol: timer.isPaused ? "play.fill" : "pause.fill", label: timer.isPaused ? "Resume" : "Pause",
                         fill: Palette.timerFill, glyph: Palette.timer) {
                timer.isPaused ? timer.resume() : timer.pause()
            }
            FilledCircle(symbol: "xmark", label: "Cancel") { timer.cancel() }
        }
    }
}

private struct StopwatchPanel: View {
    let stopwatch: StopwatchService
    let morph: Namespace.ID

    var body: some View {
        HStack(spacing: Space.l) {
            VStack(alignment: .leading, spacing: 0) {
                Text(stopwatch.laps.isEmpty ? (stopwatch.isRunning ? "Running" : "Paused")
                                            : "Lap \(stopwatch.laps.count + 1)")
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
                ElapsedText(elapsed: { stopwatch.elapsed(at: $0) }, running: stopwatch.isRunning, hundredths: true)
                    .font(Typo.hero)
                    .tracking(-1)
                    .foregroundStyle(Palette.timer)
            }

            Spacer(minLength: Space.s)

            GlassEffectContainer(spacing: Space.s) {
            HStack(spacing: Space.s) {
                    GlassCircle(symbol: stopwatch.isRunning ? "flag.fill" : "arrow.counterclockwise") {
                        stopwatch.isRunning ? stopwatch.lap() : stopwatch.reset()
                    }
                    .help(stopwatch.isRunning ? "Lap" : "Reset")
                    GlassCircle(symbol: stopwatch.isRunning ? "pause.fill" : "play.fill", size: 40,
                                tint: Palette.timer, prominent: true) {
                        stopwatch.toggle()
                    }
            }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// A timer that Siri or the Clock app owns, in the same row under its own name ("Siri Timer" and so
/// on), or "Paused" while it is paused in Clock. Island can't pause Apple's timers, so the orange
/// disc opens Clock, and X takes the timer off the island while it keeps running in Clock.
private struct ClockTimerPanel: View {
    let model: IslandModel

    var body: some View {
        let clock = model.clock
        TimerCapsule(title: clock.primary?.islandTitle ?? "Timer", remaining: { clock.primary?.remaining(at: $0) ?? 0 }) {
            // The outline clock: the filled one reads as an orange blob on the orange disc.
            FilledCircle(symbol: "clock", label: "Open Clock", fill: Palette.timerFill, glyph: Palette.timer) {
                clock.openClock()
            }
            FilledCircle(symbol: "xmark", label: "Hide from the island (the timer stays in Clock)") {
                model.hide(.clockTimer)
            }
        }
    }
}

// MARK: - Voice

/// What you said, then Apple Intelligence's answer, in the island. Each phase dissolves into the
/// next through a blur, and the streamed answer fades its new words in.
private struct VoicePanel: View {
    let model: IslandModel

    var body: some View {
        let voice = model.voice
        let assistant = model.assistant
        VStack(alignment: .leading, spacing: Space.xs) {
            switch voice.phase {
            case .listening where voice.transcript.isEmpty && voice.isFollowUp && !assistant.answer.isEmpty:
                // Listening for a follow-up: the last answer stays up, as Siri's does.
                Text(assistant.question)
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                Text(assistant.answer)
                    .font(Typo.body)
                    .lineSpacing(3)
                    .foregroundStyle(Palette.textSecondary)
                    .transition(Motion.crossfade)
            case .listening:
                Text(voice.transcript.isEmpty ? "Ask anything…" : voice.transcript)
                    .font(Typo.title)
                    .foregroundStyle(voice.transcript.isEmpty ? Palette.textTertiary : Palette.textPrimary)
                    .contentTransition(.interpolate)
                    .animation(Motion.resolved(Motion.text), value: voice.transcript)
                    .transition(Motion.crossfade)
            case .failed(let reason):
                Text(reason)
                    .font(Typo.body)
                    .foregroundStyle(Palette.dangerText)
                    .transition(Motion.crossfade)
            case .idle, .finished:
                Text(assistant.question.isEmpty ? voice.transcript : assistant.question)
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                    .transition(Motion.crossfade)
                switch assistant.state {
                case .failed(let reason):
                    Text(reason).font(Typo.body).foregroundStyle(Palette.dangerText)
                        .transition(Motion.crossfade)
                case let state where state == .idle || (state == .thinking && assistant.answer.isEmpty):
                    // The orb in the band shows the thinking, as Siri AI's does.
                    Color.clear.frame(height: 20)
                default:
                    RevealingText(text: assistant.answer, font: Typo.font(13.5, .read))
                        .transition(Motion.crossfade)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Five silver-white bars that follow your voice, brightest in the middle, with Siri AI's
/// prismatic fringe: a blue tint at one end, warm amber at the other.
private struct VoiceLevel: View {
    let level: Double
    private static let tints = [Palette.siriBlue, Palette.siriCore, Palette.siriCore, Palette.siriCore, Palette.siriWarm]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { index in
                let weight = [0.45, 0.75, 1, 0.75, 0.45][index]
                let tint = Self.tints[index]
                Capsule()
                    .fill(LinearGradient(colors: [Palette.siriCore, tint.mix(with: Palette.siriCore, by: 0.45)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 4, height: max(4, 18 * level * weight))
                    .shadow(color: tint.opacity(index == 2 ? 0.35 : 0.6), radius: 3)
            }
        }
        .frame(height: 18)
        // Critically damped: it follows every sample without the 0.3 bounce wobbling on each one.
        .animation(Motion.meter, value: level)
    }
}

/// The same bars moving gently while the answer is read aloud.
private struct SpeakingLevel: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            VoiceLevel(level: 0.3 + 0.45 * abs(sin(t * 6.1)) * abs(sin(t * 1.7 + 0.6)))
        }
    }
}

/// Three silver dots that breathe with Siri AI's rhythm, tinted by its lobes as they pass.
private struct ThinkingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: Space.xs) {
                ForEach(0..<3, id: \.self) { index in
                    let color = Palette.siriLight(at: Double(index) * 1.2, time: t * 0.8, core: 0.55)
                    Circle()
                        .fill(color)
                        .frame(width: 6, height: 6)
                        .scaleEffect(0.8 + 0.25 * (sin(t * 5 - Double(index) * 0.8) + 1) / 2)
                        .shadow(color: color.opacity(0.5), radius: 3)
                }
            }
        }
        .frame(height: 20)
    }
}

// MARK: - Home

/// What the island opens to when nothing is running: search, timers, stopwatch, shelf.
private struct HomePanel: View {
    let model: IslandModel

    var body: some View {
        VStack(spacing: Space.m) {
            Button { model.open(.search) } label: {
                HStack(spacing: Space.s) {
                    if model.assistant.isAvailable && model.prefs.assistant {
                        IntelligenceGlyph(size: 15)
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text(model.assistant.isAvailable && model.prefs.assistant ? "Search or ask Apple Intelligence" : "Search apps, files and more")
                        .font(Typo.body)
                    Spacer(minLength: Space.s)
                    Text("⌥ Space")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.textTertiary)
                }
                .foregroundStyle(Palette.textSecondary)
                .padding(.horizontal, Space.m)
                .frame(height: 34)
                .background(Capsule().fill(Palette.fillSubtle))
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .staggeredAppear(0)

            // What you reach for around this time of day, learned from search, Home and the apps you open.
            HStack(spacing: Space.s) {
                ForEach(Array(model.homeTiles.enumerated()), id: \.element.id) { index, tile in
                    let title = tile.target == .action(.openShelf) && !model.shelf.items.isEmpty
                        ? "Shelf · \(model.shelf.items.count)" : tile.tileTitle
                    QuickTile(icon: tile.icon, title: title) { model.runTile(tile) }
                        .staggeredAppear(index + 1)
                }
            }
        }
    }
}

/// A square-ish solid tile; its corners are concentric with the island's.
private struct QuickTile: View {
    let icon: SearchService.Result.Icon
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: Space.xs) {
                switch icon {
                case .file(let url):
                    Image(nsImage: FileIcons.icon(for: url))
                        .resizable()
                        .frame(width: 24, height: 24)
                case .symbol(let name, let tint):
                    Image(systemName: name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(tint.color)
                        .frame(height: 24)
                case .glyph(let name):
                    Image(systemName: name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .frame(height: 24)
                }
                Text(title)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                .fill(hovering ? Palette.fillRaised : Palette.fillSubtle))
            .contentShape(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .onHover { hovering in withAnimation(Motion.hover) { self.hovering = hovering } }
    }
}

// MARK: - Trackpad edge buttons

/// The top edge's buttons, left to right as on the trackpad. The one under the finger is raised;
/// lifting the finger runs it. They can be clicked too.
private struct EdgeButtonsPanel: View {
    let model: IslandModel
    let edges: TrackpadEdges

    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(Array(edges.buttons.enumerated()), id: \.offset) { index, button in
                EdgeButtonTile(result: button, selected: edges.selected == index) {
                    model.collapse()
                    DispatchQueue.main.async { model.runEdgeAction(button) }
                }
                .staggeredAppear(index)
            }
        }
    }
}

private struct EdgeButtonTile: View {
    let result: SearchService.Result
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: Space.xs) {
                switch result.icon {
                case .file(let url):
                    Image(nsImage: FileIcons.icon(for: url))
                        .resizable()
                        .frame(width: 24, height: 24)
                case .symbol(let name, let tint):
                    Image(systemName: name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(tint.color)
                        .frame(height: 24)
                case .glyph(let name):
                    Image(systemName: name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .frame(height: 24)
                }
                Text(result.edgeTitle)
                    .font(Typo.caption)
                    .foregroundStyle(selected ? Palette.textPrimary : Palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                .fill(selected ? Palette.fillRaised : Palette.fillSubtle))
            .overlay(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                .strokeBorder(selected ? Palette.textPrimary.opacity(0.35) : .clear, lineWidth: 1))
            .scaleEffect(selected ? 1.06 : 1)
            .contentShape(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .animation(Motion.resolved(Motion.hover), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Calendar and downloads

private struct CalendarPanel: View {
    let calendar: CalendarService
    let morph: Namespace.ID

    var body: some View {
        if let event = calendar.live {
            let later = calendar.upcoming.filter { $0.id != event.id }.prefix(2)
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(alignment: .center, spacing: Space.m) {
                    Capsule()
                        .fill(event.color)
                        .frame(width: 4, height: 40)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(event.title)
                            .font(Typo.headline)
                            .foregroundStyle(Palette.textPrimary)
                        Text([CalendarText.range(event), event.location].compactMap { $0 }.joined(separator: " · "))
                            .font(Typo.footnote)
                            .foregroundStyle(Palette.textSecondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: Space.s)
                    if event.joinURL != nil {
                        PrimaryPill { calendar.join(event) } label: { Label("Join", systemImage: "video.fill") }
                    } else {
                        GlassPill { calendar.openCalendar() } label: { Text("Open") }
                    }
                }
                if !later.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(later)) { next in
                            HStack(spacing: Space.s) {
                                Circle().fill(next.color).frame(width: 6, height: 6)
                                Text(next.start.formatted(date: .omitted, time: .shortened))
                                    .font(Typo.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(Palette.textSecondary)
                                    .frame(width: 58, alignment: .leading)
                                Text(next.title)
                                    .font(Typo.caption)
                                    .foregroundStyle(Palette.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(height: 22)
                        }
                    }
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.xs)
                    .background(RoundedRectangle(cornerRadius: Layout.rowRadius, style: .continuous).fill(Palette.fillSubtle))
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            EmptyState(symbol: "calendar", title: "No upcoming meetings", detail: "Events starting in the next 15 minutes appear here.")
        }
    }
}

private struct DownloadsPanel: View {
    let downloads: DownloadsService

    var body: some View {
        VStack(spacing: Space.s) {
            ForEach(downloads.active.prefix(3)) { item in
                HStack(spacing: Space.m) {
                    Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: (item.name as NSString).pathExtension) ?? .data))
                        .resizable()
                        .frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack {
                            Text(item.name)
                                .font(Typo.label)
                                .foregroundStyle(Palette.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: Space.s)
                            Text("\(Int(item.fraction * 100))%")
                                .font(Typo.caption)
                                .monospacedDigit()
                                .foregroundStyle(Palette.textSecondary)
                                .contentTransition(.numericText(value: item.fraction))
                                .animation(Motion.number, value: Int(item.fraction * 100))
                        }
                        LevelBar(level: CGFloat(item.fraction), tint: Palette.accent)
                            .frame(height: 5)
                    }
                }
                .transition(Motion.listInsert)
            }
        }
        .animation(Motion.resolved(Motion.list), value: downloads.active.prefix(3).map(\.id))
        .frame(maxHeight: .infinity)
    }
}

// MARK: - Shelf

private struct ShelfPanel: View {
    let model: IslandModel
    @State private var drops = 0
    @Environment(\.islandSnapshot) private var snapshot

    var body: some View {
        let shelf = model.shelf
        let highlight = model.dropTargeted
        let radius = Layout.cardRadius
        Group {
            if shelf.items.isEmpty {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(highlight ? Palette.accent : Palette.textTertiary)
                    .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(highlight ? Palette.accent.opacity(0.12) : .clear))
                    .overlay {
                        VStack(spacing: Space.xs) {
                            Image(systemName: "tray.and.arrow.down.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(highlight ? Palette.accent : Palette.textSecondary)
                                .symbolEffect(.bounce, value: drops)
                            Text("Drop files here")
                                .font(Typo.label)
                                .foregroundStyle(Palette.textPrimary)
                            Text("Drag them out again later, or AirDrop them.")
                                .font(Typo.caption)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .transition(Motion.crossfade)
            } else {
                HStack(spacing: Space.m) {
                    let tiles = HStack(spacing: Space.s) {
                        ForEach(shelf.items) { item in
                            ShelfTile(item: item, shelf: shelf)
                                .transition(Motion.listInsert)
                        }
                    }
                    if snapshot {
                        tiles.frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) { tiles }
                    }
                    VStack(spacing: Space.s) {
                        PrimaryPill { shelf.airDrop() } label: {
                            Label("AirDrop", systemImage: "airplayaudio").labelStyle(.titleOnly)
                        }
                        GlassPill { shelf.clear() } label: { Text("Clear") }
                    }
                }
                .padding(Space.s)
                .background {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Palette.fillSubtle)
                        .strokeBorder(highlight ? Palette.accent : .clear, lineWidth: 1.5)
                }
                .transition(Motion.crossfade)
            }
        }
        .animation(Motion.resolved(Motion.hover), value: highlight)
        .animation(Motion.resolved(Motion.content), value: shelf.items.isEmpty)
        .animation(Motion.resolved(Motion.list), value: shelf.items.map(\.id))
        // Bounce once when a drag arrives, not again when it leaves.
        .onChange(of: highlight) { if highlight { drops += 1 } }
    }
}

private struct ShelfTile: View {
    let item: ShelfStore.Item
    let shelf: ShelfStore
    @State private var hovering = false
    @Environment(\.islandSnapshot) private var snapshot

    var body: some View {
        if snapshot {
            tile
        } else {
            tile
                .draggable(item.url) {
                    Image(nsImage: shelf.icon(for: item)).resizable().frame(width: 48, height: 48)
                }
                .onTapGesture(count: 2) { shelf.open(item) }
                .contextMenu {
                    Button("Open") { shelf.open(item) }
                    Button("Show in Finder") { shelf.reveal(item) }
                    Button("AirDrop") { shelf.airDrop([item]) }
                    Divider()
                    Button("Remove from Shelf") { shelf.remove(item) }
                }
                .help(item.url.path)
        }
    }

    private var tile: some View {
        VStack(spacing: Space.xs) {
            Image(nsImage: shelf.icon(for: item))
                .resizable()
                .frame(width: 42, height: 42)
            Text(item.name)
                .font(Typo.caption)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 68)
        }
        .padding(Space.xs + 2)
        .background(RoundedRectangle(cornerRadius: Layout.rowRadius, style: .continuous)
            .fill(Palette.fillRaised.opacity(hovering ? 1 : 0)))
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button { shelf.remove(item) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Palette.textPrimary, Palette.textTertiary)
                }
                .buttonStyle(.plain)
                .transition(Materialize(blur: 2, scale: 0.6))
            }
        }
        .onHover { hovering in withAnimation(Motion.hover) { self.hovering = hovering } }
    }
}

struct EmptyState: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: Space.xs) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
            Text(title)
                .font(Typo.label)
                .foregroundStyle(Palette.textPrimary)
            Text(detail)
                .font(Typo.caption)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
