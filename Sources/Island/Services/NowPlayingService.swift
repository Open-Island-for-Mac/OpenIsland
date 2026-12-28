import AppKit
import Observation

/// What's playing system-wide (Music, Spotify, Safari, Chrome, Podcasts, …).
///
/// Reading uses `libIslandNowPlaying.dylib` hosted by /usr/bin/perl (see
/// Helper/NowPlayingHelper.m); sending commands goes straight to MediaRemote.
@MainActor
@Observable
final class NowPlayingService {
    struct Track: Equatable {
        var title: String
        var artist: String
        var album: String
        var duration: Double
        var elapsed: Double
        var timestamp: Date
        var rate: Double
        var bundleID: String?
    }

    enum HelperState: Equatable {
        case stopped
        case running
        case unavailable(String)

        var label: String {
            switch self {
            case .stopped: "Stopped"
            case .running: "Running"
            case .unavailable(let reason): reason
            }
        }
    }

    private(set) var track: Track?
    private(set) var isPlaying = false
    private(set) var artwork: NSImage?
    /// A vivid colour from the art, for the glow behind the island.
    private(set) var accent: NSColor = .white
    /// The waveform's colours, one per bar, muted from the art as Apple's are.
    private(set) var waveColors: [NSColor] = NowPlayingService.plainWave
    /// Whether the song is a favourite in Music; nil when that isn't known (yet).
    private(set) var isFavorite: Bool?
    private(set) var helperState: HelperState = .stopped

    static let plainWave = Array(repeating: NSColor.white, count: AudioBars.count)
    private static let musicBundleID = "com.apple.Music"

    @ObservationIgnored var onPlayingChange: ((Bool) -> Void)?

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var stdinPipe: Pipe?
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var restartDelay: TimeInterval = 1
    @ObservationIgnored private var launchedAt = Date.distantPast
    @ObservationIgnored private var restartTask: Task<Void, Never>?
    @ObservationIgnored private var iconCache: [String: NSImage] = [:]
    /// Bumped for every helper launch, so lines from a helper that was shut down are ignored.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var emptyTask: Task<Void, Never>?
    /// Bumped for every favourite read or change, so an older reply can't overwrite a newer one.
    @ObservationIgnored private var favoriteGeneration = 0
    /// The song whose favourite flag is being written; a read meanwhile could see the old value.
    @ObservationIgnored private var favoriteWriting: String?
    /// The last favourite write. Each waits for the one before it, so Music gets them in click order.
    @ObservationIgnored private var favoriteWrite: Task<Void, Never>?
    /// Writes queued or running; `favoriteWriting` clears only when the last one is done.
    @ObservationIgnored private var favoriteWrites = 0

