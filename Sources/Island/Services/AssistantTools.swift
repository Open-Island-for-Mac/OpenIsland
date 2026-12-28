import AppKit
import FoundationModels

/// What Apple Intelligence may do on the Mac, wired up by the island model. Each returns a short
/// sentence the model can pass on ("Playing River Flows In You by Yiruma.").
struct AssistantActions: Sendable {
    /// Starts a timer and says whether it went to Apple's Clock (true) or is the island's own.
    var startTimer: (@MainActor @Sendable (TimeInterval) async -> Bool)?
    var openApp: (@MainActor @Sendable (String) -> Bool)?
    var playMusic: (@MainActor @Sendable (String) async -> String)?
    var playback: (@MainActor @Sendable (String) -> String)?
    var setVolume: (@MainActor @Sendable (Int) async -> String)?
    var runShortcut: (@MainActor @Sendable (String) -> String)?
    var addReminder: (@MainActor @Sendable (String) async -> String)?

    var tools: [any Tool] {
        [StartTimerTool(start: startTimer), OpenAppTool(open: openApp), PlayMusicTool(play: playMusic),
         PlaybackTool(control: playback), VolumeTool(set: setVolume), ShortcutTool(run: runShortcut),
         ReminderTool(add: addReminder)]
    }
}

/// "Set a 12 minute pasta timer."
struct StartTimerTool: Tool {
    let start: (@MainActor @Sendable (TimeInterval) async -> Bool)?

    let name = "start_timer"
    let description = "Starts a countdown timer on the Mac, shown in the island at the top of the screen."

    @Generable
    struct Arguments {
        @Guide(description: "Length of the timer in minutes, for example 12 or 0.5")
        var minutes: Double
    }

    func call(arguments: Arguments) async throws -> String {
        let seconds = max(1, min(arguments.minutes * 60, 24 * 3600))
        guard let start else { return "Timers aren't available." }
        let inClock = await start(seconds)
        return "Started a \(SearchService.describe(seconds)) timer\(inClock ? " in Clock" : "")."
    }
}

/// "Open Xcode."
struct OpenAppTool: Tool {
    let open: (@MainActor @Sendable (String) -> Bool)?

    let name = "open_app"
    let description = "Opens an installed Mac app by its name."

    @Generable
    struct Arguments {
        @Guide(description: "The app's name, for example Safari or Xcode")
        var name: String
    }

    func call(arguments: Arguments) async throws -> String {
        guard let open else { return "Opening apps isn't available." }
        return await open(arguments.name) ? "Opened \(arguments.name)." : "Couldn't find an app called \(arguments.name)."
    }
}

/// "Play River Flows in You by Yiruma."
struct PlayMusicTool: Tool {
    let play: (@MainActor @Sendable (String) async -> String)?

    let name = "play_music"
    let description = "Plays a song, album or artist in the Music app."

    @Generable
    struct Arguments {
        @Guide(description: "What to play, with the artist if the user said it, for example River Flows in You Yiruma")
        var query: String
    }

    func call(arguments: Arguments) async throws -> String {
        guard let play else { return "Music isn't available." }
        return await play(arguments.query)
    }
}

/// "Pause." "Skip this song."
struct PlaybackTool: Tool {
    let control: (@MainActor @Sendable (String) -> String)?

    let name = "control_playback"
    let description = "Pauses, resumes or skips whatever is playing on the Mac."

    @Generable
    struct Arguments {
        @Guide(description: "One of: play, pause, next, previous", .anyOf(["play", "pause", "next", "previous"]))
        var action: String
    }

    func call(arguments: Arguments) async throws -> String {
        guard let control else { return "Playback controls aren't available." }
        return await control(arguments.action)
    }
}

/// "Turn the volume down to 30 percent."
struct VolumeTool: Tool {
    let set: (@MainActor @Sendable (Int) async -> String)?

    let name = "set_volume"
    let description = "Sets the Mac's output volume."

    @Generable
    struct Arguments {
        @Guide(description: "Volume from 0 (silent) to 100 (loudest)", .range(0...100))
        var percent: Int
    }

    func call(arguments: Arguments) async throws -> String {
        guard let set else { return "Volume isn't available." }
        return await set(arguments.percent)
    }
}

/// "Run my Morning shortcut."
struct ShortcutTool: Tool {
    let run: (@MainActor @Sendable (String) -> String)?

    let name = "run_shortcut"
    let description = "Runs one of the user's shortcuts from the Shortcuts app by name."

    @Generable
    struct Arguments {
        @Guide(description: "The shortcut's name")
        var name: String
    }

    func call(arguments: Arguments) async throws -> String {
        guard let run else { return "Shortcuts aren't available." }
        return await run(arguments.name)
    }
}

/// "Remind me to call Mom."
struct ReminderTool: Tool {
    let add: (@MainActor @Sendable (String) async -> String)?

    let name = "add_reminder"
    let description = "Adds a reminder to the Reminders app."

    @Generable
    struct Arguments {
        @Guide(description: "What to be reminded about, for example Call Mom")
        var text: String
    }

    func call(arguments: Arguments) async throws -> String {
        guard let add else { return "Reminders aren't available." }
        return await add(arguments.text)
    }
}

/// Plays music in the Music app: from your library when the song is there, otherwise it finds the
/// song in the Apple Music catalogue (Apple's public search) and opens it in Music.
enum MusicControl {
    struct Song: Sendable {
        let name: String
        let artist: String
        let url: URL
    }

    static func play(_ query: String) async -> String {
        // The catalogue's search forgives typos ("River flows on you"), so use it to get the real title.
        let song = await catalogSong(query)
        let title = song?.name ?? query
        let artist = song?.artist ?? ""
        let script = """
            tell application "Music"
                set hits to (search library playlist 1 for "\(escape(title))" only songs)
                if hits is {} then return ""
                set chosen to item 1 of hits
                repeat with candidate in hits
                    if artist of candidate contains "\(escape(artist))" then
                        set chosen to contents of candidate
                        exit repeat
                    end if
                end repeat
                play chosen
                return (name of chosen) & " by " & (artist of chosen)
            end tell
            """
        if let playing = await osascript(script), !playing.isEmpty {
            return "Playing \(playing)."
        }
        guard let song else { return "Couldn't find \(query) in your library or on Apple Music." }
        var parts = URLComponents(url: song.url, resolvingAgainstBaseURL: false)
        parts?.scheme = "music"
        NSWorkspace.shared.open(parts?.url ?? song.url)
        return "\(song.name) by \(song.artist) isn't in your library, so I opened it in Music for you to play."
    }

    static func setVolume(_ percent: Int) async -> String {
        let level = max(0, min(100, percent))
        _ = await osascript("set volume output volume \(level)")
        return "Volume set to \(level) percent."
    }

    private static func catalogSong(_ query: String) async -> Song? {
        var parts = URLComponents(string: "https://itunes.apple.com/search")!
        parts.queryItems = [.init(name: "term", value: query), .init(name: "entity", value: "song"), .init(name: "limit", value: "1"),
                            .init(name: "country", value: Locale.current.region?.identifier ?? "US")]
        guard let url = parts.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (json["results"] as? [[String: Any]])?.first,
              let name = first["trackName"] as? String, let artist = first["artistName"] as? String,
              let link = (first["trackViewUrl"] as? String).flatMap(URL.init(string:)) else { return nil }
        return Song(name: name, artist: artist, url: link)
    }

    /// Runs AppleScript off the main thread and returns what it printed. macOS asks once before
    /// Island may control Music.
    static func osascript(_ source: String) async -> String? {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", source]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
