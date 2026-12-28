#if DEBUG
import AppKit
import SwiftUI

/// Plays real island transitions in a window and saves them frame by frame, so motion bugs can
/// be seen without screen recording:  Island --animation-frames <dir>
/// The red shape under the island is the hardware notch; any red that shows is a bug.
@MainActor
enum AnimationFrames {
    static func record(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1710, height: 1107),
                                     notchSize: CGSize(width: 185, height: 33.5), hasNotch: true)
        let model = IslandModel()
        model.debugStage(geometry: geometry)
        let size = CGSize(width: 760, height: geometry.notchSize.height + 480)   // the real island window
        let root = ZStack(alignment: .top) {
            Color(red: 0.36, green: 0.42, blue: 0.55)
            Color.white.opacity(0.10).frame(height: geometry.notchSize.height)
            UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8)
                .fill(Color.red)
                .frame(width: geometry.notchSize.width, height: geometry.notchSize.height)
            IslandRootView(model: model)
        }
        .frame(width: size.width, height: size.height)

        let host = NSHostingView(rootView: root)
        let screen = NSScreen.main?.frame ?? .zero
        // On screen (so the display link drives SwiftUI's animations), in the bottom-left corner.
        let window = NSWindow(contentRect: NSRect(x: screen.minX, y: screen.minY, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.level = .floating
        window.orderFrontRegardless()
        wait(0.6)

        var frame = 0
        func film(_ name: String, seconds: Double, action: () -> Void) {
            action()
            let start = Date()
            while Date().timeIntervalSince(start) < seconds {
                wait(1.0 / 30)
                capture(host, to: directory.appendingPathComponent(String(format: "%03d-%@.png", frame, name)))
                frame += 1
            }
        }

        film("hover", seconds: 0.35) { model.debugStage(geometry: geometry, hovering: true) }
        film("open-home", seconds: 0.8) { model.open(.home, byHover: true) }
        film("close", seconds: 0.7) {
            model.debugStage(geometry: geometry, panel: .home, hovering: false)
            model.collapse()
        }
        film("open-search", seconds: 0.8) { model.open(.search) }
        film("close-search", seconds: 0.7) { model.collapse() }
        film("timer-compact", seconds: 0.7) { model.timer.start(seconds: 754) }
        film("timer-open", seconds: 0.8) { model.open(.activity(.timer)) }
        film("timer-close", seconds: 0.7) { model.collapse() }
        film("music-compact", seconds: 0.7) {
            model.timer.cancel()
            let track = NowPlayingService.Track(title: "Midnight City", artist: "M83", album: "Hurry Up, We're Dreaming",
                                                duration: 243, elapsed: 71, timestamp: Date(), rate: 1, bundleID: "com.apple.Music")
            model.nowPlaying.debugSet(track: track, artwork: nil, playing: true)
        }
        film("music-open", seconds: 0.8) { model.open(.activity(.music)) }
        film("music-close", seconds: 0.7) { model.collapse() }
        window.orderOut(nil)
        print("wrote \(frame) frames")
    }

    private static func wait(_ seconds: Double) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// Renders what is on screen now, including animations in flight (the presentation layers).
    private static func capture(_ view: NSView, to url: URL) {
        guard let layer = view.layer else { return }
        let scale: CGFloat = 2
        let width = Int(view.bounds.width * scale), height = Int(view.bounds.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.scaleBy(x: scale, y: scale)
        if layer.isGeometryFlipped {
            context.translateBy(x: 0, y: view.bounds.height)
            context.scaleBy(x: 1, y: -1)
        }
        (layer.presentation() ?? layer).render(in: context)
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }
}
#endif
