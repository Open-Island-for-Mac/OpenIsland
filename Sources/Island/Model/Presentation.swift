import SwiftUI

/// A short system pill: glyph (and optional label) left of the notch, status right of it.
/// Like the iPhone's "AirPods connected" or charging indicator. Services build these as data;
/// the island renders them. A pill with the same `id` replaces the one showing.
struct Pill: Identifiable, Equatable {
    enum Glyph: Equatable {
        /// No glyph: the title starts at the island's end, as Apple's "Charging" does.
        case none
        case symbol(String, tint: Color)
        case dot(Color)
        case appIcon(bundleID: String)
        case file(URL)
    }

    enum Accessory: Equatable {
        case none
        case text(String, tint: Color)
        case level(Double, tint: Color)              // a capsule meter, 0...1
        /// The percent (or `label` in its place), then the battery, in the tone's colours.
        case battery(percent: Int, tone: BatteryTone, label: String? = nil)
        case progress(Double, tint: Color)           // a small ring, 0...1
        case symbol(String, tint: Color)
    }

    let id: String
    var glyph: Glyph
    /// Text next to the glyph. Nil makes a narrow HUD (glyph and accessory only).
    var title: String?
    var accessory: Accessory = .none
    var duration: TimeInterval = 2.5

    /// A battery pill in Apple's charging-pill grammar: the title alone on the left (white), the
    /// percent and the battery on the right, coloured by the level and state. A `label` ("Off")
    /// stands in for the percent.
    static func battery(_ title: String, id: String = "battery", percent: Int, tone: BatteryTone,
                        label: String? = nil, duration: TimeInterval = 2.5) -> Pill {
        Pill(id: id, glyph: .none, title: title, accessory: .battery(percent: percent, tone: tone, label: label),
             duration: duration)
    }
}

/// A larger alert with up to two actions, shaped like the Mac Dynamic Island's AirDrop request.
struct IslandAlert: Identifiable, Equatable {
    struct Action {
        enum Role { case normal, primary, destructive }
        let title: String
        var role: Role = .normal
        /// In a capsule alert the action is a round button holding this symbol, its glyph in `tint`
        /// on a `fill` disc (white on grey when they are nil).
        var symbol: String? = nil
        var tint: Color? = nil
        var fill: Color? = nil
        let perform: @MainActor () -> Void
    }

    /// `standard` is the AirDrop-style panel; `capsule` is Apple's one-row timer alert: a large
    /// title on the left and round buttons on the right, in the open timer's hung capsule.
    enum Style { case standard, capsule }

    let id: String
    var glyph: Pill.Glyph
    var title: String
    var subtitle: String
    var primary: Action?
    var secondary: Action?
    /// Nil keeps the alert up until the user acts.
    var duration: TimeInterval? = 12
    var style: Style = .standard
    var titleTint: Color = Palette.textPrimary

    static func == (lhs: IslandAlert, rhs: IslandAlert) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.subtitle == rhs.subtitle && lhs.glyph == rhs.glyph
            && lhs.style == rhs.style
    }
}