    // MARK: Helper process

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on {
            launch()
        } else {
            shutDown()
            clear()
        }
    }

    func stop() {
        enabled = false
        shutDown()
    }

    func restart() {
        shutDown()
        restartDelay = 1
        if enabled { launch() }
    }

    private func shutDown() {
        generation += 1
        restartTask?.cancel()
        restartTask = nil
        process?.terminate()
        process = nil
        stdinPipe = nil
        helperState = .stopped
    }

    private func launch() {
        guard enabled, process == nil else { return }
        guard let helper = Self.helperURL() else {
            helperState = .unavailable("Helper library is missing from the app bundle")
            return
        }
        let perl = "/usr/bin/perl"
        guard FileManager.default.isExecutableFile(atPath: perl) else {
            helperState = .unavailable("/usr/bin/perl is not available on this Mac")
            return
        }

        // A downloaded copy carries the quarantine flag on the helper too, and Gatekeeper may
        // refuse to let perl load quarantined, un-notarized code. Island's own files are safe to clear.
        removexattr(helper.path, "com.apple.quarantine", 0)

        generation += 1
        let launchGeneration = generation
        let process = Process()
        process.executableURL = URL(fileURLWithPath: perl)
        process.arguments = ["-e", Self.perlScript, helper.path]
        let output = Pipe()
        let input = Pipe()   // the helper exits when this closes
        process.standardOutput = output
        process.standardInput = input
        process.standardError = FileHandle.nullDevice

        let reader = HelperLineReader { [weak self] message in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == launchGeneration else { return }
                    self.apply(message)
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
                MainActor.assumeIsolated { self?.helperExited(pid: pid, status: status) }
            }
        }

        do {
            try process.run()
            self.process = process
            stdinPipe = input
            launchedAt = Date()
            helperState = .running
        } catch {
            helperState = .unavailable("Could not start helper: \(error.localizedDescription)")
            scheduleRestart()
        }
    }

    private func helperExited(pid: Int32, status: Int32) {
        guard let process, process.processIdentifier == pid else { return }
        self.process = nil
        stdinPipe = nil
        // Don't keep extrapolating a track nobody is reporting on any more.
        setPlaying(false)
        guard enabled else { return }
        if Date().timeIntervalSince(launchedAt) > 30 { restartDelay = 1 }
        helperState = .unavailable("Helper stopped (code \(status)); restarting…")
        scheduleRestart()
    }

    private func scheduleRestart() {
        restartTask?.cancel()
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 30)
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.launch()
        }
    }

    private static func helperURL() -> URL? {
        let name = "libIslandNowPlaying.dylib"
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent(name),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(name),
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static let perlScript = """
        use strict; use warnings; use DynaLoader;
        my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
        my $sym = DynaLoader::dl_find_symbol($lib, "island_np_stream") or die DynaLoader::dl_error();
        DynaLoader::dl_install_xsub("main::island_stream", $sym);
        island_stream();
        """

    // MARK: Updates

    private func apply(_ message: HelperMessage) {
        switch message {
        case .empty:
            // Players often drop their info for a moment between items; don't collapse for that.
            emptyTask?.cancel()
            emptyTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                self.clear()
            }
        case .error(let reason):
            helperState = .unavailable(reason)
        case .info(let info):
            emptyTask?.cancel()
            if helperState != .running { helperState = .running }
            let next = Track(title: info.title, artist: info.artist, album: info.album,
                             duration: info.duration, elapsed: info.elapsed,
                             timestamp: Date(timeIntervalSince1970: info.timestamp),
                             rate: info.rate, bundleID: info.bundleID)
            let newSong = track.map(Self.songKey) != Self.songKey(next)
            if track != next { track = next }
            if newSong {
                isFavorite = nil
                refreshFavorite()
            }
            if let data = info.artworkData, let image = NSImage(data: data) {
                artwork = image
                accent = image.vibrantColor() ?? .white
                waveColors = image.waveformColors() ?? Self.plainWave
            } else if info.artworkHash == nil, artwork != nil {
                artwork = nil
                accent = .white
                waveColors = Self.plainWave
            }
            setPlaying(info.playing)
        }
    }

    private func clear() {
        setPlaying(false)
        track = nil
        artwork = nil
        accent = .white
        waveColors = Self.plainWave
        isFavorite = nil
        favoriteGeneration += 1
    }

    /// Which song this is, for telling a new song from a progress update.
    private static func songKey(_ track: Track) -> String {
        [track.bundleID ?? "", track.title, track.artist, track.album].joined(separator: "\u{1F}")
    }

    private func setPlaying(_ playing: Bool) {
        guard playing != isPlaying else { return }
        isPlaying = playing
        onPlayingChange?(playing)
    }

    // MARK: Reading

    func elapsed(at date: Date) -> Double {
        guard let track else { return 0 }
        var value = track.elapsed
        if isPlaying {
            value += date.timeIntervalSince(track.timestamp) * (track.rate > 0 ? track.rate : 1)
        }
        return track.duration > 0 ? min(max(0, value), track.duration) : max(0, value)
    }

    var sourceIcon: NSImage? {
        guard let id = track?.bundleID else { return nil }
        if let cached = iconCache[id] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        iconCache[id] = icon
        return icon
    }

    /// The playing app's name, e.g. "Music" or "Spotify".
    var sourceName: String? {
        guard let id = track?.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: Commands

    func togglePlayPause() {
        freezeElapsed()
        MediaRemote.send(.togglePlayPause)
        setPlaying(!isPlaying)   // optimistic; the helper's fresh reading confirms or corrects it
        requestRefresh()
    }

    func next() {
        MediaRemote.send(.nextTrack)
        requestRefresh()
    }

    func previous() {
        MediaRemote.send(.previousTrack)
        requestRefresh()
    }

    /// Ask the helper to re-read now and again shortly after, so an ignored command can't leave
    /// the island showing the wrong state.
    private func requestRefresh() {
        for delay in [0.3, 1.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    try? self?.stdinPipe?.fileHandleForWriting.write(contentsOf: Data("r".utf8))
                }
            }
        }
    }

    func seek(to seconds: Double) {
        MediaRemote.seek(to: seconds)
        requestRefresh()
        if var current = track {
            current.elapsed = seconds
            current.timestamp = Date()
            track = current
        }
    }

    func openSourceApp() {
        guard let id = track?.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func freezeElapsed() {
        guard var current = track else { return }
        current.elapsed = elapsed(at: Date())
        current.timestamp = Date()
        track = current
    }

    // MARK: Favourite (Music only)

    /// Only Music can be asked, through AppleScript; other players get no star.
    var canFavorite: Bool { track?.bundleID == Self.musicBundleID }

    /// Reads whether the song is a favourite. It never asks for permission: until Open Island may
    /// control Music the star stays an outline, and macOS asks when it is first clicked.
    func refreshFavorite() {
        guard enabled, canFavorite, let track, favoriteWriting != Self.songKey(track) else { return }
        let key = Self.songKey(track)
        favoriteGeneration += 1
        let generation = favoriteGeneration
        Task { [weak self] in
            guard await MusicFavorite.mayControlMusic() else { return }
            let reply = await MusicControl.osascript(MusicFavorite.readScript)
            guard let self, generation == self.favoriteGeneration, self.track.map(Self.songKey) == key else { return }
            self.isFavorite = MusicFavorite.parse(reply)
        }
    }

    /// The star: makes the song a favourite in Music, or takes it out of the favourites. Quick clicks
    /// queue: each write starts once the one before it has finished, so Music ends up as the last
    /// click left it and only the last reply sets the star.
    func toggleFavorite() {
        guard canFavorite, let track else { return }
        let next = !(isFavorite ?? false)
        isFavorite = next   // optimistic; Music's reply confirms or corrects it
        let key = Self.songKey(track)
        favoriteGeneration += 1
        let generation = favoriteGeneration
        favoriteWriting = key
        favoriteWrites += 1
        let previous = favoriteWrite
        let script = MusicFavorite.setScript(next, title: track.title)
        favoriteWrite = Task { [weak self] in
            await previous?.value
            let reply = await MusicControl.osascript(script)
            guard let self else { return }
            self.favoriteWrites -= 1
            if self.favoriteWrites == 0 { self.favoriteWriting = nil }
            guard generation == self.favoriteGeneration, self.track.map(Self.songKey) == key else { return }
            // No reply (permission refused, nothing playing, the song already over) puts the star
            // back to unknown.
            self.isFavorite = MusicFavorite.parse(reply)
        }
    }
}

