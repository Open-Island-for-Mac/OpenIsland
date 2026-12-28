import AppKit
import SwiftUI

// Design tokens. Every spacing, radius, colour, type style and duration in the views comes
// from here, following the owner's UI system (4 pt spacing scale, radius scale, nested-radius
// rule, the system face, role-based weights) mapped onto Apple's Liquid Glass APIs.

enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
    static let xxxl: CGFloat = 32
}

enum Radius {
    static let xs: CGFloat = 8     // small chips, artwork in compact
    static let sm: CGFloat = 12    // rows, small cards
    static let md: CGFloat = 16    // cards
    static let lg: CGFloat = 20    // panels
    static let xl: CGFloat = 28    // large panels, the glass results panel
    static let island: CGFloat = 36

    /// Nested-radius rule: an inner shape's radius is the outer radius minus the padding between them.
    static func inner(_ outer: CGFloat, padding: CGFloat) -> CGFloat { max(0, outer - padding) }

    /// Album art and app-style tiles: Apple's artwork corner ratio.
    static func artwork(_ size: CGFloat) -> CGFloat { (size * 0.22).rounded() }
}

/// One geometry system for the island, so every corner and margin relates to the outline
/// (Apple's Live Activity guidance: even margins, concentric corners).
enum Layout {
    /// Collapsed states clear the hardware notch by at least this much on each side.
    static let notchMargin: CGFloat = 10
    /// Top fillets that curve the island out into the bezel, so it grows out of the screen edge.
    static let collapsedEar: CGFloat = 8
    static let openEar: CGFloat = 14
    /// Content in collapsed states sits this far from the island's ends.
    static let collapsedInset: CGFloat = 10
    /// Leading glyphs (artwork, rings, icons) in collapsed states share one frame.
    static let compactGlyph: CGFloat = 24
    /// Album art in the compact island: Apple's rounded square, inset `collapsedInset` from the end
    /// and centred top to bottom, as on an iPhone 15 Pro (22.8 pt there, scaled to the notch).
    static let compactArt: CGFloat = 21
    /// A collapsed island's ends are half-circles, so a glyph is concentric with them only when
    /// it is centred in that end: the same inset from the top, the bottom and the side.
    static func capInset(height: CGFloat) -> CGFloat { max(0, (height - compactGlyph) / 2) }
    /// Open states share one bottom corner radius (the top is flush with the screen)…
    static let openRadius: CGFloat = 36
    /// …and one inset on every side of their content.
    static let openInset: CGFloat = Space.l
    /// Cards inside an open island: concentric with it.
    static let cardRadius: CGFloat = Radius.inner(openRadius, padding: openInset)
    /// Rows and tiles inside a card with `Space.s` padding.
    static let rowRadius: CGFloat = Radius.inner(cardRadius, padding: Space.s)
    /// Height of buttons in open states.
    static let buttonHeight: CGFloat = 32

    // Now Playing, open: Apple's boxier panel (an iPhone 15 Pro's, scaled to the notch). It has no
    // band; the art sits beside the camera and everything below keeps to these numbers.
    /// The art's side and its inset from the panel's left edge.
    static let nowPlayingArt: CGFloat = 60
    static let nowPlayingInset: CGFloat = 20
    /// The panel's height, band included.
    static let nowPlayingHeight: CGFloat = 190
    /// Its bottom corners only (Apple's 44 pt scaled); every other open state keeps `openRadius`.
    static let nowPlayingRadius: CGFloat = 40
    /// The panel's width: Apple's 372 pt, or wider so the art keeps `notchMargin` clear of a wider notch.
    static func nowPlayingWidth(notch: CGFloat) -> CGFloat {
        max(372, notch + 2 * (nowPlayingInset + nowPlayingArt + notchMargin))
    }

