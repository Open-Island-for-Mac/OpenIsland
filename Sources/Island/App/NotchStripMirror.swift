import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import IOSurface
import Observation
import os
import QuartzCore
import ScreenCaptureKit

/// PROTOTYPE: fills the strip beside the camera notch while another app is full screen.
///
/// macOS gives a full-screen app a window that starts below the notch, and paints the strip above it
/// black; no app can be made to use it from outside. So this watches the full-screen window with
/// ScreenCaptureKit (the Screen Recording permission) and draws its picture, stretched a little taller,
/// over the whole display from a click-through window in front of it (see `Layers`), with Open Island
/// still in front of that. The window has to be above the menu bar, whose windows paint the strip black
/// even in full screen, so it steps aside while the pointer is at the top edge and the menu bar slides
/// down (the Dock, revealed from the bottom edge, stays behind it).
///
/// Limits, all by design of macOS:
///  - Protected video (Netflix, Disney+, Apple TV in Safari) captures as pure black. When the picture
///    stays black for two seconds the mirror steps aside and the app's own picture shows through.
///  - The stretch (33.5 of 1107 pt, about 3%) moves things up to 33.5 pt away from where the app thinks
///    they are, most at the top and none at the bottom, and clicks pass through to the real window.
///  - The picture is a frame or two behind, and capturing costs some battery.
@MainActor
@Observable
final class NotchStripMirror {
    static let shared = NotchStripMirror()

    enum State: Equatable {
        case off, needsPermission, waiting, starting(String), mirroring(String), blackPicture(String)

        var text: String {
            switch self {
            case .off: "Off"
            case .needsPermission: "Needs Screen Recording permission"
            case .waiting: "Waiting for a full-screen app"
            case .starting(let app): "Starting on \(app)…"
            case .mirroring(let app): "Filling the strip in \(app)"
            case .blackPicture(let app): "\(app) shows a black picture (protected video?), left alone"
            }
        }
    }

    private(set) var state: State = .off {
        didSet { if state != oldValue { Self.log.notice("state: \(self.state.text, privacy: .public)") } }
    }

    /// `log show --last 5m --predicate 'subsystem == "io.github.open-island-for-mac.openisland"'`
    private static let log = Logger(subsystem: "io.github.open-island-for-mac.openisland", category: "mirror")

    @ObservationIgnored private var display: CGDirectDisplayID?
    @ObservationIgnored private var band: CGFloat = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var overlay: MirrorWindow?
    @ObservationIgnored private var capture: Capture?
    @ObservationIgnored private var startingWindow: CGWindowID?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var latest: SurfaceBox?
    @ObservationIgnored private var blackTicks = 0
    @ObservationIgnored private var pictureTicks = 0
    @ObservationIgnored private var stepAside = false
    @ObservationIgnored private var lastLook = ""
    @ObservationIgnored private var lastOwner: NSRunningApplication?
    @ObservationIgnored private var shownFrame: CGRect?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var pointerMonitors: [Any] = []
    @ObservationIgnored private var coverAgain: DispatchWorkItem?
    @ObservationIgnored private var pointerAtTop = false

    private struct Capture {
        let windowID: CGWindowID
        let app: String
        let stream: SCStream
        let sink: FrameSink
    }

    // MARK: Switching on and off

