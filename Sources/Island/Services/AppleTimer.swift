import AppKit
import Foundation
import Observation

/// Starts timers in Apple's Clock, so Clock and Siri list them and they ring with Clock's own sound.
///
/// macOS lets only Apple's own apps talk to the Clock daemon: it refuses any other process
/// ("not entitled" in its log), and Clock has no script or URL that starts a timer. The Shortcuts app's
/// built-in "Start Timer" action can, so Island keeps one tiny shortcut for it, "Open Island Timer",
/// which you add once from Settings. It takes the length in seconds as its input. Island never edits
/// Clock's data; the timer it starts is read back through `ClockSyncService` like any Siri timer.
@MainActor
@Observable
final class AppleTimerService {
    enum Status: Equatable {
        case unknown
        /// Not in your Shortcuts yet.
        case missing
        /// Island is building and signing the shortcut file.
        case preparing
        /// Shortcuts is showing its "Add Shortcut" sheet and Island is waiting for the answer.
        case waiting
        case ready
        case unavailable
        case failed(String)
    }

    nonisolated static let shortcutName = "Open Island Timer"

    private(set) var status: Status = .unknown

    /// Whether anything is using Clock timers right now. The model sets it from the settings, so a
    /// Mac with the feature off never runs `shortcuts list` on Island's behalf.
    @ObservationIgnored var isWanted: () -> Bool = { true }

    @ObservationIgnored private var waitTask: Task<Void, Never>?
    @ObservationIgnored private var installFolder: URL?
    @ObservationIgnored private var activationObserver: NSObjectProtocol?

