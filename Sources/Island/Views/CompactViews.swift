import SwiftUI

/// Leading and trailing views either side of the camera, as in a compact Live Activity.
/// Content keeps even, concentric margins from the island's outline.
struct CompactActivityView: View {
    let model: IslandModel
    let activity: IslandModel.Activity
    let morph: Namespace.ID
    /// Beside another activity's bubble the island keeps only its leading side, as the iPhone's
    /// does: the trailing view blurs away while the outline pulls back to the idle edge.
    var attached = false

    var body: some View {
        let notch = model.geometry.notchSize
        let height = model.compactHeight(for: activity)
        let cap = Layout.capInset(height: height)
        // Apple's compact Now Playing: the art 10 pt from the end, centred top to bottom, not
        // concentric with the end like the other glyphs.
        let art = activity == .music
        HStack(spacing: 0) {
            leading
                .frame(width: art ? Layout.compactArt : Layout.compactGlyph, height: art ? Layout.compactArt : Layout.compactGlyph)
                .padding(.leading, art ? Layout.collapsedInset : cap)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !attached {
                Spacer(minLength: notch.width)
                trailing
                    .frame(minWidth: trailingIsGlyph ? Layout.compactGlyph : nil)
                    .padding(.trailing, trailingInset(cap: cap))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(Motion.defocus)
            }
        }
        .frame(height: height)
    }

    /// Rings sit in the end like the leading glyph; numbers and the waveform keep the text margin.
    private var trailingIsGlyph: Bool { activity == .download }

    /// Glyphs sit concentric with the end; a timer's digits sit where Apple's do; the rest keep the text margin.
    private func trailingInset(cap: CGFloat) -> CGFloat {
        if trailingIsGlyph { return cap }
        return activity == .timer || activity == .clockTimer ? Layout.timerCompactInset : Layout.collapsedInset
    }

