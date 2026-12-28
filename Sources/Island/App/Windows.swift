import AppKit
import SwiftUI

/// Borderless, click-through panel that floats above the menu bar on every Space.
final class IslandPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = Layers.island
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    /// Only search takes the keyboard; otherwise a click on the island must not steal focus
    /// from the app the user is typing in.
    var allowsKey = false

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

/// Lets the first click on the island hit its buttons even though Island is never the active app.
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A black window hidden behind the hardware notch. The island panel ignores the mouse
/// until the pointer reaches it, which means it can't see a file drag arrive; this window
/// always can, and it has nothing to obscure because it sits where there are no pixels.
final class DropCatcherPanel: NSPanel {
    var onDragEnter: (() -> Void)?
    var onDrop: (([URL]) -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = Layers.dropCatcher
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .black
        isOpaque = true
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        let view = DropCatcherView()
        view.owner = self
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class DropCatcherView: NSView {
    weak var owner: DropCatcherPanel?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        owner?.onDragEnter?()
        return .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        owner?.onDrop?(urls)
        return true
    }
}

/// Watches the pointer everywhere without Accessibility permission (mouse events only).
@MainActor
final class MouseTracker {
    private var monitors: [Any] = []

    init(handler: @escaping @MainActor (NSPoint, NSEvent.EventType) -> Void) {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in
            let type = event.type
            MainActor.assumeIsolated { handler(NSEvent.mouseLocation, type) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            let type = event.type
            MainActor.assumeIsolated { handler(NSEvent.mouseLocation, type) }
            return event
        }) {
            monitors.append(local)
        }
    }
}