/// Music's favourite flag (`favorited`, code pLov, on its track class), through AppleScript. Each
/// script checks that Music is running first, so a read in the moments after Music quits (the
/// track lingers for 2 s) can't launch it again.
enum MusicFavorite {
    static let readScript = """
        if application "Music" is running then
            tell application "Music" to return favorited of current track
        end if
        """

    /// Sets the flag only while `title` is still the song playing, so a click as one song ends can't
    /// mark the next one.
    static func setScript(_ favorite: Bool, title: String) -> String {
        """
        if application "Music" is running then
            tell application "Music"
                if name of current track is "\(escape(title))" then
                    set favorited of current track to \(favorite)
                    return favorited of current track
                end if
            end tell
        end if
        """
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    static func parse(_ reply: String?) -> Bool? {
        switch reply {
        case "true": true
        case "false": false
        default: nil
        }
    }

    /// Whether Open Island may already send Music Apple Events, found out without asking. False
    /// when macOS would have to ask first, when it was refused, or when Music isn't running.
    static func mayControlMusic() async -> Bool {
        await Task.detached(priority: .utility) {
            var target = AEAddressDesc()
            let bundleID = Array("com.apple.Music".utf8)
            guard AECreateDesc(DescType(typeApplicationBundleID), bundleID, bundleID.count, &target) == noErr else { return false }
            defer { AEDisposeDesc(&target) }
            return AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard), AEEventID(typeWildCard), false) == noErr
        }.value
    }
}

