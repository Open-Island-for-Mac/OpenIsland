import SwiftUI

// Shared controls. Buttons are Liquid Glass (interactive, lightly tinted); one solid accent
// primary per area. The island's open states fade from black into glass, so the glass
// controls sit on glass rather than stacking glass on an opaque panel.

/// A quiet tinted capsule: the default button.
struct GlassPill<Label: View>: View {
    var tint: Color = .white
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            label()
                .font(Typo.label)
                .foregroundStyle(tint == .white ? Palette.textPrimary : tint)
                .padding(.horizontal, Space.m)
                .frame(minHeight: Layout.buttonHeight)
                .contentShape(Capsule())
                // Inside the label, so the press scales the glass with its text.
                .islandGlass(.regular.tint(tint == .white ? nil : tint.opacity(0.3)).interactive(),
                             fallback: tint == .white ? Palette.fillRaised : tint.opacity(0.2), in: Capsule())
        }
        .buttonStyle(PressStyle())
    }
}

/// The one solid primary action in an area.
struct PrimaryPill<Label: View>: View {
    var fill: Color = Palette.accentFill
    var foreground: Color = .white
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            label()
                .font(Typo.label)
                .foregroundStyle(foreground)
                .padding(.horizontal, Space.l)
                .frame(minHeight: Layout.buttonHeight)
                .background(Capsule().fill(fill))
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
    }
}

/// A round button holding one SF Symbol; `prominent` makes it the area's solid primary.
struct GlassCircle: View {
    let symbol: String
    var size: CGFloat = 34
    var tint: Color = .white
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(prominent ? .black : (tint == .white ? Palette.textPrimary : tint))
                .contentTransition(Motion.symbolSwap)
                .animation(Motion.symbol, value: symbol)
                .frame(width: size, height: size)
                .background { if prominent { Circle().fill(tint) } }
                .contentShape(Circle())
                .islandGlass(prominent ? .identity : .regular.tint(tint == .white ? nil : tint.opacity(0.3)).interactive(),
                             fallback: prominent ? .clear : (tint == .white ? Palette.fillRaised : tint.opacity(0.2)), in: Circle())
        }
        .buttonStyle(PressStyle())
    }
}

/// Apple's flat round button in a timer's row and its finished alert: a solid disc (orange-tinted
/// for the timer's own action, grey for X) holding one glyph, Medium, at one scale per symbol.
struct FilledCircle: View {
    let symbol: String
    /// The tooltip and the VoiceOver name.
    let label: String
    var diameter: CGFloat = Layout.timerButton
    var fill: Color = Palette.controlFill
    var glyph: Color = Palette.textPrimary
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: diameter * Self.glyphScale(symbol), weight: .medium))
                .foregroundStyle(glyph)
                .contentTransition(Motion.symbolSwap)
                .animation(Motion.symbol, value: symbol)
                .frame(width: diameter, height: diameter)
                // Lifted by a white wash on hover, not a brightness filter, which shifts the fill
                // a few levels even at zero.
                .background(Circle().fill(fill).overlay(Circle().fill(.white.opacity(hovering ? 0.06 : 0))))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .help(label)
        .accessibilityLabel(label)
        .onHover { hovering in withAnimation(Motion.hover) { self.hovering = hovering } }
    }

    /// Measured on the iPhone: the X is a little smaller than pause, play and repeat.
    private static func glyphScale(_ symbol: String) -> CGFloat {
        symbol == "xmark" ? 0.457 : 0.5
    }
}

/// A bare symbol button (transport controls, close buttons) with a soft hover disc.
struct SymbolButton: View {
    let symbol: String
    var size: CGFloat = 17
    var weight: Font.Weight = .semibold
    var tint: Color = Palette.textPrimary
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(tint)
                .contentTransition(Motion.symbolSwap)
                .animation(Motion.symbol, value: symbol)
                .animation(Motion.resolved(Motion.content), value: tint)
                // Capped, so a big glyph (Now Playing's pause) doesn't get a huge hover disc.
                .frame(width: min(size + 22, 52), height: min(size + 16, 52))
                .background(Circle().fill(Palette.fillSubtle.opacity(hovering ? 1 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .onHover { hovering in withAnimation(Motion.hover) { self.hovering = hovering } }
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? Motion.pressScale : 1)
            // Darken rather than fade: opacity on glass or a solid fill reads as washed out.
            .brightness(configuration.isPressed ? -0.05 : 0)
            .animation(configuration.isPressed ? Motion.pressDown : Motion.pressUp, value: configuration.isPressed)
    }
}

/// Small rounded square holding a tinted SF Symbol, used as the leading glyph of rows and alerts.
struct SymbolTile: View {
    let symbol: String
    var tint: Color = Palette.accent
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(tint.opacity(0.18)))
    }
}

extension View {
    /// Liquid Glass, with a flat stand-in while rendering `--snapshots` (ImageRenderer can't draw glass).
    func islandGlass(_ glass: Glass, fallback: Color, in shape: some Shape) -> some View {
        modifier(IslandGlassModifier(glass: glass, fallback: fallback, shape: AnyShape(shape)))
    }
}

private struct IslandGlassModifier: ViewModifier {
    let glass: Glass
    let fallback: Color
    let shape: AnyShape
    @Environment(\.islandSnapshot) private var snapshot

    func body(content: Content) -> some View {
        if snapshot {
            content.background(shape.fill(fallback))
        } else {
            content.glassEffect(glass, in: shape)
        }
    }
}
