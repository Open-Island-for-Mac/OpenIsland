import SwiftUI

private struct SnapshotModeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while rendering `--snapshots`; ImageRenderer can't draw AppKit-backed views
    /// (drop targets, context menus, scroll views, text fields), so those are left out.
    var islandSnapshot: Bool {
        get { self[SnapshotModeKey.self] }
        set { self[SnapshotModeKey.self] = newValue }
    }
}

/// The island outline. At the top it flares into the bezel with concave fillets, so it reads as
/// part of the screen's edge rather than something stuck on; at the bottom it has generous
/// rounded corners.
struct IslandShape: Shape {
    var earRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(earRadius, bottomRadius) }
        set {
            earRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let ear = max(0, min(earRadius, rect.width / 4, rect.height / 2))
        let left = rect.minX + ear
        let right = rect.maxX - ear
        let bottom = max(0, min(bottomRadius, (right - left) / 2, rect.height - ear))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Left fillet: along the screen edge, then curving down into the body's side.
        path.addArc(tangent1End: CGPoint(x: left, y: rect.minY), tangent2End: CGPoint(x: left, y: rect.minY + ear), radius: ear)
        path.addArc(tangent1End: CGPoint(x: left, y: rect.maxY), tangent2End: CGPoint(x: left + bottom, y: rect.maxY), radius: bottom)
        path.addArc(tangent1End: CGPoint(x: right, y: rect.maxY), tangent2End: CGPoint(x: right, y: rect.maxY - bottom), radius: bottom)
        path.addArc(tangent1End: CGPoint(x: right, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: ear)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

struct IslandRootView: View {
    let model: IslandModel
    @Namespace private var morph
    @State private var lastArea: CGFloat = 0
    @State private var lastKey = ""

    var body: some View {
        let mode = model.mode
        let metrics = model.metrics(for: mode)
        let growing = metrics.area >= lastArea
        // Same presentation resizing (streaming text, a wider timer) or the hover peek: no bounce.
        let sameKey = mode.key == lastKey || (mode == .peek && lastKey == "idle") || (mode == .idle && lastKey == "peek")
        VStack(spacing: model.searchPanelGap) {
            ZStack(alignment: .top) {
                // The music glow lies under the bubbles as well as the island, so it lights the gap
                // between them but never hazes a bubble.
                IslandGlow(model: model, mode: mode, metrics: metrics)
                    .offset(x: metrics.offsetX)
                let bubbles = model.minimalActivities(for: mode)
                let d = model.bubbleDiameter
                let centerY = model.bubbleCenterY(for: mode)
                // A new bubble starts with its centre on the island's side…
                let tuck = model.bubbleGap + d / 2
                // …and is drawn before the island, so it buds out from under that side.
                ForEach(Array(bubbles.enumerated()), id: \.element) { index, activity in
                    MinimalBubble(model: model, activity: activity, diameter: d, morph: morph)
                        .modifier(BubbleOffset(x: model.bubbleCenterX(index, metrics: metrics), y: centerY - d / 2, width: d))
                        // A bubble that changes sides re-buds there instead of sliding across the island.
                        .id(index)
                        .transition(Motion.bud(towardIsland: index == 0 ? -tuck : tuck))
                }
                // Off-centre beside a bubble. Moved as a whole, after its own clip, shadow and hit shape,
                // so nothing is clipped against the centred frame.
                IslandBody(model: model, mode: mode, metrics: metrics, growing: growing, morph: morph)
                    .offset(x: metrics.offsetX)
                if model.privacyBubblesShown(for: mode) {
                    let count = (model.privacy.cameraInUse ? 1 : 0) + (model.privacy.microphoneInUse ? 1 : 0)
                    let p = model.privacyBubbleDiameter
                    PrivacyBubbles(camera: model.privacy.cameraInUse, microphone: model.privacy.microphoneInUse,
                                   diameter: p, gap: model.bubbleGap)
                        .modifier(BubbleOffset(x: model.privacyBubblesCenterX(count: count, mode: mode, metrics: metrics),
                                               y: centerY - p / 2, width: model.privacyBubblesWidth(count: count)))
                        .transition(Motion.crossfade)
                }
            }
            if mode == .expanded(.search) {
                SearchResultsSlot(model: model)
                    .frame(width: metrics.bodyWidth)
                    // Grows out of the island's bottom edge through a blur; leaves the same way.
                    .transition(Motion.dropDown)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Geometry follows the metrics, not just the key, so same-key resizes animate too.
        .animation(Motion.island(growing: growing, sameKey: sameKey), value: metrics)
        .animation(Motion.resolved(Motion.content), value: mode)
        .onChange(of: metrics) {
            lastArea = metrics.area
            // The shape changed; the pointer may now be over (or off) it without having moved.
            DispatchQueue.main.async { model.onLayoutChange?() }
        }
        .onChange(of: mode.key) { lastKey = mode.key }
        .onAppear {
            lastArea = metrics.area
            lastKey = mode.key
        }
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }
}

private struct IslandBody: View {
    let model: IslandModel
    let mode: IslandModel.Mode
    let metrics: IslandMetrics
    let growing: Bool
    let morph: Namespace.ID

    var body: some View {
        let shape = IslandShape(earRadius: metrics.earRadius, bottomRadius: metrics.bottomRadius)
        ZStack(alignment: .top) {
            IslandBackground(shape: shape, open: mode.isExpanded || isAlert,
                             solidHeight: model.geometry.notchSize.height + 10,
                             notchWidth: model.geometry.notchSize.width, notchOffset: -metrics.offsetX)
            content
                .frame(width: metrics.bodyWidth, height: metrics.size.height, alignment: .top)
                // Leans and fades with the fingers during a swipe.
                .modifier(SwipeContentEffect(swipe: model.swipeFeedback))
                .id(mode.key)
                // Old content dissolves through a blur; new content condenses in from the camera,
                // timed to whether the outline is growing or shrinking.
                .transition(Motion.swap(growing: growing))
            if case .expanded(let panel) = mode {
                PageDots(pages: model.pages, current: panel)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(Motion.crossfade)
            }
            ProgressOutline(model: model, mode: mode, metrics: metrics)
        }
        // Animated, but never drawn smaller than the idle island, so no spring can dip into the notch.
        // Pinned to the top of the screen while it animates, and never drawn smaller than the idle
        // island, so no spring can open a gap at the notch.
        // A swipe stretches or squeezes the outline (the content keeps its size and place).
        .modifier(SwipeFrame(swipe: model.swipeFeedback, width: metrics.size.width, height: metrics.size.height,
                             floor: model.metrics(for: .idle).size, offsetX: metrics.offsetX))
        .clipShape(shape)
        .shadow(color: .black.opacity(mode.isExpanded || isAlert ? 0.45 : 0), radius: 20, y: 8)
        // (The music glow behind it is IslandGlow, drawn in IslandRootView under the bubbles too.)
        // Follows a swipe sideways a little, and swells while a click is held on it.
        .modifier(SwipeBodyEffect(swipe: model.swipeFeedback, swellable: mode.swellsOnPress))
        // A display without a real notch has nothing to hide behind when idle.
        .opacity(model.geometry.hasNotch || mode != .idle ? 1 : 0)
        .contentShape(shape)
        .onTapGesture { model.tapped() }
        .modifier(IslandInteractions(model: model))
    }

    private var isAlert: Bool {
        if case .alert = mode { return true }
        return false
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .idle, .peek:
            Color.clear
        case .compact(let activity):
            CompactActivityView(model: model, activity: activity, morph: morph, attached: model.dropsTrailing(mode))
        case .pill(let pill):
            PillView(model: model, pill: pill)
        case .alert(let alert):
            AlertView(model: model, alert: alert)
        case .expanded(let panel):
            ExpandedView(model: model, panel: panel, morph: morph)
        }
    }
}

private extension IslandModel.Mode {
    /// Where a click on the island body is the island's own: not on buttons, fields or the volume slider.
    var swellsOnPress: Bool {
        switch self {
        case .idle, .peek, .compact: true
        case .pill(let pill): pill.id != "volume"
        case .alert, .expanded: false
        }
    }
}

private extension IslandModel {
    func glowsWithMusic(in mode: Mode) -> Bool {
        guard prefs.artworkTint, nowPlaying.artwork != nil, nowPlaying.isPlaying else { return false }
        return mode == .compact(.music) || mode == .expanded(.activity(.music))
    }
}

/// Honor / HyperOS style: music lends the island a soft glow in the album's colour, pulsing with the
/// bass. It takes the island's outline, frame, swipe stretch, nudge and press swell, as it did when
/// it was the island body's background, but it is drawn first, under the bubbles beside the island.
private struct IslandGlow: View {
    let model: IslandModel
    let mode: IslandModel.Mode
    let metrics: IslandMetrics

    var body: some View {
        MusicGlow(model: model, shape: IslandShape(earRadius: metrics.earRadius, bottomRadius: metrics.bottomRadius),
                  visible: model.glowsWithMusic(in: mode), expanded: mode.isExpanded)
            .modifier(SwipeFrame(swipe: model.swipeFeedback, width: metrics.size.width, height: metrics.size.height,
                                 floor: model.metrics(for: .idle).size, offsetX: metrics.offsetX))
            .modifier(SwipeBodyEffect(swipe: model.swipeFeedback, swellable: mode.swellsOnPress))
            .allowsHitTesting(false)
    }
}

/// The island's outline with the stretch of a swipe added to its height. The swipe state is read
/// here, not in `IslandBody`, so a swipe redraws this modifier and nothing else.
private struct SwipeFrame: ViewModifier {
    let swipe: SwipeFeedback
    let width: CGFloat
    let height: CGFloat
    let floor: CGSize
    let offsetX: CGFloat

    func body(content: Content) -> some View {
        content.modifier(IslandFrame(width: width, height: height + swipe.stretch, floor: floor, offsetX: offsetX))
    }
}

/// Content leaning, lifting and fading as the fingers swipe.
private struct SwipeContentEffect: ViewModifier {
    let swipe: SwipeFeedback

    func body(content: Content) -> some View {
        content
            .offset(x: swipe.contentX, y: swipe.contentY)
            .blur(radius: swipe.blur)
            .opacity(1 - swipe.fade)
    }
}

/// The whole island nudged sideways by a swipe, and swelling under a held click.
private struct SwipeBodyEffect: ViewModifier {
    let swipe: SwipeFeedback
    let swellable: Bool

    func body(content: Content) -> some View {
        let swelling = swellable && swipe.pressed && !Motion.reduceMotion
        // The press animation covers the scale only. Tied to `swelling` for the whole island, it
        // would also replace the grow spring whenever a click opens the island.
        content
            .offset(x: swipe.bodyX)
            .animation(swelling ? Motion.pressDown : Motion.pressUp) { view in
                view.scaleEffect(swelling ? Motion.pressSwell : 1, anchor: .top)
            }
    }
}

/// The album-coloured light behind the island. It reads the music levels itself, so only this
/// layer redraws with the beat.
private struct MusicGlow: View {
    let model: IslandModel
    let shape: IslandShape
    let visible: Bool
    let expanded: Bool

    var body: some View {
        let levels = model.audioLevels
        // The bass: the two lowest bands (40-200 Hz), which together span the old single bass band.
        let bass = levels.bands.prefix(2).reduce(0, +) / Float(max(1, min(2, levels.bands.count)))
        let beat = CGFloat(levels.isLive ? 0.6 * bass + 0.4 * levels.loudness : 0.45)
        shape.fill(model.musicTint)
            .blur(radius: expanded ? 28 : 12)
            .offset(y: expanded ? 10 : 4)
            .scaleEffect(1 + (expanded ? 0.03 : 0.06) * beat, anchor: .top)
            .opacity(visible ? (expanded ? 0.22 : 0.14) + 0.4 * beat : 0)
            .animation(Motion.meter, value: beat)
            .animation(Motion.resolved(Motion.content), value: visible)
            .allowsHitTesting(false)
    }
}

/// Solid black where the island meets the camera; when open, it fades into dark Liquid Glass
/// below, so the desktop shows through softly (HyperOS 4's soft-light glass, macOS 27's Siri AI).
private struct IslandBackground: View {
    let shape: IslandShape
    let open: Bool
    let solidHeight: CGFloat
    /// The notch's width, and where its centre is from the island's centre.
    let notchWidth: CGFloat
    let notchOffset: CGFloat
    @Environment(\.islandSnapshot) private var snapshot

    /// How far the black reaches past the notch before it has faded into the glass.
    private static let coreSpread: CGFloat = 8
    private static let coreBlur: CGFloat = 6
    private static let haloSpread: CGFloat = 34
    private static let haloBlur: CGFloat = 30
    /// Drawn this far above the island, so the blur never thins the black along the screen's edge.
    private static let overhang: CGFloat = 60
    /// A thin black edge along the top of the screen, over the glass's own bright rim there.
    private static let rimHeight: CGFloat = 10

    /// macOS 27.3's own island stays opaque black in every presentation — expanded music, volume,
    /// Do Not Disturb and the search field all read as solid black. This app faded to glass as it
    /// opened, which lets the wallpaper through. Opaque matches Apple; to get the glass back:
    ///   defaults write io.github.open-island-for-mac.openisland glassIsland -bool YES
    private var glassIsland: Bool { UserDefaults.standard.bool(forKey: "glassIsland") }
    /// How clear the glass gets away from the notch, and how dark the wide fade around it starts.
    private var veilLow: Double { open && glassIsland ? 0.08 : 1 }
    private var halo: Double { open && glassIsland ? 0.9 : 1 }

    var body: some View {
        ZStack(alignment: .top) {
            if snapshot {
                if open { shape.fill(Color(white: 0.16).opacity(0.92)).transition(.opacity) }
            } else if open, glassIsland {
                // A plain fade: glass that materializes draws its own bright rim and lens bulge as it
                // arrives, which flickers along the top where the island meets the bezel.
                Color.clear
                    .glassEffect(.regular.tint(.black.opacity(0.28)), in: shape)
                    .transition(.opacity)
            }
            if glassIsland {
                // Solid around the camera, then fading into the glass in every direction, so the black
                // gathers toward the notch rather than along the top edge. Measured in points from the
                // notch, so the camera stays covered at every size while the island grows or shrinks.
                shape.fill(Palette.island)
                    .mask(alignment: .top) {
                        ZStack(alignment: .top) {
                            Rectangle().fill(.black.opacity(veilLow))
                            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.25),
                                                   .init(color: .clear, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                                .frame(height: Self.rimHeight)
                            notchBlack(spread: Self.coreSpread, blur: Self.coreBlur)
                            notchBlack(spread: Self.haloSpread, blur: Self.haloBlur)
                                .opacity(halo)
                        }
                    }
            } else {
                // All black, the default: no mask, so nothing extra is drawn on every frame.
                shape.fill(Palette.island)
            }
        }
        .animation(Motion.resolved(Motion.content), value: open)
    }

    /// A soft black block around the notch, reaching `spread` past its sides and bottom.
    private func notchBlack(spread: CGFloat, blur: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: spread + Self.coreSpread, style: .continuous)
            .frame(width: notchWidth + 2 * spread, height: solidHeight + spread + Self.overhang)
            .offset(x: notchOffset, y: -Self.overhang)
            .blur(radius: blur)
    }
}

/// OPPO Fluid Cloud-style progress traced along the island's visible outline (not the top edge,
/// which meets the bezel) in the activity's colour: timers drain, downloads fill.
private struct ProgressOutline: View {
    let model: IslandModel
    let mode: IslandModel.Mode
    let metrics: IslandMetrics

    var body: some View {
        if let (fraction, tint) = progress {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                IslandOutline(earRadius: metrics.earRadius, bottomRadius: metrics.bottomRadius)
                    .trim(from: 0, to: min(1, max(0, fraction(context.date))))
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .shadow(color: tint.opacity(0.7), radius: 3)
                    .animation(.linear(duration: 1), value: fraction(context.date))
            }
            // Fills the island's (floored) frame instead of animating a frame of its own.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            // Leaves before the outline stretches into its new shape.
            .transition(Materialize(blur: 2, scale: 1).animation(Motion.contentOut))
        }
    }

    private var progress: ((Date) -> Double, Color)? {
        guard case .compact(let activity) = mode, activity.tracesProgress else { return nil }
        switch activity {
        case .timer: return ({ model.timer.fractionRemaining(at: $0) }, Palette.timer)
        case .clockTimer: return ({ model.clock.primary?.fractionRemaining(at: $0) ?? 0 }, Palette.timer)
        case .download: return ({ _ in model.downloads.overallFraction }, Palette.accent)
        default: return nil
        }
    }
}

/// The island's outline without its top edge, starting at the left fillet and ending at the right.
private struct IslandOutline: Shape {
    var earRadius: CGFloat
    var bottomRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let ear = max(0, min(earRadius, rect.width / 4, rect.height / 2))
        let left = rect.minX + ear
        let right = rect.maxX - ear
        let bottom = max(0, min(bottomRadius, (right - left) / 2, rect.height - ear))
        var path = Path()
        path.move(to: CGPoint(x: left, y: rect.minY + ear))
        path.addArc(tangent1End: CGPoint(x: left, y: rect.maxY), tangent2End: CGPoint(x: left + bottom, y: rect.maxY), radius: bottom)
        path.addArc(tangent1End: CGPoint(x: right, y: rect.maxY), tangent2End: CGPoint(x: right, y: rect.maxY - bottom), radius: bottom)
        path.addLine(to: CGPoint(x: right, y: rect.minY + ear))
        return path
    }
}

