import AppKit

/// Optional menu bar icon: a way back into Settings (and Quit) for an app with no Dock icon.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let model: IslandModel
    private let onFullscreenDemo: () -> Void
    private var item: NSStatusItem?
    private var fillItem: NSMenuItem?
    private var fillStatusItem: NSMenuItem?
    private var allowItem: NSMenuItem?

    init(model: IslandModel, onFullscreenDemo: @escaping () -> Void) {
        self.model = model
        self.onFullscreenDemo = onFullscreenDemo
    }

    func setVisible(_ visible: Bool) {
        if visible, item == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Island")
            item.button?.image?.isTemplate = true
            item.menu = makeMenu()
            self.item = item
        } else if !visible, let item {
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let on = model.prefs.fillNotchStrip
        let state = NotchStripMirror.shared.state
        fillItem?.state = on ? .on : .off
        fillStatusItem?.title = "Notch strip: " + (on ? state.text : "Off")
        allowItem?.isHidden = !(on && state == .needsPermission)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Search…", action: #selector(openIsland), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Start Stopwatch", action: #selector(startStopwatch), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Shelf", action: #selector(openShelf), keyEquivalent: "").target = self

        let timerMenu = NSMenu()
        for minutes in [1, 5, 10, 25, 60] {
            let entry = timerMenu.addItem(withTitle: minutes == 60 ? "1 hour" : (minutes == 1 ? "1 minute" : "\(minutes) minutes"),
                                          action: #selector(startTimer(_:)), keyEquivalent: "")
            entry.tag = minutes
            entry.target = self
        }
        timerMenu.addItem(.separator())
        timerMenu.addItem(withTitle: "Cancel Timer", action: #selector(cancelTimer), keyEquivalent: "").target = self
        let timerItem = menu.addItem(withTitle: "Start Timer", action: nil, keyEquivalent: "")
        menu.setSubmenu(timerMenu, for: timerItem)

        menu.addItem(withTitle: "Clear Shelf", action: #selector(clearShelf), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Try Full-Screen Window", action: #selector(tryFullscreen), keyEquivalent: "").target = self
        let fill = menu.addItem(withTitle: "Fill Notch Strip in Full Screen", action: #selector(toggleFill), keyEquivalent: "")
        fill.target = self
        fillItem = fill
        // The state of that switch, and the way to the permission it needs, right under it.
        let status = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        status.isEnabled = false
        fillStatusItem = status
        let allow = menu.addItem(withTitle: "Allow Screen Recording…", action: #selector(openScreenRecordingSettings), keyEquivalent: "")
        allow.target = self
        allowItem = allow
        menu.delegate = self
        menu.addItem(withTitle: "Chats…", action: #selector(openChats), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Quit Open Island", action: #selector(quit), keyEquivalent: "q").target = self
        return menu
    }

    @objc private func openIsland() { model.open(.search) }
    @objc private func startStopwatch() {
        model.stopwatch.reset()
        model.stopwatch.start()
    }
    @objc private func openShelf() { model.open(.shelf) }
    @objc private func startTimer(_ sender: NSMenuItem) { model.timer.start(minutes: sender.tag) }
    @objc private func cancelTimer() { model.timer.cancel() }
    @objc private func clearShelf() { model.shelf.clear() }
    @objc private func tryFullscreen() { onFullscreenDemo() }
    @objc private func toggleFill() { model.prefs.fillNotchStrip.toggle() }
    @objc private func openScreenRecordingSettings() { SystemSettings.privacy("Privacy_ScreenCapture") }
    @objc private func openChats() { model.openWindow?(.chats) }
    @objc private func openSettings() { model.openSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}
