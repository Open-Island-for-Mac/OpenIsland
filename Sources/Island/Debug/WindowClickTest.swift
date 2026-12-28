#if DEBUG
import AppKit
import SwiftUI

/// Builds the real window exactly as the app does, off-screen, and checks that its sidebar is
/// present and that selecting a row changes the page:  Island --window-click-test
@MainActor
enum WindowClickTest {
    static func run() {
        let model = IslandModel()
        let controller = SettingsWindowController(model: model)
        controller.router.page = .chats
        let window = controller.makeWindow()
        window.alphaValue = 0   // invisible, but it still takes events
        window.orderFrontRegardless()
        wait(1.5)
        print("window:", window.frame, "key:", window.isKeyWindow, "appActive:", NSApp.isActive)

        let tables = allViews(window.contentView).compactMap { $0 as? NSTableView }
        print("tables:", tables.map { "\(type(of: $0)) rows=\($0.numberOfRows) frame=\($0.convert($0.bounds, to: nil))" })
        guard let sidebar = tables.first(where: { $0.convert($0.bounds, to: nil).minX < 1 }) else { print("NO SIDEBAR TABLE"); return }

        // Selecting a row is what a click on it does; check every row reaches the router.
        for row in 0..<sidebar.numberOfRows {
            controller.router.page = .chats
            wait(0.2)
            sidebar.selectRowIndexes([row], byExtendingSelection: false)
            wait(0.4)
            print("select row", row, "-> page:", controller.router.page.rawValue, "selected:", sidebar.selectedRow)
        }
        print("--- and the other way: the router moves the highlight")
        var failures: [String] = []
        for page in AppPage.allCases {
            controller.router.page = page
            wait(0.4)
            let highlighted = sidebar.selectedRow
            print("router ->", page.rawValue, "highlighted row:", highlighted)
            if highlighted < 0 { failures.append("\(page.rawValue) is not highlighted in the sidebar") }
        }
        // Every page must be reachable by selecting a sidebar row.
        var reached: Set<AppPage> = []
        for row in 0..<sidebar.numberOfRows {
            controller.router.page = .chats
            wait(0.15)
            sidebar.selectRowIndexes([row], byExtendingSelection: false)
            wait(0.3)
            reached.insert(controller.router.page)
        }
        for page in AppPage.allCases where !reached.contains(page) { failures.append("no sidebar row opens \(page.rawValue)") }
        print(failures.isEmpty ? "PASS: every page is reachable from the sidebar" : "FAIL: " + failures.joined(separator: "; "))
        if !failures.isEmpty { exit(1) }
        window.orderOut(nil)
    }

    private static func click(_ window: NSWindow, at point: NSPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                              clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) {
                window.sendEvent(event)
            }
            wait(0.05)
        }
    }

    private static func allViews(_ view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { allViews($0) }
    }

    private static func wait(_ seconds: Double) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private static func children(_ element: Any) -> [Any] {
        if let view = element as? NSView { return view.accessibilityChildren() ?? view.subviews }
        return (element as? NSAccessibilityProtocol)?.accessibilityChildren() ?? []
    }

    private static func describe(_ element: Any) -> String {
        guard let object = element as? NSAccessibilityProtocol else { return "" }
        var parts: [String] = []
        if let label = object.accessibilityLabel(), !label.isEmpty { parts.append(label) }
        if let title = object.accessibilityTitle(), !title.isEmpty { parts.append(title) }
        if let value = object.accessibilityValue() as? String, !value.isEmpty { parts.append(value) }
        return parts.joined(separator: " / ")
    }

    private static func dump(_ element: Any?, depth: Int, limit: Int) {
        guard let element, depth <= limit else { return }
        let object = element as? NSAccessibilityProtocol
        let role = object?.accessibilityRole()?.rawValue ?? "?"
        print(String(repeating: "  ", count: depth) + role, "\"\(describe(element))\"", String(describing: type(of: element)))
        for child in children(element) { dump(child, depth: depth + 1, limit: limit) }
    }

    private static func collect(_ element: Any?, role: NSAccessibility.Role) -> [Any] {
        guard let element else { return [] }
        var found: [Any] = []
        if (element as? NSAccessibilityProtocol)?.accessibilityRole() == role { found.append(element) }
        for child in children(element) { found += collect(child, role: role) }
        return found
    }

    /// Selects a row the way assistive technologies do.
    private static func select(_ row: Any) -> Bool {
        guard let element = row as? NSAccessibilityProtocol else { return false }
        element.setAccessibilitySelected(true)
        return element.accessibilityPerformPress()
    }
}
#endif
