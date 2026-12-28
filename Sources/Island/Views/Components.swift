import SwiftUI

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let corner: CGFloat
    /// Fills whatever frame it is offered, its corner kept in proportion (`corner` at `size`), and
    /// leaves the caller to fix the size outside. A matchedGeometryEffect applied before that frame
    /// then grows or shrinks the art with the morph, where a fixed inner frame would only slide it.
    var flexible = false

    var body: some View {
        if flexible {
            art
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(ProportionalRoundedRectangle(ratio: corner / size))
        } else {
            art
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
    }

    @ViewBuilder
    private var art: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                Palette.fillRaised
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

/// A continuous rounded rectangle whose corner is a fixed share of its shorter side, so it keeps
/// its look at every size it passes through.
struct ProportionalRoundedRectangle: Shape {
    let ratio: CGFloat

    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: min(rect.width, rect.height) * ratio, style: .continuous).path(in: rect)
    }
}

/// Apple's Now Playing waveform: six capsules, centred on one line, each in its own colour from
/// the artwork. With live levels they follow the music (bass to treble); otherwise a time-driven
/// wave stands in. One view for every state, driven by time rather than a repeatForever started
/// in onAppear, so the bars never restart when the island swaps its content, never jump when the
/// live feed flickers, and ease down to dots on pause instead of swapping views.
struct AudioBars: View {
    let playing: Bool
    /// Left to right, one per bar (repeated if there are fewer).
    let colors: [Color]
    /// When the music can be heard, the bars follow it; otherwise they keep their own rhythm.
    var levels: AudioLevelService?
    var barWidth: CGFloat = 2
    var spacing: CGFloat = 1.5
    var maxHeight: CGFloat = 18
    @Environment(\.islandSnapshot) private var snapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let count = 6
    private static let low: [CGFloat] = [0.30, 0.45, 0.25, 0.40, 0.30, 0.20]
    private static let high: [CGFloat] = [0.80, 1.0, 0.70, 0.95, 0.75, 0.60]
    private static let period: [Double] = [0.84, 1.10, 0.74, 0.96, 0.88, 1.02]
    private static let offset: [Double] = [0, 0.12, 0.24, 0.06, 0.18, 0.30]
    /// A still frame like the iPhone's: two quiet bars as dots, then four standing.
    private static let still: [CGFloat] = [0.11, 0.11, 0.83, 1.0, 0.75, 0.65]

    var body: some View {
        let live = playing && levels?.isLive == true
        let still = snapshot || reduceMotion
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing || live || still)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: spacing) {
                ForEach(0..<Self.count, id: \.self) { index in
                    // A real height, not a vertical scale, so a quiet bar is a round dot (its own
                    // width tall) rather than a squashed capsule.
                    Capsule()
                        .fill(colors.isEmpty ? Palette.textPrimary : colors[index % colors.count])
                        .frame(width: barWidth,
                               height: max(barWidth, maxHeight * height(index, time: t, live: live, still: still)))
                }
            }
            .frame(height: maxHeight)
        }
        .frame(height: maxHeight)
        .animation(live ? Motion.meter : nil, value: levels?.bands ?? [])
        .animation(Motion.resolved(Motion.content), value: live)
        .animation(Motion.resolved(Motion.content), value: playing)
        .animation(Motion.resolved(Motion.content), value: colors)
    }

    private func height(_ index: Int, time: Double, live: Bool, still: Bool) -> CGFloat {
        // Paused, every bar rests as a dot.
        guard playing else { return 0 }
        if live, let levels {
            // Silence in a band leaves its bar a dot, as the iPhone's quiet bars are.
            return levels.bands.indices.contains(index) ? CGFloat(levels.bands[index]) : 0
        }
        if still { return Self.still[index] }
        let wave = CGFloat((sin((time / Self.period[index] + Self.offset[index]) * 2 * .pi) + 1) / 2)
        return Self.low[index] + (Self.high[index] - Self.low[index]) * wave
    }
}

/// Apple's battery, as an iPhone 15 Pro's island draws it in the charging pill and iOS 26 in its
/// status bar: a solid rounded body with no outline, its fill flush left with a straight right edge
/// over a dim track, and a small capsule nub just clear of it, all in the tone's colours.
/// `height` sets the size; the proportions are Apple's. The bolt is for the status bar's role (the
/// open island's band) only: the charging pill says "Charging" instead, as Apple's does.
struct BatteryGlyph: View {
    let level: Double
    let tone: BatteryTone
    var height: CGFloat = Layout.batteryHeight
    var bolt = false

