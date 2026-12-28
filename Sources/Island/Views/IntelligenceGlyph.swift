import SwiftUI

/// macOS 27's own Siri glyph (the `siri` SF Symbol, the current generation). At rest it is white,
/// as in Apple's Siri AI app; while listening or thinking it fills with Siri's light, turning
/// slowly, and breathes with Apple's symbol effect.
struct IntelligenceGlyph: View {
    var size: CGFloat = 16
    var active = false

    var body: some View {
        // Siri AI draws the glyph in white (84.7% at rest). Active, it brightens and picks up the
        // caustic's prismatic fringe: blue on one side, warm amber on the other.
        Image(systemName: "siri")
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(active ? Palette.siriCore : Palette.textPrimary.opacity(0.847))
            .shadow(color: active ? Palette.siriBlue.opacity(0.8) : .clear, radius: size * 0.16, x: -size * 0.07)
            .shadow(color: active ? Palette.siriWarm.opacity(0.6) : .clear, radius: size * 0.16, x: size * 0.07)
            .shadow(color: active ? .white.opacity(0.45) : .clear, radius: size * 0.35)
            .symbolEffect(.breathe.pulse, isActive: active)
            .frame(width: size + 2, height: size + 2)
    }
}

/// A soft spectral edge for glass surfaces that belong to Apple Intelligence.
struct SpectralRim<S: InsettableShape>: ViewModifier {
    let shape: S
    var opacity: Double = 0.55

    func body(content: Content) -> some View {
        content.overlay {
            shape.strokeBorder(
                AngularGradient(colors: Palette.spectrumLoop, center: .center),
                lineWidth: 1)
                .opacity(opacity)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    func spectralRim(_ shape: some InsettableShape, opacity: Double = 0.55) -> some View {
        modifier(SpectralRim(shape: shape, opacity: opacity))
    }
}

/// macOS 27 Siri AI's orb, small enough for the island's band: three soft lobes (blue, warm and
/// neutral, from Siri AI's glow shader) undulating out of step around Apple's pivots, swelling with
/// your voice, with the white `siri` glyph on top. While thinking it shrinks to 73%, its height
/// trailing its width by 45 ms, as Siri AI does.
struct SiriOrb: View {
    var size: CGFloat = 26
    var level: Double = 0
    var thinking = false
    @State private var scaleX: CGFloat = 1
    @State private var scaleY: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let pivots: [UnitPoint] = [UnitPoint(x: 0.5, y: 0.833), UnitPoint(x: 0.833, y: 0.167), UnitPoint(x: 0.167, y: 0.167)]
    private static let phases: [Double] = [0, 0.25, 0.5]
    private static let colors: [Color] = [Palette.siriBlue.mix(with: .white, by: 0.2), Palette.siriWarm, Palette.siriNeutral]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle().fill(Color.black)
                ForEach(0..<3, id: \.self) { index in
                    let phase = (t / 2.4 + Self.phases[index]).truncatingRemainder(dividingBy: 1)
                    let wave = 0.5 - 0.5 * cos(phase * 2 * .pi)
                    let pivot = Self.pivots[index]
                    Circle()
                        .fill(RadialGradient(colors: [Self.colors[index].opacity(0.95), Self.colors[index].opacity(0)],
                                             center: .center, startRadius: 0, endRadius: size * 0.42))
                        .frame(width: size * 0.84, height: size * 0.84)
                        .position(x: size * pivot.x, y: size * pivot.y)
                        .scaleEffect(1 + 0.04 * wave + 0.06 * min(level, 1), anchor: pivot)
                        .blendMode(.plusLighter)
                }
                Circle()
                    .fill(RadialGradient(colors: [Palette.siriCore.opacity(0.55), .clear], center: .center,
                                         startRadius: 0, endRadius: size * 0.35))
                Image(systemName: "siri")
                    .font(.system(size: size * 0.5, weight: .medium))
                    .foregroundStyle(Palette.siriCore.opacity(0.95))
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
        }
        .frame(width: size, height: size)
        .scaleEffect(x: scaleX, y: scaleY)
        .onChange(of: thinking, initial: true) { _, thinking in
            let spring = Animation.spring(duration: 0.42, bounce: 0.33)
            withAnimation(spring) { scaleX = thinking ? 0.73 : 1 }
            withAnimation(spring.delay(0.045)) { scaleY = thinking ? 0.73 : 1 }
        }
    }
}

/// Siri AI's "Working" status: the text with a slow band of light passing across it, fringed
/// blue and warm like its caustic.
struct ShimmerText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let x = (t / 1.5).truncatingRemainder(dividingBy: 1) * 1.6 - 0.3
            Text(text)
                .font(Typo.font(13, .tap))
                .foregroundStyle(LinearGradient(
                    stops: [.init(color: Palette.textSecondary, location: 0),
                            .init(color: Palette.textSecondary, location: max(0, x - 0.18)),
                            .init(color: Palette.siriBlue.mix(with: .white, by: 0.5), location: max(0, x - 0.08)),
                            .init(color: .white, location: min(1, max(0, x))),
                            .init(color: Palette.siriWarm.mix(with: .white, by: 0.5), location: min(1, x + 0.08)),
                            .init(color: Palette.textSecondary, location: min(1, x + 0.18)),
                            .init(color: Palette.textSecondary, location: 1)],
                    startPoint: .leading, endPoint: .trailing))
        }
    }
}

/// The answer as it streams in, Siri AI style: each new word rises a few points out of a blur and
/// fades in, so the text reveals left to right instead of jumping.
struct RevealingText: View {
    let text: String
    var font: Font = Typo.body
    var color: Color = Palette.textPrimary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        WordFlow(spacing: 3.5, lineSpacing: 3) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                Text(word)
                    .font(font)
                    .foregroundStyle(color)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.asymmetric(insertion: AnyTransition(WordRise()), removal: .identity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: words.count)
    }
}

private struct WordRise: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .blur(radius: phase.isIdentity ? 0 : 4)
            .offset(y: phase.isIdentity ? 0 : 5)
    }
}

/// Lays words out in lines, wrapping at the proposed width.
private struct WordFlow: SwiftUI.Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
