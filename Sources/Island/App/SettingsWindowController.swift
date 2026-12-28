import AppKit
import SwiftUI

/// Island's one window: Home, Chats and Settings, laid out like System Settings. It is released
/// when closed, so nothing in it keeps running in the background; the router remembers the page.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: IslandModel
    let router = WindowRouter()
    private var window: NSWindow?

    init(model: IslandModel) {
        self.model = model
    }

    /// Shows the window, on `page` if given, otherwise where it was last.
    func show(_ page: AppPage? = nil) {
        if let page { router.page = page }
        if window == nil { window = makeWindow() }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func makeWindow() -> NSWindow {
        let host = NSHostingController(rootView: AppWindowView(model: model, router: router))
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.title = "Open Island"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenNone)
        window.isReleasedWhenClosed = false
        // The island's invisible window floats above this one (the window opens right underneath
        // it). Pointer moves over this window keep the island's click-through state accurate, so
        // it can never be left capturing clicks meant for the window.
        window.acceptsMouseMovedEvents = true
        window.contentMinSize = NSSize(width: 720, height: 520)
        window.setContentSize(NSSize(width: 760, height: 600))
        window.delegate = self
        if !window.setFrameUsingName("IslandSettings") { window.center() }
        window.setFrameAutosaveName("IslandSettings")
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
