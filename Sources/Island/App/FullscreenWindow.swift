import AppKit
import SwiftUI

/// A borderless window that fills one whole display, the strip beside the camera notch included,
/// where a normal full-screen window stops below it.
///
/// Its layer (see `Layers`) decides what it covers: every app, the Dock, the menu bar and its menus,
/// but not Open Island (the voice glow, the island) or pop-up menus, banners and system alerts.
/// Lower and it slips behind the Dock; higher and it would hide the island too.
@MainActor
final class FullscreenWindow: NSWindow {
    static let layer = Layers.fullscreen

    /// Called when the user presses Escape.
    var onDismiss: (() -> Void)?

    init(screen: NSScreen, level: NSWindow.Level = FullscreenWindow.layer) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        self.level = level
        // Its own Space, but allowed over another app's full-screen Space; never in Cmd-Tab's cycle.
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .black
        isOpaque = true
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        // The island floats click-through above this window; pointer moves have to reach it.
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// A borderless window is not pushed below the menu bar today; make sure it never is.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onDismiss?() } else { super.keyDown(with: event) }
    }
}

/// Shows one `FullscreenWindow` at a time, hands the keyboard back to the app the user was in, and
/// steps aside when the display changes.
@MainActor
final class FullscreenWindowController {
    private(set) var window: FullscreenWindow?
    private var previousApp: NSRunningApplication?
    private var cameFromOurApp = false
    private var timeout: DispatchWorkItem?
    private var displayObserver: NSObjectProtocol?

    var isShowing: Bool { window != nil }

    /// The notched display if there is one, otherwise the main display.
    static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    /// `content` gets a function that closes the window again. `autoClose` is a safety net for demos.
    func show<Content: View>(on screen: NSScreen? = nil, level: NSWindow.Level = FullscreenWindow.layer,
                             autoClose seconds: TimeInterval? = nil,
                             @ViewBuilder content: (_ dismiss: @escaping () -> Void) -> Content) {
        close()
        guard let screen = screen ?? Self.preferredScreen() else { return }
        let front = NSWorkspace.shared.frontmostApplication
        cameFromOurApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        previousApp = cameFromOurApp ? nil : front

        let window = FullscreenWindow(screen: screen, level: level)
        let host = NSHostingView(rootView: content { [weak self] in self?.close() })
        host.sizingOptions = []
        window.contentView = host
        window.onDismiss = { [weak self] in self?.close() }
        self.window = window

        displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        if let seconds {
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.close() } }
            timeout = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        timeout?.cancel()
        timeout = nil
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        displayObserver = nil
        guard let window else { return }
        self.window = nil
        window.onDismiss = nil
        window.orderOut(nil)
        window.contentView = nil
        if let previous = previousApp, !previous.isTerminated {
            previous.activate()
        } else if !cameFromOurApp {
            NSApp.deactivate()
        }
        previousApp = nil
    }
}