    // Timers: Apple's Clock activity on an iPhone 15 Pro. Compact at its own size (the compact
    // islands are within 2% of the iPhone's), open and the finished alert scaled to the notch (0.911).
    /// The compact dial's outer diameter and line: drawn inside the 24 pt glyph frame, so it is
    /// concentric with the island's end, 8.25 pt from its top, bottom and side as on the iPhone.
    static let timerDial: CGFloat = 21
    static let timerDialLine: CGFloat = 2.4
    /// An open timer and its finished alert are one row: a capsule hung from the top edge, this
    /// tall, whose bottom corners are its semicircle ends (Apple's 88 pt capsule, scaled).
    static let timerCapsuleHeight: CGFloat = 80
    /// Apple's flat round buttons in that row, `Space.s` apart, `openInset` from the end.
    static let timerButton: CGFloat = 46
    /// From the alert's far end to its title.
    static let timerTextInset: CGFloat = 30
    /// From the open timer's far end to its countdown: Apple's 29.7 pt to the ink, less the digits'
    /// own side bearing at 42 pt.
    static let timerDigitsInset: CGFloat = 26
    /// From the compact timer's end to its countdown: Apple's 9.4 pt to the ink, less the digits'
    /// side bearing at 15.5 pt (`collapsedInset` put the ink 11.5 pt in).
    static let timerCompactInset: CGFloat = 8
    /// A Clock timer's name beside the countdown widens the island up to this, then truncates.
    static let timerLabelMax: CGFloat = 180

    // Two at once: the iPhone 15 Pro's detached bubble, scaled to the notch (0.911).
    /// From the island's side to a bubble, and between neighbouring bubbles (Apple's 7.8 pt).
    static let bubbleGap: CGFloat = 7
    /// Room left between a bubble and the screen's top edge. Apple's bubble is as tall as the island,
    /// but the Mac island hangs from the edge, so a circle that tall would touch it.
    static let bubbleClearance: CGFloat = 3

    // Battery pills: Apple's charging pill on an iPhone 15 Pro, scaled to the notch (0.914). The
    // title stands alone on the left; the percent and the battery sit on the right.
    /// Each wing: Apple's 102 pt scaled (93), plus room for "100%" and the battery to keep
    /// `notchMargin` clear. Fixed, so 99% becoming 100% doesn't move the island; a longer title widens it.
    static let batteryPillWing: CGFloat = 97
    /// From the pill's end to a title with no glyph before it (Apple's 12.9 pt to the ink, scaled to
    /// 11.8, less the first letter's side bearing).
    static let pillTextInset: CGFloat = 11.5
    /// The battery's height in a pill (Apple's 17.3 pt, scaled to 15.8; at 15.5 it sits on whole
    /// pixels, centred in the notch-high pill).
    static let batteryHeight: CGFloat = 15.5
}

