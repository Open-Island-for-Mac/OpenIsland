import AppKit

/// Where Open Island's windows sit in front of and behind everything else (`NSWindow.Level` raw
/// values). On macOS 27.3, read from the window server with `CGWindowListCopyWindowInfo`:
///
///       0  app windows          24  the menu bar         101+  pop-up menus, banners, alerts
///      20  the Dock             25  menu bar menus       999   the screen corners
///      23  Notification Center, Siri
///
/// The full-screen window covers all of the ordinary screen (apps, Dock, menu bar), so Open Island
/// has to stay in front of it: the voice glow and the island above that window, the island above the
/// glow. Pop-up menus, banners and alerts stay above everything of ours.
enum Layers {
    private static let menuBar = NSWindow.Level.mainMenu.rawValue

    /// Catches file drags behind the hardware notch.
    static let dropCatcher = NSWindow.Level(rawValue: menuBar + 2)
    /// A borderless window that fills the whole display, notch strip included.
    static let fullscreen = NSWindow.Level(rawValue: menuBar + 2)
    /// The glow around the screen while the voice assistant listens.
    static let glow = NSWindow.Level(rawValue: menuBar + 3)
    /// The island itself, with its search results and activity bubbles.
    static let island = NSWindow.Level(rawValue: menuBar + 4)
}
