import SwiftUI

/// What the full-screen window shows when it is tried out from the menu bar icon: bright stripes on
/// every edge, so it is obvious at once whether the window reaches the top of the screen (the strip
/// beside the camera notch) and the bottom (where the Dock is), and an outline of the notch.
struct FullscreenDemoView: View {
    let notch: CGSize
    let endsAt: Date
    let dismiss: () -> Void

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.12, green: 0.10, blue: 0.32), Color(red: 0.05, green: 0.30, blue: 0.38)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                Color.yellow.frame(height: 14)
                Spacer(minLength: 0)
                Color.cyan.frame(height: 14)
            }
            HStack(spacing: 0) {
                Color.orange.frame(width: 8)
                Spacer(minLength: 0)
                Color.orange.frame(width: 8)
            }
            VStack {
                if notch != .zero {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .frame(width: notch.width, height: notch.height)
                    .overlay(alignment: .bottom) {
                        Text("Camera notch").font(.caption).foregroundStyle(.white.opacity(0.9)).offset(y: 22)
                    }
                }
                Spacer()
            }
            VStack(spacing: 10) {
                Text("Full-screen window").font(.system(size: 44, weight: .semibold, design: .rounded))
                Text("It covers every app, the Dock and the menu bar. Open Island stays on top of it.")
                    .font(.title3).foregroundStyle(.white.opacity(0.85))
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    let left = max(0, Int(endsAt.timeIntervalSince(timeline.date).rounded(.up)))
                    Text("Press Esc, click, or wait \(left) s to close").font(.headline).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 60)
        }
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}