    @ViewBuilder
    private var leading: some View {
        switch activity {
        case .music:
            // Apple's rounded square; it grows into the open panel's art. Flexible, so it takes the
            // morph's size; the 21 pt frame is set outside it (in body).
            ArtworkView(image: model.nowPlaying.artwork, size: Layout.compactArt, corner: Radius.artwork(Layout.compactArt),
                        flexible: true)
                .matchedGeometryEffect(id: "music.art", in: morph)
        case .timer:
            // Apple's dial, centred in the glyph frame so it is concentric with the island's end.
            TimerDial(fraction: { model.timer.fractionRemaining(at: $0) })
        case .stopwatch:
            Image(systemName: "stopwatch.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.timer)
                .frame(width: Layout.compactGlyph, height: Layout.compactGlyph)
                .matchedGeometryEffect(id: "stopwatch.icon", in: morph)
        case .clockTimer:
            TimerDial(fraction: { model.clock.primary?.fractionRemaining(at: $0) ?? 0 })
        case .calendar:
            if let event = model.calendar.live {
                Image(systemName: event.joinURL == nil ? "calendar" : "video.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(event.color)
                    .frame(width: Layout.compactGlyph, height: Layout.compactGlyph)
                    .matchedGeometryEffect(id: "calendar.icon", in: morph)
            }
        case .download:
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .frame(width: Layout.compactGlyph, height: Layout.compactGlyph)
                .symbolEffect(.pulse, isActive: true)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch activity {
        case .music:
            AudioBars(playing: model.nowPlaying.isPlaying, colors: model.musicBarColors, levels: model.audioLevels,
                      barWidth: 2, spacing: 1.5, maxHeight: 18)
                .matchedGeometryEffect(id: "music.bars", in: morph)
        case .timer:
            CountdownText(remaining: { model.timer.remaining(at: $0) })
                .font(Typo.timeCompact)
                .foregroundStyle(Palette.timer)
        case .stopwatch:
            ElapsedText(elapsed: { model.stopwatch.elapsed(at: $0) }, running: model.stopwatch.isRunning)
                .font(Typo.font(15, .tap))
                .foregroundStyle(Palette.timer)
        case .clockTimer:
            CountdownText(remaining: { model.clock.primary?.remaining(at: $0) ?? 0 })
                .font(Typo.timeCompact)
                .foregroundStyle(Palette.timer)
        case .calendar:
            if let event = model.calendar.live {
                let relative = CalendarText.relative(event, now: model.calendar.now)
                Text(relative)
                    .font(Typo.font(14, .tap))
                    .monospacedDigit()
                    .foregroundStyle(Palette.textPrimary)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(Motion.number, value: relative)
                    .lineLimit(1)
            }
        case .download:
            ProgressRing(fraction: { _ in model.downloads.overallFraction }, tint: Palette.accent, lineWidth: 3)
                .frame(width: Layout.compactGlyph - 4, height: Layout.compactGlyph - 4)
        }
    }
}

/// The detached circle's content. Every glyph is sized from the bubble, in the proportions of the
/// iPhone's (its timer dial is 57% of the bubble).
struct MinimalActivityView: View {
    let model: IslandModel
    let activity: IslandModel.Activity
    let diameter: CGFloat

    var body: some View {
        let dial = (diameter * 0.572).rounded()
        switch activity {
        case .music:
            // A disc of the art, as large beside the dial as the compact art is beside the compact dial.
            let art = (diameter * 0.627).rounded()
            ArtworkView(image: model.nowPlaying.artwork, size: art, corner: art / 2)
        case .timer:
            // The compact dial, nothing inside it.
            TimerDial(fraction: { model.timer.fractionRemaining(at: $0) }, diameter: dial)
        case .stopwatch:
            Image(systemName: "stopwatch.fill")
                .font(.system(size: (diameter * 0.51).rounded(), weight: .semibold))
                .foregroundStyle(Palette.timer)
                .symbolEffect(.pulse, isActive: model.stopwatch.isRunning)
        case .clockTimer:
            TimerDial(fraction: { model.clock.primary?.fractionRemaining(at: $0) ?? 0 }, diameter: dial)
        case .calendar:
            Image(systemName: "calendar")
                .font(.system(size: (diameter * 0.47).rounded(), weight: .bold))
                .foregroundStyle(model.calendar.live?.color ?? Palette.accent)
        case .download:
            // The dial's ring and line, without the hand. ProgressRing strokes on its path, so its
            // frame is the dial less one line.
            let line = diameter * 0.065
            ProgressRing(fraction: { _ in model.downloads.overallFraction }, tint: Palette.accent, lineWidth: line,
                         trackOpacity: 0.35)
                .frame(width: dial - line, height: dial - line)
                .overlay {
                    Image(systemName: "arrow.down")
                        .font(.system(size: (diameter * 0.33).rounded(), weight: .bold))
                        .foregroundStyle(Palette.accent)
                }
        }
    }
}

// MARK: - System pills

/// A short system pill: glyph and label left of the camera, status right of it. Battery pills take
/// Apple's charging-pill grammar instead: no glyph, a lighter title alone on the left, and the
/// percent and battery on the right.
struct PillView: View {
    let model: IslandModel
    let pill: Pill

    var body: some View {
        let notch = model.geometry.notchSize
        let cap = Layout.capInset(height: model.collapsedHeight)
        // Text pills and the volume slider sit at the island's ends; other glyph-only pills are centred.
        let meter = pill.id == "volume" || pill.id == "brightness"
        let atEnds = pill.title != nil || meter
        let hasGlyph = pill.glyph != .none
        let battery = if case .battery = pill.accessory { true } else { false }
        HStack(spacing: 0) {
            HStack(spacing: Space.s) {
                if hasGlyph {
                    PillGlyph(glyph: pill.glyph)
                        .frame(minWidth: Layout.compactGlyph, minHeight: Layout.compactGlyph)
                }
                if let title = pill.title {
                    Text(title)
                        .font(battery ? Typo.pillTitle : Typo.label)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: atEnds ? .leading : .center)
            .padding(.leading, atEnds ? (hasGlyph ? cap : Layout.pillTextInset) : 0)

            Spacer(minLength: notch.width)

            Group {
                if pill.id == "volume", case .level(let level, _) = pill.accessory {
                    // Segmented like Apple's; rest the pointer on it and it becomes a slider you can drag.
                    VolumeSlider(model: model, level: level)
                } else if pill.id == "brightness", case .level(let level, _) = pill.accessory {
                    SegmentedLevel(level: level, label: "Brightness")
                } else {
                    PillAccessory(accessory: pill.accessory)
                }
            }
            .frame(maxWidth: .infinity, alignment: atEnds ? .trailing : .center)
            .padding(.trailing, atEnds ? (meter ? cap : Layout.collapsedInset) : 0)
        }
        .frame(height: model.collapsedHeight)
    }
}

struct PillGlyph: View {
    let glyph: Pill.Glyph
    @State private var drawn = false
    @Environment(\.islandSnapshot) private var snapshot

    var body: some View {
        switch glyph {
        case .none:
            EmptyView()
        case .symbol(let name, let tint):
            Image(systemName: name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                // Mute <-> unmute inside one volume pill morphs instead of swapping.
                .contentTransition(Motion.symbolSwap)
                .symbolEffect(.drawOn, isActive: !drawn && !snapshot)
                .task {
                    // Symbol effects ignore withAnimation; wait for the outline to start growing instead.
                    try? await Task.sleep(for: .milliseconds(80))
                    drawn = true
                }
        case .dot(let color):
            Circle().fill(color).frame(width: 8, height: 8)
        case .appIcon(let bundleID):
            AppIconView(bundleID: bundleID, size: Layout.compactGlyph)
        case .file(let url):
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: Layout.compactGlyph, height: Layout.compactGlyph)
        }
    }
}

struct PillAccessory: View {
    let accessory: Pill.Accessory

    var body: some View {
        switch accessory {
        case .none:
            EmptyView()
        case .text(let text, let tint):
            Text(text)
                .font(Typo.label)
                .monospacedDigit()
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .lineLimit(1)
        case .level(let value, let tint):
            LevelBar(level: CGFloat(value), tint: tint)
                .frame(width: 40, height: 5)
        case .battery(let percent, let tone, let label):
            // Apple's grammar: the percent with a smaller %, a gap, then the battery (no bolt). The
            // gap is 5.5 pt to the % sign's ink (Apple's 5.7 scaled is 5.2).
            HStack(spacing: 4.5) {
                Group {
                    if let label {
                        Text(label)
                    } else {
                        Text("\(percent)\(Text("%").font(Typo.pillUnit))")
                            .contentTransition(.numericText(value: Double(percent)))
                    }
                }
                .font(Typo.pillValue)
                .foregroundStyle(tone.text)
                .lineLimit(1)
                BatteryGlyph(level: Double(percent) / 100, tone: tone)
            }
        case .progress(let value, let tint):
            ProgressRing(fraction: { _ in value }, tint: tint, lineWidth: 3)
                .frame(width: 18, height: 18)
        case .symbol(let name, let tint):
            Image(systemName: name)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
        }
    }
}

// MARK: - Alerts

/// An alert with actions, laid out like the Mac Dynamic Island's AirDrop request:
/// glyph beside the camera, title and detail below, then the two buttons side by side.
struct AlertView: View {
    let model: IslandModel
    let alert: IslandAlert

    var body: some View {
        if alert.style == .capsule {
            CapsuleAlertView(model: model, alert: alert)
        } else {
            standard
        }
    }

    private var standard: some View {
        let notch = model.geometry.notchSize
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                PillGlyph(glyph: alert.glyph)
                Spacer(minLength: notch.width)
            }
            .padding(.horizontal, Layout.openInset)
            .frame(height: model.baseHeight)

            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(alert.title)
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                Text(alert.subtitle)
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
            .lineLimit(1)
            .padding(.horizontal, Layout.openInset)

            Spacer(minLength: Space.s)

            HStack(spacing: Space.s) {
                if let secondary = alert.secondary {
                    GlassPill(tint: tint(for: secondary.role)) { model.perform(secondary) } label: {
                        Text(secondary.title).frame(maxWidth: .infinity)
                    }
                }
                if let primary = alert.primary {
                    PrimaryPill(fill: primary.role == .destructive ? Palette.danger : Palette.accentFill) {
                        model.perform(primary)
                    } label: {
                        Text(primary.title).frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, Layout.openInset)
            .padding(.bottom, Layout.openInset)
        }
    }

    private func tint(for role: IslandAlert.Action.Role) -> Color {
        role == .destructive ? Palette.danger : .white
    }
}

/// Apple's finished-timer alert, scaled to the notch: in the open timer's capsule, the title large
/// on the left, the actions as round buttons on the right (secondary first, as Apple orders Repeat
/// and X). The detail line has no room on screen, so it is read out instead.
private struct CapsuleAlertView: View {
    let model: IslandModel
    let alert: IslandAlert

    var body: some View {
        HStack(spacing: 0) {
            Text(alert.title)
                .font(Typo.alertTitleLarge)
                .foregroundStyle(alert.titleTint)
                .lineLimit(1)
                .padding(.leading, Layout.timerTextInset)
                .accessibilityLabel("\(alert.title), \(alert.subtitle)")
            Spacer(minLength: Space.m)
            HStack(spacing: Space.s) {
                if let secondary = alert.secondary { button(secondary) }
                if let primary = alert.primary { button(primary) }
            }
            .padding(.trailing, Layout.openInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func button(_ action: IslandAlert.Action) -> some View {
        FilledCircle(symbol: action.symbol ?? "circle", label: action.title,
                     fill: action.fill ?? Palette.controlFill, glyph: action.tint ?? Palette.textPrimary) {
            model.perform(action)
        }
    }
}

enum CalendarText {
    /// "in 5 min", "now", "12 min left", "1 hr 30 min left".
    static func relative(_ event: CalendarService.Event, now: Date) -> String {
        let untilStart = event.start.timeIntervalSince(now)
        if untilStart > 30 { return "in \(span(minutes: Int((untilStart / 60).rounded(.up))))" }
        if untilStart > -60 { return "now" }
        let left = Int((event.end.timeIntervalSince(now) / 60).rounded(.up))
        return left > 0 ? "\(span(minutes: left)) left" : "ending"
    }

    /// "45 min", "2 hr", "1 hr 30 min".
    static func span(minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }

    static func range(_ event: CalendarService.Event) -> String {
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let end = event.end.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }
}

extension String {
    /// "in 4 min" → "In 4 min" (unlike `capitalized`, leaves the other words alone).
    var sentenceCased: String { prefix(1).uppercased() + dropFirst() }
}