#if DEBUG
extension NowPlayingService {
    func debugSet(track: Track?, artwork: NSImage?, playing: Bool, favorite: Bool? = nil) {
        self.track = track
        self.artwork = artwork
        accent = artwork?.vibrantColor() ?? .white
        waveColors = artwork?.waveformColors() ?? Self.plainWave
        isFavorite = favorite
        isPlaying = playing
    }
}
#endif

// MARK: - Helper protocol

enum HelperMessage: Sendable {
    struct Info: Sendable {
        var title: String
        var artist: String
        var album: String
        var duration: Double
        var elapsed: Double
        var rate: Double
        var timestamp: Double
        var playing: Bool
        var bundleID: String?
        var artworkHash: String?
        var artworkData: Data?
    }

    case info(Info)
    case empty
    case error(String)
}

/// Splits the helper's stdout into JSON lines. Called from the pipe's background queue.
final class HelperLineReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private let onMessage: @Sendable (HelperMessage) -> Void

    init(onMessage: @escaping @Sendable (HelperMessage) -> Void) {
        self.onMessage = onMessage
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
            if let message = Self.parse(line) { onMessage(message) }
        }
    }

    private static func parse(_ line: Data) -> HelperMessage? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        switch type {
        case "empty":
            return .empty
        case "error":
            return .error(object["message"] as? String ?? "Now Playing helper error")
        case "info":
            let artwork = (object["artwork"] as? String).flatMap { Data(base64Encoded: $0) }
            return .info(HelperMessage.Info(
                title: object["title"] as? String ?? "",
                artist: object["artist"] as? String ?? "",
                album: object["album"] as? String ?? "",
                duration: object["duration"] as? Double ?? 0,
                elapsed: object["elapsed"] as? Double ?? 0,
                rate: object["rate"] as? Double ?? 0,
                timestamp: object["timestamp"] as? Double ?? Date().timeIntervalSince1970,
                playing: object["playing"] as? Bool ?? false,
                bundleID: (object["parentBundle"] as? String) ?? (object["bundle"] as? String),
                artworkHash: object["artworkHash"] as? String,
                artworkData: artwork))
        default:
            return nil
        }
    }
}

// MARK: - MediaRemote commands

/// Thin wrapper over the private MediaRemote framework. Sending commands is still
/// allowed for ordinary apps on macOS 15.4+; only reading track info is restricted.
enum MediaRemote {
    enum Command: UInt32 {
        case play = 0
        case pause = 1
        case togglePlayPause = 2
        case stop = 3
        case nextTrack = 4
        case previousTrack = 5
    }

    private typealias SendCommand = @convention(c) (UInt32, CFDictionary?) -> Bool
    private typealias SetElapsedTime = @convention(c) (Double) -> Void

    nonisolated(unsafe) private static let handle = dlopen(
        "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)

    static func send(_ command: Command) {
        guard let handle, let symbol = dlsym(handle, "MRMediaRemoteSendCommand") else { return }
        _ = unsafeBitCast(symbol, to: SendCommand.self)(command.rawValue, nil)
    }

    static func seek(to seconds: Double) {
        guard let handle, let symbol = dlsym(handle, "MRMediaRemoteSetElapsedTime") else { return }
        unsafeBitCast(symbol, to: SetElapsedTime.self)(seconds)
    }
}