    func update(enabled: Bool, geometry: NotchGeometry, covered: Bool) {
        guard enabled, !covered, geometry.hasNotch, let id = Self.displayID(of: geometry.screenFrame) else {
            stop(to: .off)
            return
        }
        display = id
        band = geometry.notchSize.height
        // A display change (resolution, another display) starts over with the new size.
        if let shownFrame, shownFrame != geometry.screenFrame {
            endCapture()
            overlay?.orderOut(nil)
            overlay = nil
        }
        shownFrame = geometry.screenFrame
        guard timer == nil else { return }
        // The system asks once; until it is allowed the status says so.
        let allowed = CGPreflightScreenCaptureAccess()
        Self.log.notice("switched on; Screen Recording allowed: \(allowed, privacy: .public)")
        if !allowed { CGRequestScreenCaptureAccess() }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // Leaving a full-screen app or Space should take the picture down at once, not on the next poll.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            })
        }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }) { pointerMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.pointerMoved() }
            return event
        }) { pointerMonitors.append(local) }
        tick()
    }

    private func stop(to newState: State) {
        timer?.invalidate()
        timer = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        pointerMonitors.forEach { NSEvent.removeMonitor($0) }
        pointerMonitors = []
        coverAgain?.cancel()
        pointerAtTop = false
        endCapture()
        overlay?.orderOut(nil)
        overlay = nil
        shownFrame = nil
        state = newState
    }

    // MARK: The menu bar

    /// At the top edge the menu bar slides down behind the picture; let it through until the pointer leaves.
    private func pointerMoved() {
        guard let frame = shownFrame else { return }
        let point = NSEvent.mouseLocation
        let atTop = frame.contains(point) && point.y >= frame.maxY - 40
        if atTop {
            coverAgain?.cancel()
            pointerAtTop = true
            overlay?.alphaValue = 0
        } else if pointerAtTop {
            pointerAtTop = false
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { if self?.pointerAtTop == false { self?.overlay?.alphaValue = 1 } }
            }
            coverAgain = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }

    // MARK: Watching for a full-screen app

    private func tick() {
        pointerMoved()  // monitors can miss a pointer that was moved by other means
        guard CGPreflightScreenCaptureAccess() else {
            endCapture()
            state = .needsPermission
            return
        }
        guard let window = fullscreenWindow() else {
            endCapture()
            state = .waiting
            return
        }
        if let capture, capture.windowID == window.id {
            watchPicture(capture)
        } else if startingWindow != window.id {
            begin(window)
        }
    }

    /// The window that fills the display below the notch strip in a native full-screen Space, which is
    /// what full screen looks like from outside. (A zoomed window with the Dock hidden has the same
    /// rectangle, so the Space has to be a full-screen one too.) While Open Island itself is in front,
    /// for example with search open, the app that was in front before it counts.
    private func fullscreenWindow() -> (id: CGWindowID, app: String)? {
        let ours = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != ours { lastOwner = front }
        guard let display, Self.isInFullScreenSpace(display),
              let owner = front?.processIdentifier == ours ? lastOwner : front, !owner.isTerminated,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let screen = CGDisplayBounds(display)
        defer {
            let owned = list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == owner.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0 }
            let note = "full-screen Space; app \(owner.localizedName ?? "?") pid \(owner.processIdentifier), \(owned.count) layer-0 windows"
            if note != lastLook { lastLook = note; Self.log.notice("looking: \(note, privacy: .public)") }
        }
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? Int32) == owner.processIdentifier,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary),
                  let number = info[kCGWindowNumber as String] as? Int else { continue }
            let fits = abs(bounds.minX - screen.minX) < 2 && abs(bounds.minY - (screen.minY + band)) < 2
                && abs(bounds.width - screen.width) < 2 && abs(bounds.height - (screen.height - band)) < 3
            if fits { return (CGWindowID(number), owner.localizedName ?? "this app") }
        }
        return nil
    }

    /// True while `display` shows a native full-screen Space (type 4; ordinary Spaces are type 0). From
    /// SkyLight's undocumented Space list, the same library the screen corners already ask for their radius.
    private static func isInFullScreenSpace(_ display: CGDirectDisplayID) -> Bool {
        typealias MainConnection = @convention(c) () -> Int32
        typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(handle, "SLSMainConnectionID"),
              let copySpaces = dlsym(handle, "SLSCopyManagedDisplaySpaces"),
              let spaces = unsafeBitCast(copySpaces, to: CopySpaces.self)(unsafeBitCast(connection, to: MainConnection.self)())?
                  .takeRetainedValue() as? [[String: Any]],
              let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
              let identifier = CFUUIDCreateString(nil, uuid) as String? else { return false }
        // "Main" is the identifier when displays do not have separate Spaces.
        let entry = spaces.first { ($0["Display Identifier"] as? String) == identifier } ?? (spaces.count == 1 ? spaces.first : nil)
        return ((entry?["Current Space"] as? [String: Any])?["type"] as? Int) == 4
    }

    // MARK: Capturing

    private func begin(_ window: (id: CGWindowID, app: String)) {
        endCapture()
        startingWindow = window.id
        state = .starting(window.app)
        generation += 1
        let generation = generation
        let scale = NSScreen.screens.first { Self.displayID(of: $0.frame) == display }?.backingScaleFactor ?? 2
        Task { [weak self] in
            guard let self else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let target = content.windows.first(where: { $0.windowID == window.id }) else { throw MirrorError.windowGone }
                let configuration = SCStreamConfiguration()
                configuration.width = Int(target.frame.width * scale)
                configuration.height = Int(target.frame.height * scale)
                configuration.pixelFormat = kCVPixelFormatType_32BGRA
                configuration.showsCursor = false
                configuration.queueDepth = 3
                configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                let sink = FrameSink(
                    onFrame: { [weak self] box in
                        DispatchQueue.main.async { MainActor.assumeIsolated { self?.present(box, generation: generation) } }
                    },
                    onStop: { [weak self] in
                        DispatchQueue.main.async { MainActor.assumeIsolated { self?.captureEnded(generation: generation) } }
                    })
                let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration, delegate: sink)
                try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: DispatchQueue(label: "openisland.mirror", qos: .userInteractive))
                try await stream.startCapture()
                guard generation == self.generation else {
                    try? await stream.stopCapture()
                    return
                }
                capture = Capture(windowID: window.id, app: window.app, stream: stream, sink: sink)
                startingWindow = nil
                state = .mirroring(window.app)
            } catch {
                Self.log.error("capture failed to start: \(String(describing: error), privacy: .public)")
                if generation == self.generation {
                    startingWindow = nil
                    state = .waiting
                }
            }
        }
    }

    private func endCapture() {
        generation += 1
        startingWindow = nil
        latest = nil
        blackTicks = 0
        pictureTicks = 0
        stepAside = false
        overlay?.orderOut(nil)
        guard let capture else { return }
        self.capture = nil
        Task { try? await capture.stream.stopCapture() }
    }

    private func captureEnded(generation ended: Int) {
        guard ended == generation else { return }
        endCapture()
    }

    private func present(_ box: SurfaceBox, generation frame: Int) {
        guard frame == generation, let display else { return }
        latest = box
        if overlay == nil, let screen = NSScreen.screens.first(where: { Self.displayID(of: $0.frame) == display }) {
            overlay = MirrorWindow(frame: screen.frame)
        }
        guard let overlay else { return }
        overlay.show(box.surface)
        if !pointerAtTop, overlay.alphaValue == 0 { overlay.alphaValue = 1 }
        if !stepAside, !overlay.isVisible { overlay.orderFrontRegardless() }
    }

    /// Protected video arrives as pure black. If the picture stays black, show the real window instead
    /// (the overlay would cover a working picture with nothing); come back when colour returns.
    private func watchPicture(_ capture: Capture) {
        guard let latest else { return }
        if Self.looksBlack(latest.surface) {
            blackTicks += 1
            pictureTicks = 0
        } else {
            pictureTicks += 1
            blackTicks = 0
        }
        if !stepAside, blackTicks >= 4 {
            stepAside = true
            overlay?.orderOut(nil)
            state = .blackPicture(capture.app)
        } else if stepAside, pictureTicks >= 2 {
            stepAside = false
            overlay?.orderFrontRegardless()
            state = .mirroring(capture.app)
        }
    }

    // MARK: Helpers

    private enum MirrorError: Error { case windowGone }

    private static func displayID(of frame: CGRect) -> CGDirectDisplayID? {
        guard let screen = NSScreen.screens.first(where: { $0.frame == frame }),
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        return CGDirectDisplayID(number.uint32Value)
    }

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// A coarse 24 x 14 version of the picture, (nearly) all black. It is made on the GPU: a capture
    /// surface lives in graphics memory, and reading it from the CPU (a null base address) crashes.
    static func looksBlack(_ surface: IOSurface) -> Bool {
        let picture = CIImage(ioSurface: surface)
        let extent = picture.extent
        guard extent.width >= 24, extent.height >= 14 else { return false }
        let small = picture.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: 14 / extent.height,
            kCIInputAspectRatioKey: (24 * extent.height) / (14 * extent.width),
        ])
        var bitmap = [UInt8](repeating: 0, count: 24 * 14 * 4)
        ciContext.render(small, toBitmap: &bitmap, rowBytes: 24 * 4, bounds: CGRect(x: small.extent.minX, y: small.extent.minY, width: 24, height: 14),
                         format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        // Only the middle of the picture counts: a black (protected) video still has player controls along
        // the edges and subtitles low down, and those are not the video.
        var lit = 0
        for row in 2..<10 {
            for column in 3..<21 {
                let cell = (row * 24 + column) * 4
                if bitmap[cell] > 3 || bitmap[cell + 1] > 3 || bitmap[cell + 2] > 3 { lit += 1 }
            }
        }
        return lit <= 3
    }
}

