import AppKit
import SwiftUI

/// The screen-edge light while the voice assistant is active, in macOS 27 Siri AI's look: silver-white
/// light along the display's edge whose colour comes from Siri AI's own glow shader (blue and warm
/// amber lobes breathing through a white core), seen through a crisp rim with a soft haze inside.
/// It swells with your voice and breathes while thinking.
struct GlowView: View {
    let model: IslandModel
    var cornerRadius: CGFloat = 12
    /// Target of the bloom; flips with the session, animated, so even the first session fades in.
    @State private var shown = false
    /// True while the bloom is still fading out, so the lights keep drifting until they are gone.
    @State private var fading = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.islandSnapshot) private var snapshot

    var body: some View {
        let active = model.voiceSession
        let listening = model.voice.phase == .listening
        let thinking = model.assistant.state == .thinking || (model.voice.phase == .finished && model.assistant.state == .idle)
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !(shown || fading))) { context in
                GlowEdge(time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate,
                         level: listening ? model.voice.level : 0,
                         arrival: shown || snapshot ? 1 : 0,
                         listeningMix: listening ? 1 : 0,
                         thinkingMix: thinking ? 1 : 0,
                         size: proxy.size, cornerRadius: cornerRadius)
            }
        }
        // Phase changes blend the glow's power instead of switching formulas mid-frame.
        .animation(.smooth(duration: 0.6), value: listening)
        .animation(.smooth(duration: 0.6), value: thinking)
        .onChange(of: active, initial: true) { _, isActive in
            if isActive {
                fading = false
                withAnimation(Motion.glowIn) { shown = true }
            } else {
                fading = true
                withAnimation(Motion.glowOut) { shown = false } completion: { fading = false }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    /// Siri AI's breathing: two soft bumps, about 2.9 s and 5.7 s apart.
    fileprivate static func pulse(_ t: Double) -> Double {
        let a = (0.35 * t).truncatingRemainder(dividingBy: 1)
        let b = ((0.7 * t - 2.8) / 4).truncatingRemainder(dividingBy: 1)
        return min(1, 1.1 * (0.3 * max(0, sin(.pi * a)) + 0.8 * max(0, sin(2 * .pi * b))))
    }
}

/// The edge band itself. Animatable, so arrival (the band blooming out of the bezel) and the
/// listening / thinking mix glide; time is not animated, so the lights keep drifting meanwhile.
private struct GlowEdge: View, Animatable {
    var time: Double
    var level: Double
    var arrival: Double
    var listeningMix: Double
    var thinkingMix: Double
    let size: CGSize
    let cornerRadius: CGFloat

    nonisolated var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(arrival, AnimatablePair(listeningMix, thinkingMix)) }
        set {
            arrival = newValue.first
            listeningMix = newValue.second.first
            thinkingMix = newValue.second.second
        }
    }

    var body: some View {
        let thinkingPower = 0.25 + 0.35 * GlowView.pulse(time)
        let power = level * listeningMix
            + thinkingPower * thinkingMix * (1 - listeningMix)
            + 0.18 * (1 - listeningMix) * (1 - thinkingMix)
        // The band grows inward from the bezel as it arrives, rather than only fading.
        let swell = (0.6 + 0.8 * power) * (0.3 + 0.7 * arrival)
        // The field is soft, so a quarter-resolution canvas scaled up loses nothing.
        LightField(time: time, power: power)
            .frame(width: size.width / 4, height: size.height / 4)
            .scaleEffect(4, anchor: .topLeading)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .mask {
                let edge = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).inset(by: 1)
                ZStack {
                    edge.stroke(lineWidth: 64 * swell).blur(radius: 30).opacity(0.5)
                    edge.stroke(lineWidth: 20 * swell).blur(radius: 9).opacity(0.85)
                    edge.stroke(lineWidth: 3 + 2 * power).blur(radius: 1)
                }
            }
            .opacity(arrival)
    }
}

/// Silver-white light along the edge, with Siri AI's caustic accents kept apart, as in its icon:
/// a few cool blue lights and fewer warm amber ones drifting slowly round among white ones.
/// (Blending the two lobes into each other turns them magenta, which Apple's look never does.)
private struct LightField: View {
    let time: Double
    let power: Double

    private enum Kind { case white, blue, warm }
    private static let lights: [Kind] = [.white, .blue, .white, .white, .warm, .white, .blue,
                                         .white, .white, .blue, .white, .warm, .white, .white]

    var body: some View {
        Canvas { canvas, size in
            canvas.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.86)))
            let longest = max(size.width, size.height)
            for (index, kind) in Self.lights.enumerated() {
                let along = (Double(index) / Double(Self.lights.count) + time * 0.012).truncatingRemainder(dividingBy: 1)
                let center = Self.point(along: along, in: size)
                // Each accent breathes on its own lobe's rhythm from Apple's shader.
                let breath = 0.6 + 0.4 * abs(sin(time * (kind == .warm ? 1 : 2) + Double(index)))
                let color: Color = switch kind {
                case .white: Palette.siriCore
                case .blue: Palette.siriBlue.mix(with: .white, by: 0.3 - 0.15 * power)
                case .warm: Palette.siriWarm.mix(with: .white, by: 0.4 - 0.15 * power)
                }
                let radius = longest * (kind == .white ? 0.2 : 0.17) * breath
                let falloff = Gradient(stops: [
                    .init(color: color, location: 0), .init(color: color.opacity(0.84), location: 0.25),
                    .init(color: color.opacity(0.5), location: 0.5), .init(color: color.opacity(0.16), location: 0.75),
                    .init(color: color.opacity(0), location: 1),
                ])
                canvas.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)),
                            with: .radialGradient(falloff, center: center, startRadius: 0, endRadius: radius))
            }
        }
        .brightness(0.04 * power)
    }

    /// A point `along` (0…1) the rectangle's edge, clockwise from the top-left corner.
    private static func point(along: Double, in size: CGSize) -> CGPoint {
        let w = Double(size.width), h = Double(size.height)
        var d = along * 2 * (w + h)
        if d < w { return CGPoint(x: d, y: 0) }
        d -= w
        if d < h { return CGPoint(x: w, y: d) }
        d -= h
        if d < w { return CGPoint(x: w - d, y: h) }
        return CGPoint(x: 0, y: h - (d - w))
    }
}

/// A click-through window over the whole screen that carries the glow, just beneath the island.
final class GlowPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = Layers.glow
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