    var body: some View {
        let width = Self.pixels(height * 1.923)
        let fill = Self.fillWidth(level, of: width)
        HStack(spacing: Self.pixels(height * 0.077)) {
            ZStack(alignment: .leading) {
                tone.track
                LinearGradient(colors: [tone.fill.leading, tone.fill.trailing], startPoint: .leading, endPoint: .trailing)
                    .frame(width: fill)
            }
            .frame(width: width, height: height)
            // iOS cuts a gap into the body around its bolt rather than shadowing it.
            .mask {
                ZStack {
                    Rectangle()
                    if bolt {
                        boltGap.blendMode(.destinationOut).transition(.opacity)
                    }
                }
                .compositingGroup()
            }
            .clipShape(RoundedRectangle(cornerRadius: height * 0.39, style: .continuous))
            .overlay {
                // The bolt draws itself in when charging starts.
                ZStack {
                    if bolt {
                        boltImage.foregroundStyle(.white).transition(.symbolEffect(.drawOn))
                    }
                }
            }
            .animation(Motion.symbol, value: bolt)
            Capsule()
                .fill(tone.track)
                .frame(width: Self.pixels(height * 0.115), height: Self.pixels(height * 0.346))
        }
        .animation(Motion.resolved(Motion.content), value: level)
        .animation(Motion.resolved(Motion.content), value: tone)
    }

    private var boltImage: some View {
        Image(systemName: "bolt.fill").font(.system(size: height * 0.78, weight: .heavy))
    }

    /// The bolt grown by about a point all round: copies of it nudged in eight directions.
    private var boltGap: some View {
        let gap = max(0.75, height * 0.07)
        return ZStack {
            ForEach(0..<8, id: \.self) { index in
                let angle = Double(index) * .pi / 4
                boltImage.offset(x: gap * cos(angle), y: gap * sin(angle))
            }
        }
    }

    /// Apple's island fills a quarter of the body at 18%, more than the level: the fill is mapped
    /// onto 8.5%...100% of the body, so 18% shows 25% and every level stays distinct (the lowest
    /// ones as a sliver inside the rounded end). Empty shows no fill.
    private static func fillWidth(_ level: Double, of width: CGFloat) -> CGFloat {
        guard level > 0 else { return 0 }
        return pixels(width * (0.085 + 0.915 * min(level, 1)))
    }

    /// To the nearest pixel on a 2x display, so the straight edges stay crisp.
    private static func pixels(_ value: CGFloat) -> CGFloat { (value * 2).rounded() / 2 }
}

struct LevelBar: View {
    let level: CGFloat
    var tint: Color = .white

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.fillRaised)
                Capsule()
                    .fill(tint)
                    .frame(width: level <= 0 ? 0 : max(geometry.size.height, geometry.size.width * min(level, 1)))
            }
        }
        .animation(Motion.meter, value: level)
    }
}

/// The brightness bar (set from the trackpad's left edge): the volume bar's segments, without
/// its slider.
struct SegmentedLevel: View {
    let level: Double
    let label: String

    private static let segments = 12
    private static let width: CGFloat = 104

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<Self.segments, id: \.self) { index in
                Capsule()
                    .fill(Double(index) + 0.5 <= level * Double(Self.segments) ? Palette.textPrimary : Palette.fillRaised)
            }
        }
        .frame(width: Self.width, height: 5)
        .frame(height: 24)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((level * 100).rounded())) percent")
    }
}

/// The volume bar: sixteen segments like Apple's, which turn into a draggable slider while the
/// pointer is on it.
struct VolumeSlider: View {
    let model: IslandModel
    /// The system volume, 0…1.
    let level: Double
    @State private var hovering = false
    @State private var dragLevel: Double?

    private static let segments = 12
    private static let width: CGFloat = 104