/// A frame's surface, handed from the capture queue to the main thread.
private struct SurfaceBox: @unchecked Sendable {
    let surface: IOSurface
}

private final class FrameSink: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let onFrame: @Sendable (SurfaceBox) -> Void
    private let onStop: @Sendable () -> Void

    init(onFrame: @escaping @Sendable (SurfaceBox) -> Void, onStop: @escaping @Sendable () -> Void) {
        self.onFrame = onFrame
        self.onStop = onStop
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer),
              let surface = CVPixelBufferGetIOSurface(pixels)?.takeUnretainedValue() else { return }
        onFrame(SurfaceBox(surface: surface))
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onStop()
    }
}

/// Click-through, so the app underneath still gets the mouse and keyboard.
@MainActor
private final class MirrorWindow: NSWindow {
    private let canvas = NSView()

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = Layers.fullscreen
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .black
        isOpaque = true
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // Not in screenshots and recordings (they should see the real screen), unless asked to be.
        sharingType = UserDefaults.standard.bool(forKey: "cornersInScreenshots") ? .readOnly : .none
        canvas.wantsLayer = true
        canvas.layer?.contentsGravity = .resize
        canvas.layer?.backgroundColor = NSColor.black.cgColor
        contentView = canvas
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func show(_ surface: IOSurface) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.layer?.contents = surface
        CATransaction.commit()
    }
}
