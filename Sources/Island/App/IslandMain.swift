import AppKit

@main
@MainActor
enum IslandMain {
    static func main() {
        AppPaths.migrateFromIsland()
        #if DEBUG
        if let flag = CommandLine.arguments.firstIndex(of: "--snapshots"), flag + 1 < CommandLine.arguments.count {
            Snapshots.render(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
            return
        }
        if CommandLine.arguments.contains("--window-click-test") {
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)
            WindowClickTest.run()
            return
        }
        if let flag = CommandLine.arguments.firstIndex(of: "--animation-frames"), flag + 1 < CommandLine.arguments.count {
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)
            AnimationFrames.record(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
            return
        }
        if let flag = CommandLine.arguments.firstIndex(of: "--window-snapshots"), flag + 1 < CommandLine.arguments.count {
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)
            Snapshots.renderWindow(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
            return
        }
        #endif
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.mainMenu = makeMainMenu()
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    /// Never shown (Open Island has no menu bar of its own), but key equivalents still route
    /// through it, so editing shortcuts work in search and in the window.
    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        submenu("Open Island", [
            NSMenuItem(title: "Settings…", action: #selector(AppDelegate.showSettingsWindow(_:)), keyEquivalent: ","),
            NSMenuItem(title: "Quit Open Island", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        submenu("Edit", [
            NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"), redo,
            NSMenuItem.separator(),
            NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ])
        submenu("Window", [
            NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
            NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
        ])
        return main
    }
}