enum Palette {
    static let island = Color.black
    static let textPrimary = Color.white
    static let textSecondary = Color(red: 0.631, green: 0.631, blue: 0.651)   // #a1a1a6
    static let textTertiary = Color(red: 0.525, green: 0.525, blue: 0.545)    // #86868b, decoration only
    static let fillSubtle = Color.white.opacity(0.08)    // tracks, quiet chips
    static let fillRaised = Color.white.opacity(0.13)    // selected rows, pressed chips
    static let hairline = Color.white.opacity(0.08)
    static let accent = Color(red: 0.239, green: 0.608, blue: 1.0)            // #3D9BFF text/links on dark
    static let accentFill = Color(red: 0.0, green: 0.443, blue: 0.890)        // #0071e3 solid fills
    static let success = Color(red: 0.204, green: 0.780, blue: 0.349)         // #34c759
    static let warning = Color(red: 1.0, green: 0.584, blue: 0.0)             // #ff9500
    static let danger = Color(red: 1.0, green: 0.231, blue: 0.188)            // #ff3b30
    static let dangerText = Color(red: 1.0, green: 0.412, blue: 0.380)        // #FF6961
    /// Apple's secondary label grey on black (secondaryLabel, #8D8D93), as the iPhone's island
    /// draws an artist name or a time label. `textSecondary` stays for everything else.
    static let labelSecondary = Color(.sRGB, red: 0.553, green: 0.553, blue: 0.576)   // #8D8D93
    /// Now Playing's progress bar, neutral as the iPhone's: Apple's label colour (#EBEBF5) at 15.5%
    /// for the track and 65.5% for the part played, #242426 and #9A9AA0 on black (measured #252527
    /// and #9B9CA1). As opacities they also sit right on the glass island.
    static let scrubTrack = Color(.sRGB, red: 0.922, green: 0.922, blue: 0.961).opacity(0.155)
    /// Drawn over the track, so 59.2%: together they make exactly 65.5% on any background,
    /// (0.655 - 0.155) / (1 - 0.155).
    static let scrubFill = Color(.sRGB, red: 0.922, green: 0.922, blue: 0.961).opacity(0.5917)
    /// Timers and the stopwatch: Apple's Clock orange (systemOrange dark, #FF9F0A) as an iPhone 15 Pro
    /// draws it in its island's timer ring, measured colour-managed to sRGB. Also the progress trace
    /// along a compact timer's lower edge.
    static let timer = Color(.sRGB, red: 0.980, green: 0.631, blue: 0.086)     // #FAA116
    /// The orange-tinted disc behind a timer's pause/play and repeat glyphs (about the orange at 10%
    /// in linear light; one sRGB opacity can't reproduce it, so it is a literal).
    static let timerFill = Color(.sRGB, red: 0.349, green: 0.200, blue: 0.063) // #593310
    /// The spent part of a timer's dial: a little brighter than `timerFill`.
    static let timerTrack = Color(.sRGB, red: 0.361, green: 0.239, blue: 0.086) // #5C3D16
    /// Apple's flat grey disc behind a white glyph (a timer's X): white at 20% (#333333 on black).
    static let controlFill = Color.white.opacity(0.2)
    /// Siri AI on macOS 27, from the Siri AI app's own glow shader (CampoUIInternal, glow_v1) and
    /// its icon: graphite-and-silver glass with a near-white core, crossed by a thin prismatic
    /// caustic, cool blue on one side and warm amber on the other. (The many-coloured violet and
    /// pink light is the previous Siri.)
    static let siriCore = Color(.sRGB, red: 1.0, green: 0.975, blue: 0.93)      // #FFF9ED
    static let siriNeutral = Color(.sRGB, red: 0.45, green: 0.5, blue: 0.5)     // #738080
    static let siriBlue = Color(.sRGB, red: 0.0, green: 0.3, blue: 1.0)         // #004DFF
    static let siriWarm = Color(.sRGB, red: 1.0, green: 0.3, blue: 0.1)         // #FF4D1A
    /// The caustic as a closed loop, for rims.
    static let spectrumLoop: [Color] = [siriBlue, siriCore, siriWarm, siriCore, siriBlue]

    /// Siri AI's light at a point `p` (radians along its path) and time `t` (seconds), as Apple's
    /// shader mixes it: three lobes, warm, blue and neutral, breathing out of step, pulled toward
    /// the white core by `core` (0…1).
    static func siriLight(at p: Double, time t: Double, core: Double) -> Color {
        let warm = abs(cos(t + 0.7 * p)), cool = abs(sin(2 * t + 0.8 * p)), neutral = abs(sin(1.56 * t + p))
        var r = warm + 0.45 * neutral
        var g = 0.3 * warm + 0.3 * cool + 0.5 * neutral
        var b = 0.1 * warm + cool + 0.5 * neutral
        let peak = max(r, g, b, 0.001)
        r /= peak; g /= peak; b /= peak
        return Color(.sRGB, red: r + (1 - r) * core, green: g + (0.975 - g) * core, blue: b + (0.93 - b) * core)
    }
    static let camera = success
    static let microphone = warning
}

/// A battery's colours by its level and state, as Apple's island draws its charging pill (an iPhone
/// 15 Pro's, red at 18% while charging) and iOS colours a battery: yellow in Low Power Mode, else
/// red at 20% or less (even while charging), else green while charging, else white. The percent is
/// drawn in `text`. The battery's fill is a little lighter than the text and lightens again from
/// its left end to its right (12% and 23% of the way to white), over a dim `track` of the same hue
/// (the fill's left colour at 26% over white at 18%), which also colours the nub.
/// The red is measured in Display P3. The green and yellow (iOS's dark systemGreen and
/// systemYellow) are lightened the same way, but no screenshot shows them, so they are inferred.
enum BatteryTone: Equatable {
    case plain, low, charging, lowPower

