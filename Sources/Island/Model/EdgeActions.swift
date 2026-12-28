import Foundation

/// What the trackpad's top-edge buttons and drawn shapes can do. Each one is a search result, so it
/// runs exactly as it would from Search or Home.
enum EdgeActions {
    typealias Result = SearchService.Result

    /// How many buttons the top edge holds.
    static let buttonSlots = 5

    static let search = Result(id: "edge:search", section: .actions, title: "Search", subtitle: "Open Island",
                               icon: .symbol("magnifyingglass", .secondary), target: .action(.openSearch))
    static let voice = Result(id: "a:voice", section: .actions, title: "Talk to Apple Intelligence", subtitle: "⌥ ⇧ Space",
                              icon: .symbol("waveform", .indigo), target: .action(.startVoice))
    static let shelf = Result(id: "a:shelf", section: .actions, title: "Open the Shelf", subtitle: "Open Island",
                              icon: .symbol("tray.full.fill", .accent), target: .action(.openShelf))
    static let timer = Result(id: "a:timer:600", section: .actions, title: "Start a 10 minutes timer", subtitle: "Timer",
                              icon: .symbol("timer", .timer), target: .action(.startTimer(600)))
    static let stopwatch = Result(id: "a:stopwatch", section: .actions, title: "Start the stopwatch", subtitle: "Stopwatch",
                                  icon: .symbol("stopwatch.fill", .timer), target: .action(.startStopwatch))
    static let playPause = Result(id: "edge:playpause", section: .actions, title: "Play / Pause", subtitle: "What's playing",
                                  icon: .symbol("playpause.fill", .secondary), target: .action(.playPause))
    static let nextTrack = Result(id: "edge:next", section: .actions, title: "Next", subtitle: "What's playing",
                                  icon: .symbol("forward.fill", .secondary), target: .action(.nextTrack))
    static let previousTrack = Result(id: "edge:previous", section: .actions, title: "Previous", subtitle: "What's playing",
                                      icon: .symbol("backward.fill", .secondary), target: .action(.previousTrack))
    static let mute = Result(id: "edge:mute", section: .actions, title: "Mute", subtitle: "Sound",
                             icon: .symbol("speaker.slash.fill", .secondary), target: .action(.toggleMute))
    static let missionControl = app(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
    static let apps = app(URL(fileURLWithPath: "/System/Applications/Apps.app"))

    /// Everything offered in Settings, before your own apps and shortcuts.
    static var builtIn: [Result] {
        var list = [search, voice, shelf, timer, stopwatch, playPause, nextTrack, previousTrack, mute]
        for app in [missionControl, apps] {
            if case .app(let url) = app.target, FileManager.default.fileExists(atPath: url.path) { list.append(app) }
        }
        return list + AppActions.systemCommandResults
    }

    static func app(_ url: URL) -> Result {
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return Result(id: "app:" + url.path, section: .apps, title: name, subtitle: "Application",
                      icon: .file(url), target: .app(url))
    }

    static func shortcut(_ name: String) -> Result {
        Result(id: "shortcut:" + name, section: .shortcuts, title: name, subtitle: "Run shortcut",
               icon: .file(URL(fileURLWithPath: "/System/Applications/Shortcuts.app")), target: .shortcut(name))
    }

    private static func system(_ id: String) -> Result? {
        AppActions.systemCommandResults.first { $0.id == id }
    }

    static var defaultButtons: [Result?] {
        let buttons: [Result?] = [search, voice, system("act:screenshot"), missionControl, shelf]
        return buttons + Array(repeating: nil, count: max(0, buttonSlots - buttons.count))
    }

    static var defaultShapes: [String: Result] {
        var shapes: [String: Result] = [EdgeShape.circle.rawValue: search, EdgeShape.check.rawValue: voice,
                                        EdgeShape.square.rawValue: shelf]
        if let screenshot = system("act:screenshot") { shapes[EdgeShape.triangle.rawValue] = screenshot }
        if let appearance = system("act:appearance") { shapes[EdgeShape.zigzag.rawValue] = appearance }
        return shapes
    }
}

extension SearchService.Result {
    /// The title on an edge button, short enough for a tile.
    var edgeTitle: String {
        switch target {
        case .action(.startVoice): "Talk"
        case .action(.openSearch): "Search"
        case .action(.playPause): "Play"
        case .action(.toggleMute): "Mute"
        default:
            if id == "act:appearance" { "Dark Mode" } else if id == "act:lock" { "Lock" } else { tileTitle }
        }
    }
}