    var body: some View {
        let shown = dragLevel ?? level
        ZStack(alignment: .leading) {
            if hovering || dragLevel != nil {
                Capsule().fill(Palette.fillRaised).frame(height: 4)
                Capsule().fill(Palette.textPrimary).frame(width: max(4, Self.width * shown), height: 4)
                Circle()
                    .fill(Palette.textPrimary)
                    .frame(width: 14, height: 14)
                    .offset(x: min(max(Self.width * shown - 7, 0), Self.width - 14))
                    .transition(Materialize(blur: 2, scale: 0.6))
            } else {
                HStack(spacing: 2) {
                    ForEach(0..<Self.segments, id: \.self) { index in
                        Capsule()
                            .fill(Double(index) + 0.5 <= shown * Double(Self.segments) ? Palette.textPrimary : Palette.fillRaised)
                    }
                }
                .frame(height: 5)
            }
        }
        .frame(width: Self.width, height: 24)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                let next = min(max(value.location.x / Self.width, 0), 1)
                dragLevel = next
                model.volume.setVolume(Float(next))
            }
            .onEnded { _ in dragLevel = nil })
        .animation(Motion.resolved(Motion.hover), value: hovering)
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((level * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            let step: Float = direction == .increment ? 0.0625 : -0.0625
            model.volume.setVolume(Float(level) + step)
        }
    }
}

/// A ring that drains as time passes. `fraction` is read on every tick.
struct ProgressRing: View {
    let fraction: (Date) -> Double
    let tint: Color
    var lineWidth: CGFloat = 4
    /// The track: the tint at this opacity.
    var trackOpacity: Double = 0.22

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            ZStack {
                Circle().stroke(tint.opacity(trackOpacity), lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: min(1, max(0, fraction(context.date))))
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: fraction(context.date))
            }
        }
    }
}

/// Apple's timer dial: an orange ring that drains anticlockwise back to 12 o'clock over a dim track,
/// with a short detached hand pointing at the ring's end. The line is drawn inside the frame, so
/// `diameter` is what you see; the line and hand keep Apple's proportions at any size.
struct TimerDial: View {
    let fraction: (Date) -> Double
    var diameter: CGFloat = Layout.timerDial
    var tint: Color = Palette.timer
    var track: Color = Palette.timerTrack

    var body: some View {
        let line = diameter * Layout.timerDialLine / Layout.timerDial
        let r = diameter / 2
        // The round cap reaches past the arc's end by this angle; the hand points at the tip you see.
        let capDegrees = Double(line / 2 / (r - line / 2)) * 180 / .pi
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let f = min(1, max(0, fraction(context.date)))
            ZStack {
                Circle().inset(by: line / 2).stroke(track, lineWidth: line)
                Circle().inset(by: line / 2)
                    .trim(from: 0, to: f)
                    .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                // Apple's hand runs from 16% to 66% of the radius, as wide as the ring's line.
                Capsule()
                    .fill(tint)
                    .frame(width: line, height: 0.5 * r)
                    .offset(y: -0.41 * r)
                    .rotationEffect(.degrees(360 * f + capDegrees))
            }
            .frame(width: diameter, height: diameter)
            .animation(.linear(duration: 1), value: f)
        }
        .accessibilityHidden(true)
    }
}

/// m:ss countdown whose digits roll as they change.
struct CountdownText: View {
    let remaining: (Date) -> TimeInterval

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let seconds = Int(remaining(context.date).rounded(.up))
            Text(TimerService.format(TimeInterval(seconds)))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
                .animation(Motion.number, value: seconds)
        }
    }
}

/// Stopwatch reading. Hundredths update every frame only while the stopwatch runs and is visible.
struct ElapsedText: View {
    let elapsed: (Date) -> TimeInterval
    let running: Bool
    var hundredths = false

    var body: some View {
        if hundredths {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !running)) { context in
                Text(StopwatchService.format(elapsed(context.date), hundredths: true))
                    .monospacedDigit()
            }
        } else {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let seconds = Int(elapsed(context.date))
                Text(StopwatchService.format(TimeInterval(seconds)))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(Motion.number, value: seconds)
            }
        }
    }
}

struct AppIconView: View {
    let bundleID: String
    let size: CGFloat

    var body: some View {
        if let icon = AppIcons.icon(for: bundleID) {
            Image(nsImage: icon).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "app.fill")
                .font(.system(size: size * 0.7))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: size, height: size)
        }
    }
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundleID: String) -> NSImage? {
        if let cached = cache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = icon
        return icon
    }
}