    init(percent: Int, charging: Bool, lowPower: Bool) {
        self = lowPower ? .lowPower : percent <= 20 ? .low : charging ? .charging : .plain
    }

    var text: Color {
        switch self {
        case .plain: Palette.textPrimary
        case .low: Color(.displayP3, red: 0.914, green: 0.247, blue: 0.271)      // P3 #E93F45, measured
        case .charging: Color(.sRGB, red: 0.188, green: 0.820, blue: 0.345)      // #30D158
        case .lowPower: Color(.sRGB, red: 1.0, green: 0.839, blue: 0.039)        // #FFD60A
        }
    }

    /// The fill's colour at its left end and at its right end.
    var fill: (leading: Color, trailing: Color) {
        switch self {
        case .plain: (Palette.textPrimary, Palette.textPrimary)
        case .low: (Color(.displayP3, red: 0.929, green: 0.337, blue: 0.357),   // P3 #ED565B, measured
                    Color(.displayP3, red: 0.933, green: 0.416, blue: 0.467))   // P3 #EE6A77, measured
        case .charging: (Color(.sRGB, red: 0.286, green: 0.841, blue: 0.424),   // #49D76C
                         Color(.sRGB, red: 0.375, green: 0.861, blue: 0.496))   // #60DC7E
        case .lowPower: (Color(.sRGB, red: 1.0, green: 0.859, blue: 0.155),     // #FFDB27
                         Color(.sRGB, red: 1.0, green: 0.876, blue: 0.260))     // #FFDF42
        }
    }

    var track: Color {
        switch self {
        case .plain: Color(.sRGB, white: 0.4)                                    // #666666
        case .low: Color(.displayP3, red: 0.380, green: 0.224, blue: 0.224)      // P3 #613939, measured
        case .charging: Color(.sRGB, red: 0.210, green: 0.357, blue: 0.247)     // #365B3F
        case .lowPower: Color(.sRGB, red: 0.399, green: 0.361, blue: 0.175)     // #665C2D
        }
    }
}

/// A colour role that can be saved to disk (search results remembered for Home).
enum Tint: String, Codable, Sendable {
    case accent, timer, success, warning, danger, secondary, indigo, teal

    var color: Color {
        switch self {
        case .accent: Palette.accent
        case .timer: Palette.timer
        case .success: Palette.success
        case .warning: Palette.warning
        case .danger: Palette.dangerText
        case .secondary: Palette.textSecondary
        case .indigo: Color(red: 0.55, green: 0.52, blue: 1.0)
        case .teal: Color(red: 0.35, green: 0.83, blue: 0.85)
        }
    }
}

/// Role-based type for the island, on the system face (SF Pro, the default design), as Apple's own
/// Dynamic Island sets it. Weights follow the role, never a bare number. Only the island uses
/// these; the app window keeps its own system styles.
enum Typo {
    enum Role {
        case read, small, tap, title, hero
        var weight: Font.Weight {
            switch self {
            case .read, .small: .regular
            case .tap: .semibold
            case .title, .hero: .bold
            }
        }
    }

    static func font(_ size: CGFloat, _ role: Role) -> Font {
        .system(size: size, weight: role.weight)
    }

    static let caption = font(11, .small)
    static let footnote = font(12, .small)
    static let body = font(13, .read)
    static let label = font(13, .tap)
    static let callout = font(14, .tap)
    static let headline = font(15, .title)
    static let title = font(17, .title)
    static let display = font(28, .title)
    static let hero = font(40, .hero)