private struct IslandInteractions: ViewModifier {
    let model: IslandModel
    @Environment(\.islandSnapshot) private var snapshot

    func body(content: Content) -> some View {
        if snapshot {
            content
        } else {
            content
                .contextMenu { IslandContextMenu(model: model) }
                .onDrop(of: [.fileURL], isTargeted: Binding(get: { model.dropTargeted },
                                                            set: { model.setDropTargeted($0) })) { providers in
                    model.handleDrop(providers)
                }
        }
    }
}

/// A green camera and an orange microphone in black circles beside the island, as in Apple's:
/// the glyph says what is in use. The circles are a little smaller than an activity's bubble, and
/// unlike one they leave the island as it is: they are indicators, not activities.
private struct PrivacyBubbles: View {
    let camera: Bool
    let microphone: Bool
    let diameter: CGFloat
    let gap: CGFloat

    var body: some View {
        HStack(spacing: gap) {
            if camera { bubble("video.fill", Palette.camera) }
            if microphone { bubble("mic.fill", Palette.microphone) }
        }
        .help([camera ? "Camera in use" : nil, microphone ? "Microphone in use" : nil].compactMap { $0 }.joined(separator: ", "))
    }

    private func bubble(_ symbol: String, _ color: Color) -> some View {
        ZStack {
            Circle().fill(Palette.island)
            Image(systemName: symbol)
                .font(.system(size: diameter * 0.46, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: diameter, height: diameter)
    }
}

/// Moves a bubble (or a row of them, `width` wide) so its centre is `x` from the notch's centre and
/// its top `y` below the screen's edge. Layout rounds a view's place to the pixel grid before an
/// offset is added, so a 27.5 pt circle centred in the window (on a quarter point) landed half a
/// point off. It sits at the start of a whole-point frame instead, which centres on the grid, and
/// the offset makes up the difference.
private struct BubbleOffset: ViewModifier {
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat

    func body(content: Content) -> some View {
        let slot = width.rounded(.up)
        content
            .frame(width: slot, alignment: .leading)
            .offset(x: x + (slot - width) / 2, y: y)
    }
}

/// The detached circle for a second running activity.
private struct MinimalBubble: View {
    let model: IslandModel
    let activity: IslandModel.Activity
    let diameter: CGFloat
    let morph: Namespace.ID

    var body: some View {
        ZStack {
            Circle().fill(Palette.island)
            MinimalActivityView(model: model, activity: activity, diameter: diameter)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .onTapGesture { model.open(.activity(activity)) }
        .contextMenu {
            if activity == .timer {
                Button("Add 1 Minute") { model.timer.add(60) }
            }
            Button("Hide \(activity.title)") { model.hide(activity) }
        }
    }
}


/// HyperOS-style hint that there are more pages (activities, Home). It lives outside the content
/// swap, so the active capsule slides from page to page instead of being rebuilt.
private struct PageDots: View {
    let pages: [IslandModel.Panel]
    let current: IslandModel.Panel

    var body: some View {
        if pages.count > 1, pages.contains(current) {
            HStack(spacing: Space.xs) {
                ForEach(pages, id: \.self) { page in
                    Capsule()
                        .fill(page == current ? Palette.textPrimary : Palette.textTertiary)
                        .frame(width: page == current ? 12 : 5, height: 5)
                }
            }
            .padding(.bottom, Space.s - 2)
            .animation(Motion.resolved(Motion.content), value: current)
        }
    }
}

struct IslandContextMenu: View {
    let model: IslandModel

    var body: some View {
        // Apple's Mac island: Control-click an activity and choose Hide. It works on the open
        // activity too, which is what the pointer usually finds when the island opens on hover.
        let hideable: IslandModel.Activity? = switch model.mode {
        case .compact(let activity), .expanded(.activity(let activity)): activity
        default: nil
        }
        // The island's own timer (not Clock's, which Island can't change), whatever the island shows:
        // the open timer has no +1 minute button, as Apple's hasn't.
        let timerActive = model.timer.isActive
        if timerActive {
            Button("Add 1 Minute") { model.timer.add(60) }
        }
        if let activity = hideable {
            Button("Hide \(activity.title)") { model.hide(activity) }
        }
        if model.hasHiddenActivities {
            Button("Show Hidden Activities") { model.showHiddenActivities() }
        }
        if timerActive || hideable != nil || model.hasHiddenActivities {
            Divider()
        }
        Button("Search…") { model.open(.search) }
        Menu("Start Timer") {
            ForEach([1, 5, 10, 25], id: \.self) { minutes in
                Button("\(minutes) minutes") { model.timer.start(minutes: minutes) }
            }
        }
        Button(model.stopwatch.isActive ? "Reset Stopwatch" : "Start Stopwatch") {
            model.stopwatch.isActive ? model.stopwatch.reset() : model.stopwatch.start()
        }
        Button("Shelf") { model.open(.shelf) }
        Divider()
        Button("Settings…") { model.openSettings() }
        Button("Quit Open Island") { NSApp.terminate(nil) }
    }
}
