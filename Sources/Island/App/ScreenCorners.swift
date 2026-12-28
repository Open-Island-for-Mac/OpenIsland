import AppKit
import SwiftUI

/// Rounds the corners of the built-in display, as the OLED MacBook Pro's screen is.
///
/// The Air's panel is square at the bottom, but macOS already rounds its top corners, so this
/// draws the black that rounding would hide at the bottom, at exactly the top corners' radius
/// (times the roundness setting): one small click-through window per corner, above everything
/// (the Dock, full-screen apps), excluded from screenshots and recordings the way real display
/// corners are. Nothing outside the corner squares is covered, so hot corners and clicks keep working.
///
/// The top corners are the panel's own and can't be made less round, so they are only drawn when
/// the setting asks for more than the screen has; below that the bottom corners alone follow it.
@MainActor
final class ScreenCorners {
    private var panels: [CGDirectDisplayID: [CornerPanel]] = [:]

    /// Brings the corners in line with the setting and the displays that are connected now. The
    /// radius is read again each time, because it changes with the display's "looks like" size.
    func update(enabled: Bool, covered: Bool, roundness: Double = 1, includeTop: Bool = false) {
        let screens = enabled && !covered ? Self.builtInScreens() : []
        let wanted = Set(screens.map(\.id))
        for id in panels.keys where !wanted.contains(id) {
            panels[id]?.forEach { $0.orderOut(nil) }
            panels[id] = nil
        }
        // `defaults write io.github.open-island-for-mac.openisland cornersInScreenshots -bool YES` makes the
        // corners show up in captures, which is how they are checked against the real screen.
        let capturable = UserDefaults.standard.bool(forKey: "cornersInScreenshots")
        for (id, frame) in screens {
            let four = panels[id] ?? [CornerPanel(corner: .bottomLeft), CornerPanel(corner: .bottomRight),
                                      CornerPanel(corner: .topLeft), CornerPanel(corner: .topRight)]
            panels[id] = four
            let native = DisplayCorners.topRadius(of: id, width: frame.width)
            let radius = native * CGFloat(roundness)
            // More than the screen's own rounding is the only thing the top corners can add.
            let topShows = includeTop && radius > native + 0.25
            for panel in four {
                if panel.corner.isTop, !topShows {
                    panel.orderOut(nil)
                    continue
                }
                panel.place(onScreen: frame, radius: radius, capturable: capturable)
                panel.orderFrontRegardless()
            }
        }
    }

    func hide() {
        for pair in panels.values { pair.forEach { $0.orderOut(nil) } }
    }

    /// The display's own corners are only the built-in display's: an external monitor is square
    /// and has its own bezel.
    private static func builtInScreens() -> [(id: CGDirectDisplayID, frame: CGRect)] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = CGDirectDisplayID(number.uint32Value)
            return CGDisplayIsBuiltin(id) != 0 ? (id, screen.frame) : nil
        }
    }
}

/// How round the panel's top corners are, in points at the display's current size.
enum DisplayCorners {
    /// WindowServer keeps each panel's physical corner radius and scales it to the current mode;
    /// SkyLight hands it out through an undocumented function (four radii, two of them zero on a
    /// panel that is square at the bottom).
    private typealias RadiiFunction = @convention(c) (UInt32, UnsafeMutablePointer<Double>, UnsafeMutablePointer<Double>,
                                                      UnsafeMutablePointer<Double>, UnsafeMutablePointer<Double>) -> Int32

    private static let radii: RadiiFunction? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let symbol = dlsym(handle, "SLSDisplayGetCornerRadii") else { return nil }
        return unsafeBitCast(symbol, to: RadiiFunction.self)
    }()

    /// The 15-inch Air's corners measure about 4.02 mm, which is 21 pt at its default size.
    private static let fallbackMillimetres = 4.02

    static func topRadius(of display: CGDirectDisplayID, width points: CGFloat) -> CGFloat {
        if let radii {
            var a = 0.0, b = 0.0, c = 0.0, d = 0.0
            if radii(display, &a, &b, &c, &d) == 0 {
                let radius = max(a, b, c, d)
                if radius >= 2, radius <= 60 { return radius }
            }
        }
        let widthMillimetres = CGDisplayScreenSize(display).width
        guard widthMillimetres > 0 else { return 21 }
        return fallbackMillimetres * points / widthMillimetres
    }
}

private final class CornerPanel: NSPanel {
    enum Corner {
        case bottomLeft, bottomRight, topLeft, topRight

        var isTop: Bool { self == .topLeft || self == .topRight }
        var isLeft: Bool { self == .bottomLeft || self == .topLeft }
    }

    let corner: Corner
    private let cornerView: CornerView

    init(corner: Corner) {
        self.corner = corner
        cornerView = CornerView(corner: corner)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above the Dock, menu bar and full-screen windows; the lock screen and saver sit higher still.
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        contentView = cornerView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func place(onScreen screen: CGRect, radius: CGFloat, capturable: Bool) {
        // Apple's corners ease in over about 1.8 radii (38.6 pt for a 21 pt radius); leave room for all of it.
        let side = (radius * 2).rounded(.up)
        let x = corner.isLeft ? screen.minX : screen.maxX - side
        let y = corner.isTop ? screen.maxY - side : screen.minY
        setFrame(CGRect(x: x, y: y, width: side, height: side), display: false)
        sharingType = capturable ? .readOnly : .none
        cornerView.radius = radius
    }
}

/// Black everywhere in its square except inside the screen's rounded rectangle.
private final class CornerView: NSView {
    /// The real corner is a smooth, continuous-curvature shape whose circular-equivalent radius is
    /// what macOS reports; a continuous rounded rectangle of 0.986 times that radius lies closest
    /// to it (within 0.2 pt, measured against the display's own outline).
    private static let continuousFit = 0.986

    let corner: CornerPanel.Corner
    var radius: CGFloat = 21 { didSet { if radius != oldValue { needsDisplay = true } } }

    init(corner: CornerPanel.Corner) {
        self.corner = corner
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    // Top-left origin, so SwiftUI's rounded rectangle can be drawn as it is.
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let b = bounds
        let r = radius * Self.continuousFit
        // A screen far bigger than the window, so only its one rounded corner is in view.
        let span = max(b.width, b.height) * 6
        let screen: CGRect
        var radii = RectangleCornerRadii()
        switch corner {
        case .bottomLeft:
            screen = CGRect(x: 0, y: b.height - span, width: span, height: span)
            radii.bottomLeading = r
        case .bottomRight:
            screen = CGRect(x: b.width - span, y: b.height - span, width: span, height: span)
            radii.bottomTrailing = r
        case .topLeft:
            screen = CGRect(x: 0, y: 0, width: span, height: span)
            radii.topLeading = r
        case .topRight:
            screen = CGRect(x: b.width - span, y: 0, width: span, height: span)
            radii.topTrailing = r
        }
        let shape = UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).path(in: screen)
        // The outer rectangle overhangs the window so no shared edge leaves a hairline.
        context.addRect(b.insetBy(dx: -4, dy: -4))
        context.addPath(shape.cgPath)
        context.setFillColor(NSColor.black.cgColor)
        context.fillPath(using: .evenOdd)
    }
}