    // Timers, as Apple's Clock activity sets them (matched against SF Pro renders of an iPhone 15
    // Pro's island). Apple uses Medium and Light here, which no role above has.
    /// The compact countdown.
    static let timeCompact = Font.system(size: 15.5, weight: .medium).monospacedDigit()
    /// The open timer's name ("Timer", or a Clock timer's own), on the countdown's baseline.
    static let timeLabel = Font.system(size: 15.5, weight: .medium)
    /// The open timer's countdown. Tabular, so the seconds tick in place.
    static let timeLarge = Font.system(size: 42, weight: .light).monospacedDigit()
    /// A capsule alert's title ("Timer" when one finishes).
    static let alertTitleLarge = Font.system(size: 27, weight: .medium)

    // Battery pills, as Apple's charging pill sets them (15 pt on an iPhone 15 Pro, scaled to 13.5).
    /// The title on the left ("Charging"), lighter than the other pills' titles.
    static let pillTitle = font(13.5, .read)
    /// The percent on the right, heavier than its title. Proportional digits, as Apple's.
    static let pillValue = font(13.5, .tap)
    /// Its % sign: smaller, on the digits' baseline (Apple's is 0.86 of the digits).
    static let pillUnit = font(11.6, .tap)
}

/// One motion language for the island, after macOS 27's Liquid Glass: things grow out of the
/// camera with a little life, shrink back without ever dipping inside the notch, and content
/// dissolves through a soft blur instead of popping. Every curve and duration lives here.
/// Everything below compiles on the macOS 26.0 deployment target; the macOS 27.2 SDK adds no
/// motion or glass API, so nothing needs `if #available(macOS 27, *)`.
enum Motion {
    // MARK: Island geometry

    /// The island growing into a new presentation (idle/compact -> pill, alert, expanded).
    /// A restrained bounce (HIG: well under 0.3); outward overshoot only.
    static let grow = Animation.spring(duration: 0.5, bounce: 0.18)
    /// The island shrinking. Critically damped, so from rest it never passes its target;
    /// `IslandFrame` adds a hard floor for interrupted, high-velocity cases.
    static let shrink = Animation.spring(duration: 0.42, bounce: 0)
    /// Same presentation, new size (voice transcript, streaming answer, wider timer, hover peek).
    static let resize = Animation.smooth(duration: 0.36)

    // MARK: Content inside the island

    /// Values changing in place: volume level, page dots, glass tint, highlight states.
    static let content = Animation.smooth(duration: 0.28)
    /// Old content leaving: quick and blurred, never an opacity pop.
    static let contentOut = Animation.smooth(duration: 0.2)
    /// New content while the island grows: just after the outline starts moving.
    static let contentInGrowing = Animation.smooth(duration: 0.32).delay(0.06)
    /// New content while the island shrinks: once the outline has nearly settled, so the closing
    /// shape never clips it.
    static let contentInShrinking = Animation.smooth(duration: 0.26).delay(0.14)
    /// Rows, tiles and results entering, leaving or reordering.
    static let list = Animation.spring(duration: 0.32, bounce: 0.08)
    /// Delay between neighbouring tiles/rows when a list appears with its panel.
    static let stagger: Double = 0.03

    // MARK: Feedback

    /// Hover highlights and a moving selection. A spring, so rapid in/out retargets smoothly.
    static let hover = Animation.spring(duration: 0.2, bounce: 0)
    /// Press down: immediate. Release: a small spring back.
    static let pressDown = Animation.spring(duration: 0.12, bounce: 0)
    static let pressUp = Animation.spring(duration: 0.28, bounce: 0.2)
    /// Pressed controls (label and glass together) scale to this.
    static let pressScale: CGFloat = 0.96
    /// The island itself swells by this much while a click is held on it (a community pattern,
    /// not Apple's), and returns with `pressUp`.
    static let pressSwell: CGFloat = 1.05
    /// While fingers are swiping the island: each event retargets this short interactive spring
    /// (Apple's own defaults from WWDC24 "Enhance your UI animations and transitions").
    static let swipeTrack = Animation.interactiveSpring(response: 0.15, dampingFraction: 0.86)
    /// Letting go: a normal spring with a little bounce (about 80% damping, as WWDC18 "Designing
    /// Fluid Interfaces" suggests for a gesture that carries momentum).
    static let swipeRelease = Animation.spring(duration: 0.4, bounce: 0.2)