    init() {
        // Coming back from Shortcuts (or any app) is the moment the answer may have changed.
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfWaitingOnYou() }
        }
    }

    // MARK: Checking

    /// Looks for the shortcut in your library (`shortcuts list`).
    func refresh() {
        guard isWanted() else { return }
        Task { await check() }
    }

    private func refreshIfWaitingOnYou() {
        switch status {
        case .missing, .waiting, .failed: refresh()
        case .unknown, .preparing, .ready, .unavailable: break
        }
    }

    private func check() async {
        guard FileManager.default.isExecutableFile(atPath: Self.tool) else {
            status = .unavailable
            return
        }
        guard let names = await Self.listShortcuts() else {
            // The tool didn't answer. Call it missing so Settings offers the button; `start` and the
            // next time Island comes to the front look again.
            if status == .unknown { status = .missing }
            return
        }
        if names.contains(Self.shortcutName) {
            status = .ready
            waitTask?.cancel()
            removeInstallFolder()
        } else {
            switch status {
            case .ready, .unknown, .unavailable: status = .missing
            case .missing, .preparing, .waiting, .failed: break
            }
        }
    }

    // MARK: Starting a timer

    /// Starts a timer in Clock. False when the shortcut isn't there or didn't run, and the caller
    /// then starts the island's own timer instead.
    func start(seconds: TimeInterval) async -> Bool {
        // You may have added it a moment ago, or deleted it: look rather than trust what we saw last.
        if status != .ready { await check() }
        guard status == .ready else { return false }
        let ok = await Self.runShortcut(seconds: Int(max(1, seconds.rounded())))
        if !ok { await check() }
        return ok
    }

    // MARK: Setting up

    /// Builds the shortcut, signs it on this Mac and hands it to Shortcuts, which asks you to add it.
    func install() {
        switch status {
        case .missing, .unknown, .failed: break
        case .preparing, .waiting, .ready, .unavailable: return
        }
        status = .preparing
        removeInstallFolder()
        Task {
            let made = await Self.makeSignedShortcut()
            guard let file = made.file else {
                status = .failed(made.problem ?? "Couldn't prepare the shortcut.")
                return
            }
            installFolder = file.deletingLastPathComponent()
            let shortcutsApp = URL(fileURLWithPath: "/System/Applications/Shortcuts.app")
            guard (try? await NSWorkspace.shared.open([file], withApplicationAt: shortcutsApp,
                                                      configuration: NSWorkspace.OpenConfiguration())) != nil else {
                removeInstallFolder()
                status = .failed("Couldn't open Shortcuts.")
                return
            }
            status = .waiting
            watchForInstall()
        }
    }

    /// After the sheet opens, look every couple of seconds (then every few) until the shortcut shows up
    /// or about five minutes pass. Coming back to Island also looks, so a slow answer isn't lost.
    private func watchForInstall() {
        waitTask?.cancel()
        waitTask = Task { [weak self] in
            for round in 0..<75 {
                try? await Task.sleep(for: .seconds(round < 30 ? 2 : 5))
                guard let self, !Task.isCancelled else { return }
                await self.check()
                if self.status == .ready { return }
            }
            guard let self, !Task.isCancelled else { return }
            self.removeInstallFolder()
            if self.status == .waiting { self.status = .missing }
        }
    }

    /// The signed file only needs to exist while Shortcuts reads it.
    private func removeInstallFolder() {
        if let installFolder { try? FileManager.default.removeItem(at: installFolder) }
        installFolder = nil
    }

    // MARK: The shortcut

    nonisolated private static let tool = "/usr/bin/shortcuts"

    /// One action: Start Timer, with its length taken from the shortcut's input (seconds).
    nonisolated static func shortcutPlist() -> [String: Any] {
        // A variable inside a quantity is the bare variable. Wrapped as a "WFTextTokenAttachment" (as a
        // variable is elsewhere) Shortcuts reads an unknown variable and asks for a duration.
        let duration: [String: Any] = [
            "Value": ["Magnitude": ["Type": "ExtensionInput"], "Unit": "sec"] as [String: Any],
            "WFSerializationType": "WFQuantityFieldValue",
        ]
        let action: [String: Any] = [
            "WFWorkflowActionIdentifier": "is.workflow.actions.timer.start",
            "WFWorkflowActionParameters": ["WFDuration": duration],
        ]
        return [
            "WFWorkflowActions": [action],
            "WFWorkflowClientVersion": "2700",
            "WFWorkflowMinimumClientVersion": 900,
            "WFWorkflowMinimumClientVersionString": "900",
            "WFWorkflowIcon": ["WFWorkflowIconStartColor": 4282601983, "WFWorkflowIconGlyphNumber": 59511],
            "WFWorkflowImportQuestions": [Any](),
            "WFWorkflowInputContentItemClasses": ["WFStringContentItem"],
            "WFWorkflowHasShortcutInputVariables": true,
            "WFWorkflowTypes": [Any](),
        ]
    }

    /// Writes the shortcut to a private temporary folder and signs it (`shortcuts sign`), which the
    /// Shortcuts app needs before it will import a file. Returns the signed file, or what went wrong.
    nonisolated static func makeSignedShortcut() async -> (file: URL?, problem: String?) {
        await Task.detached(priority: .userInitiated) { () -> (file: URL?, problem: String?) in
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("open-island-shortcut-\(UUID().uuidString)", isDirectory: true)
            guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])) != nil else {
                return (nil, "Couldn't prepare the shortcut.")
            }
            var done = false
            defer { if !done { try? FileManager.default.removeItem(at: folder) } }
            guard let data = try? PropertyListSerialization.data(fromPropertyList: shortcutPlist(), format: .binary, options: 0) else {
                return (nil, "Couldn't prepare the shortcut.")
            }
            // The tool refuses a file that doesn't end in .shortcut.
            let unsigned = folder.appendingPathComponent("unsigned.shortcut")
            let signed = folder.appendingPathComponent("\(shortcutName).shortcut")
            guard (try? data.write(to: unsigned)) != nil else { return (nil, "Couldn't prepare the shortcut.") }
            let result = runTool(["sign", "--mode", "anyone", "--input", unsigned.path, "--output", signed.path])
            try? FileManager.default.removeItem(at: unsigned)
            guard result.status == 0 else {
                return (nil, "Couldn't sign the shortcut. Check your internet connection and try again.")
            }
            done = true
            return (signed, nil)
        }.value
    }

    nonisolated private static func listShortcuts() async -> [String]? {
        await Task.detached(priority: .utility) { () -> [String]? in
            let result = runTool(["list"])
            guard result.status == 0 else { return nil }
            return result.output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        }.value
    }

    nonisolated private static func runShortcut(seconds: Int) async -> Bool {
        await Task.detached(priority: .userInitiated) { () -> Bool in
            let input = FileManager.default.temporaryDirectory.appendingPathComponent("island-timer-\(UUID().uuidString).txt")
            guard (try? "\(seconds)".write(to: input, atomically: true, encoding: .utf8)) != nil else { return false }
            defer { try? FileManager.default.removeItem(at: input) }
            return runTool(["run", shortcutName, "--input-path", input.path], timeout: 15).status == 0
        }.value
    }

    /// Runs `shortcuts` with arguments (no shell), returning its exit status and what it printed.
    nonisolated private static func runTool(_ arguments: [String], timeout: TimeInterval = 30) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return (-1, "") }
        // A stuck run (a permission sheet nobody answered) shouldn't hold a timer request forever.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
