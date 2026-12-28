import AppKit

/// Where the island lives: the display, and the size of its camera notch (in points).
struct NotchGeometry: Equatable {
    var screenFrame: CGRect
    var notchSize: CGSize
    var hasNotch: Bool

    var centerX: CGFloat { screenFrame.midX }
    var screenTop: CGFloat { screenFrame.maxY }

    var notchRect: CGRect {
        CGRect(x: centerX - notchSize.width / 2, y: screenTop - notchSize.height,
               width: notchSize.width, height: notchSize.height)
    }

    static let fallback = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1470, height: 956),
        notchSize: CGSize(width: 185, height: 32),
        hasNotch: false)

    /// Prefers the built-in display with a notch; otherwise the primary display with a
    /// virtual notch the height of its menu bar (or nothing, if the user turned that off).
    @MainActor
    static func resolve(allowWithoutNotch: Bool) -> NotchGeometry? {
        for screen in NSScreen.screens where screen.safeAreaInsets.top > 0 {
            guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { continue }
            let width = right.minX - left.maxX
            guard width > 0 else { continue }
            return NotchGeometry(screenFrame: screen.frame,
                                 notchSize: CGSize(width: width, height: screen.safeAreaInsets.top),
                                 hasNotch: true)
        }
        guard allowWithoutNotch, let screen = NSScreen.screens.first else { return nil }
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return NotchGeometry(screenFrame: screen.frame,
                             notchSize: CGSize(width: 185, height: min(max(menuBar, 24), 34)),
                             hasNotch: false)
    }
}