    // MARK: Text, numbers, symbols, meters

    /// Rolling digits: countdowns, percentages.
    static let number = Animation.smooth(duration: 0.3)
    /// Text changing in place: status lines, a streaming transcript or answer.
    static let text = Animation.smooth(duration: 0.24)
    /// SF Symbol swaps (play/pause, flag/reset, mute): magic replace, falling back to down-up.
    static let symbolSwap: ContentTransition = .symbolEffect(.replace.magic(fallback: .downUp))
    /// The animation that carries a symbol swap (content transitions need an animated transaction).
    static let symbol = Animation.smooth(duration: 0.3)
    /// Live meters (mic level, volume bar): fast, damped, retargets every sample without stutter.
    static let meter = Animation.interactiveSpring(duration: 0.16, extraBounce: -0.15)

    // MARK: Glow and windows

    static let glowIn = Animation.smooth(duration: 0.55)
    static let glowOut = Animation.smooth(duration: 0.7)
    /// Settings panes and other in-window swaps.
    static let pane = Animation.smooth(duration: 0.22)
    /// How long torn-down content must stay alive for its exit to play (search results, glow window).
    static let teardownDelay: Duration = .milliseconds(450)

    // MARK: Reduce Motion

    @MainActor static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Under Reduce Motion the island still has to change size, but quickly and without springs.
    static let reduced = Animation.easeInOut(duration: 0.2)

    /// The animation for an island geometry change.
    /// - growing: the new outline is larger (by area) than the old one.
    /// - sameKey: the presentation is unchanged and only its size moved (streaming text, peek).
    @MainActor static func island(growing: Bool, sameKey: Bool) -> Animation {
        if reduceMotion { return reduced }
        if sameKey { return resize }
        return growing ? grow : shrink
    }

    /// Any token, replaced by a short plain ease under Reduce Motion.
    @MainActor static func resolved(_ animation: Animation) -> Animation {
        reduceMotion ? reduced : animation
    }

    // MARK: Transitions

    /// Content swap inside the island (every `.id(mode.key)` change). The removal is the same in
    /// both directions because SwiftUI plays the removed view's last transition; only the
    /// insertion knows whether the island is growing.
    @MainActor static func swap(growing: Bool) -> some Transition {
        AsymmetricTransition(
            // Gentle, so the band beside the camera doesn't smear while the outline is moving.
            insertion: Materialize(blur: 5, scale: growing ? 0.97 : 1.02, anchor: .top)
                .animation(growing ? contentInGrowing : contentInShrinking),
            removal: Materialize(blur: 4, scale: 0.98, anchor: .top)
                .animation(contentOut))
    }

    /// Something changing inside the current content (a voice phase, results <-> answer, a glyph).
    @MainActor static var crossfade: some Transition {
        AsymmetricTransition(insertion: Materialize(blur: 8, scale: 0.98, anchor: .top).animation(content.delay(0.04)),
                             removal: Materialize(blur: 6, scale: 1, anchor: .top).animation(contentOut))
    }

    /// Part of the content leaving or returning while the rest stays put (a compact island's trailing
    /// side, as a bubble takes it): `crossfade`'s blur and timing without its scale. Even at rest a
    /// scale effect adds a rounding step, which would nudge the part by a pixel.
    @MainActor static var defocus: some Transition {
        AsymmetricTransition(insertion: Defocus(blur: 8).animation(content.delay(0.04)),
                             removal: Defocus(blur: 6).animation(contentOut))
    }

    /// Rows and tiles entering a list: rise 6 pt out of a blur.
    @MainActor static var listInsert: some Transition {
        AsymmetricTransition(insertion: Rise(distance: 6, blur: 4).animation(list),
                             removal: Materialize(blur: 4, scale: 0.98, anchor: .center).animation(contentOut))
    }

