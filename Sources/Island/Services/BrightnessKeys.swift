import Foundation

/// Tells when someone presses a brightness key, even at full or zero brightness, where the level
/// can't move and DisplayServices stays silent.
///
/// macOS's ControlCenter handles the keys and logs each one it acts on ("perform:
/// increaseDisplayBrightness"). Nothing else reports them without the Input Monitoring
/// permission, so this follows that one line through `/usr/bin/log stream`. Measured on this Mac:
/// a line arrives 4 to 7 ms after it is logged, ahead of DisplayServices' own callback (about
/// 60 ms), and listening costs about 0.1 s of CPU a minute. It is best effort: if a macOS update
/// rewords the line, presses at the ends just go unseen again.
@MainActor
final class BrightnessKeyLog {
    /// A brightness key was pressed: up or down, and when (seconds since boot).
    var onPress: ((_ up: Bool, _ at: TimeInterval) -> Void)?

    private var enabled = false
    private var process: Process?
    /// Bumped on every launch and stop, so a stream's late output and exit are ignored.
    private var generation = 0
    private var launchedAt: TimeInterval = 0
    private var restartDelay: TimeInterval = 1
    private var restart: DispatchWorkItem?
    /// `log` refused this account (only administrators may stream the log). Not retried until
    /// Open Island starts again.
    private var refused = false

    private static let tool = "/usr/bin/log"
    /// Only ControlCenter's brightness actions, at the default level, so almost nothing matches.
    private static let predicate = #"process == "ControlCenter" AND category == "hotkeys" AND "#
        + #"eventMessage BEGINSWITH "perform: " AND eventMessage CONTAINS "DisplayBrightness""#
    /// A stream ends itself after this long and is started again. If Open Island dies without
    /// stopping it, it is left running no longer than this.
    private static let lifetime = "10m"

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on {
            restartDelay = 1
            launch()
        } else {
            shutDown()
        }
    }

    func stop() { setEnabled(false) }

    private func shutDown() {
        generation += 1
        restart?.cancel()
        restart = nil
        process?.terminate()
        process = nil
    }

    private func launch() {
        guard enabled, !refused, process == nil, FileManager.default.isExecutableFile(atPath: Self.tool) else { return }
        generation += 1
        let mine = generation
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.tool)
        process.arguments = ["stream", "--style", "ndjson", "--timeout", Self.lifetime, "--predicate", Self.predicate]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        let reader = BrightnessKeyLineReader { [weak self] up in
            let at = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == mine else { return }
                    self.onPress?(up, at)
                }
            }
        }
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                reader.feed(data)
            }
        }
        process.terminationHandler = { [weak self] finished in
            let pid = finished.processIdentifier
            let status = finished.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.exited(pid: pid, status: status) }
            }
        }
        do {
            try process.run()
            self.process = process
            launchedAt = ProcessInfo.processInfo.systemUptime
        } catch {
            scheduleRestart()
        }
    }

    private func exited(pid: Int32, status: Int32) {
        guard let process, process.processIdentifier == pid else { return }
        self.process = nil
        guard enabled else { return }
        let ran = ProcessInfo.processInfo.systemUptime - launchedAt
        // "Must be admin to run 'stream' command" (EX_NOPERM), straight away: retrying can't help.
        if status == 77, ran < 5 {
            refused = true
            return
        }
        // One that ran its course starts again at once; one that keeps failing waits longer each time.
        if ran > 60 { restartDelay = 0 }
        scheduleRestart()
    }

    private func scheduleRestart() {
        restart?.cancel()
        let delay = restartDelay
        restartDelay = min(max(restartDelay * 2, 1), 300)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.restart = nil
                self.launch()
            }
        }
        restart = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

/// Splits the stream's output into lines and picks out the brightness presses. Runs on the pipe's
/// own queue.
private final class BrightnessKeyLineReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private let onPress: @Sendable (_ up: Bool) -> Void

    init(onPress: @escaping @Sendable (_ up: Bool) -> Void) {
        self.onPress = onPress
    }

    func feed(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            lines.append(Data(buffer[buffer.startIndex..<newline]))
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        lock.unlock()
        for line in lines {
            if let up = Self.press(in: line) { onPress(up) }
        }
    }

    /// Up, down, or nil for anything else (the stream's header and closing summary aren't events).
    static func press(in line: Data) -> Bool? {
        guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let message = event["eventMessage"] as? String,
              message.contains("DisplayBrightness") else { return nil }
        if message.hasPrefix("perform: increase") { return true }
        if message.hasPrefix("perform: decrease") { return false }
        return nil
    }
}