    /// The search results panel: grows out of the island's bottom edge once the island has moved.
    @MainActor static var dropDown: some Transition {
        AsymmetricTransition(insertion: Materialize(blur: 12, scale: 0.92, anchor: .top).animation(contentInGrowing.delay(0.06)),
                             // Gone quickly, before the island has folded away above it.
                             removal: Materialize(blur: 6, scale: 0.98, anchor: .top).animation(.easeOut(duration: 0.12)))
    }

    /// A detached bubble budding off the island's side; `towardIsland` is the x offset back to
    /// the island's edge (negative for the right-hand bubble).
    @MainActor static func bud(towardIsland: CGFloat) -> some Transition {
        AsymmetricTransition(insertion: Bud(offsetX: towardIsland).animation(grow),
                             removal: Bud(offsetX: towardIsland).animation(shrink))
    }
}

/// Blur + scale + opacity: the Liquid Glass "materialize" look for ordinary (non-glass) views.
struct Materialize: Transition {
    var blur: CGFloat = 10
    var scale: CGFloat = 0.95
    var anchor: UnitPoint = .center

    func body(content: Content, phase: TransitionPhase) -> some View {
        let still = phase.isIdentity || Motion.reduceMotion
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .blur(radius: still ? 0 : blur)
            .scaleEffect(still ? 1 : scale, anchor: anchor)
    }
}

/// Blur + opacity only, so the view keeps its exact place at rest.
struct Defocus: Transition {
    var blur: CGFloat = 6

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .blur(radius: phase.isIdentity || Motion.reduceMotion ? 0 : blur)
    }
}

/// Opacity + blur + a short rise, for list rows and tiles.
struct Rise: Transition {
    var distance: CGFloat = 6
    var blur: CGFloat = 4

    func body(content: Content, phase: TransitionPhase) -> some View {
        let still = phase.isIdentity || Motion.reduceMotion
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .blur(radius: still ? 0 : blur)
            .offset(y: still ? 0 : distance)
    }
}

/// A bubble emerging from, or folding back into, the island's side.
struct Bud: Transition {
    var offsetX: CGFloat

    func body(content: Content, phase: TransitionPhase) -> some View {
        let still = phase.isIdentity || Motion.reduceMotion
        content
            .scaleEffect(still ? 1 : 0.35)
            .offset(x: still ? 0 : offsetX)
            .blur(radius: still ? 0 : 3)
            .opacity(phase.isIdentity ? 1 : 0)
    }
}

/// The island's frame, animated, but never drawn smaller than the notch cover whatever an
/// interrupted spring does. Replaces `.frame(width: metrics.size.width, height: metrics.size.height)`.
struct IslandFrame: ViewModifier, Animatable {
    var width: CGFloat
    var height: CGFloat
    let floor: CGSize
    /// How far the island is drawn off the notch's centre (negative is left), as `IslandMetrics.offsetX`.
    /// The frame is centred there, so it must be wider by twice that to still reach both idle edges.
    var offsetX: CGFloat = 0

    nonisolated var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(width, height), offsetX) }
        set { width = newValue.first.first; height = newValue.first.second; offsetX = newValue.second }
    }

    func body(content: Content) -> some View {
        // Top-aligned: centring here let content that arrives at its final size push the island
        // down for the first frames, uncovering the notch.
        content.frame(width: max(floor.width + 2 * abs(offsetX), width), height: max(floor.height, height), alignment: .top)
    }
}

/// Staggered entrance for tiles and rows that appear together with their panel (children of an
/// inserted subtree don't run their own transitions, so this runs on appear instead).
struct StaggeredAppear: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.islandSnapshot) private var snapshot

    func body(content: Content) -> some View {
        let visible = shown || snapshot
        content
            .opacity(visible ? 1 : 0)
            .blur(radius: visible || reduceMotion ? 0 : 4)
            .offset(y: visible || reduceMotion ? 0 : 6)
            .onAppear {
                withAnimation(Motion.list.delay(0.08 + Motion.stagger * Double(index))) { shown = true }
            }
    }
}

extension View {
    func staggeredAppear(_ index: Int) -> some View { modifier(StaggeredAppear(index: index)) }
}
