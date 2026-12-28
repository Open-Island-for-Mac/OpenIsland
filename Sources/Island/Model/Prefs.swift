import Foundation
import Observation

/// User settings, persisted in UserDefaults. Every change posts `Prefs.didChange`.
@MainActor
@Observable
final class Prefs {
    static let shared = Prefs()
    static let didChange = Notification.Name("IslandPrefsDidChange")

    var openOnHover: Bool { didSet { save(openOnHover, Key.openOnHover) } }
    var hoverDelay: Double { didSet { save(hoverDelay, Key.hoverDelay) } }
    var haptics: Bool { didSet { save(haptics, Key.haptics) } }
    var showMenuBarIcon: Bool { didSet { save(showMenuBarIcon, Key.showMenuBarIcon) } }
    var showWithoutNotch: Bool { didSet { save(showWithoutNotch, Key.showWithoutNotch) } }
    var searchHotKey: Bool { didSet { save(searchHotKey, Key.searchHotKey) } }
    var assistant: Bool { didSet { save(assistant, Key.assistant) } }
    var voiceHotKey: Bool { didSet { save(voiceHotKey, Key.voiceHotKey) } }
    var speakAnswers: Bool { didSet { save(speakAnswers, Key.speakAnswers) } }

    var nowPlaying: Bool { didSet { save(nowPlaying, Key.nowPlaying) } }
    var artworkTint: Bool { didSet { save(artworkTint, Key.artworkTint) } }
    var musicReactive: Bool { didSet { save(musicReactive, Key.musicReactive) } }
    var clockMirror: Bool { didSet { save(clockMirror, Key.clockMirror) } }
    var appleTimers: Bool { didSet { save(appleTimers, Key.appleTimers) } }
    var calendar: Bool { didSet { save(calendar, Key.calendar) } }
    var downloads: Bool { didSet { save(downloads, Key.downloads) } }
    var battery: Bool { didSet { save(battery, Key.battery) } }
    var audioDevices: Bool { didSet { save(audioDevices, Key.audioDevices) } }
    var privacyDots: Bool { didSet { save(privacyDots, Key.privacyDots) } }
    var volume: Bool { didSet { save(volume, Key.volume) } }
    var brightness: Bool { didSet { save(brightness, Key.brightness) } }
    var unlock: Bool { didSet { save(unlock, Key.unlock) } }
    var showActivityBubbles: Bool { didSet { save(showActivityBubbles, Key.showActivityBubbles) } }
    var saveChats: Bool { didSet { save(saveChats, Key.saveChats) } }
    var learnFromAppLaunches: Bool { didSet { save(learnFromAppLaunches, Key.learnFromAppLaunches) } }
    var assistantTools: Bool { didSet { save(assistantTools, Key.assistantTools) } }
    var searchFiles: Bool { didSet { save(searchFiles, Key.searchFiles) } }
    var searchShortcuts: Bool { didSet { save(searchShortcuts, Key.searchShortcuts) } }
    var searchWeb: Bool { didSet { save(searchWeb, Key.searchWeb) } }
    var webSearchEngine: String { didSet { save(webSearchEngine, Key.webSearchEngine) } }
    var timerSound: String { didSet { save(timerSound, Key.timerSound) } }
    var clipboardHistory: Bool { didSet { save(clipboardHistory, Key.clipboardHistory) } }
    var roundedCorners: Bool { didSet { save(roundedCorners, Key.roundedCorners) } }
    /// How round the screen corners are, as a multiple of the panel's own top corners (1 = the same as the screen).
    var cornerRoundness: Double { didSet { save(cornerRoundness, Key.cornerRoundness) } }
    /// Also draw the top corners, so a rounder setting rounds all four.
    var roundTopCorners: Bool { didSet { save(roundTopCorners, Key.roundTopCorners) } }
    static let roundnessRange: ClosedRange<Double> = 0.25...2
    var fillNotchStrip: Bool { didSet { save(fillNotchStrip, Key.fillNotchStrip) } }
    /// A two-finger swipe down on an idle island opens Search instead of Home.
    var swipeDownOpensSearch: Bool { didSet { save(swipeDownOpensSearch, Key.swipeDownOpensSearch) } }

    /// Holding `edgeKey` turns the trackpad's edges into controls.
    var trackpadEdges: Bool { didSet { save(trackpadEdges, Key.trackpadEdges) } }
    var edgeKey: String { didSet { save(edgeKey, Key.edgeKey) } }
    /// Keep the pointer still (and drop the trackpad's clicks) while an edge is in use.
    var edgeHoldsPointer: Bool { didSet { save(edgeHoldsPointer, Key.edgeHoldsPointer) } }
    /// The top edge's buttons, left to right; nil is an empty slot.
    var edgeButtons: [SearchService.Result?] { didSet { save(Self.encode(edgeButtons), Key.edgeButtons) } }
    /// What each drawn shape does, by `EdgeShape` raw value. A missing shape does nothing.
    var edgeShapes: [String: SearchService.Result] { didSet { save(Self.encode(edgeShapes), Key.edgeShapes) } }

    var edgeKeyChoice: EdgeKey { EdgeKey(rawValue: edgeKey) ?? .fn }

    private enum Key {
        static let swipeDownOpensSearch = "swipeDownOpensSearch"
        static let trackpadEdges = "trackpadEdges"
        static let edgeKey = "edgeKey"
        static let edgeHoldsPointer = "edgeHoldsPointer"
        static let edgeButtons = "edgeButtons"
        static let edgeShapes = "edgeShapes"
        static let roundedCorners = "roundedCorners"
        static let cornerRoundness = "cornerRoundness"
        static let roundTopCorners = "roundTopCorners"
        static let fillNotchStrip = "fillNotchStrip"
        static let openOnHover = "openOnHover"
        static let hoverDelay = "hoverDelay"
        static let haptics = "haptics"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let showWithoutNotch = "showWithoutNotch"
        static let searchHotKey = "searchHotKey"
        static let assistant = "assistant"
        static let voiceHotKey = "voiceHotKey"
        static let speakAnswers = "speakAnswers"
        static let nowPlaying = "nowPlaying"
        static let artworkTint = "artworkTint"
        static let musicReactive = "musicReactive"
        static let clockMirror = "clockMirror"
        static let appleTimers = "appleTimers"
        static let calendar = "calendar"
        static let downloads = "downloads"
        static let battery = "battery"
        static let audioDevices = "audioDevices"
        static let privacyDots = "privacyDots"
        static let volume = "volume"
        static let brightness = "brightness"
        static let unlock = "unlock"
        static let showActivityBubbles = "showActivityBubbles"
        static let saveChats = "saveChats"
        static let learnFromAppLaunches = "learnFromAppLaunches"
        static let assistantTools = "assistantTools"
        static let searchFiles = "searchFiles"
        static let searchShortcuts = "searchShortcuts"
        static let searchWeb = "searchWeb"
        static let webSearchEngine = "webSearchEngine"
        static let timerSound = "timerSound"
        static let clipboardHistory = "clipboardHistory"
    }

    private init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            Key.openOnHover: true,
            Key.hoverDelay: 0.25,
            Key.haptics: true,
            Key.showMenuBarIcon: true,
            Key.showWithoutNotch: true,
            Key.searchHotKey: true,
            Key.assistant: true,
            Key.voiceHotKey: true,
            Key.speakAnswers: true,
            Key.nowPlaying: true,
            Key.artworkTint: true,
            Key.musicReactive: true,
            Key.clockMirror: true,
            Key.appleTimers: true,
            // These two ask macOS for permission the first time, so they start off.
            Key.calendar: false,
            Key.downloads: false,
            Key.battery: true,
            Key.audioDevices: true,
            Key.privacyDots: true,
            Key.volume: true,
            Key.brightness: true,
            Key.unlock: true,
            Key.showActivityBubbles: true,
            Key.saveChats: true,
            Key.learnFromAppLaunches: true,
            Key.assistantTools: true,
            Key.searchFiles: true,
            Key.searchShortcuts: true,
            Key.searchWeb: true,
            Key.webSearchEngine: "google",
            Key.timerSound: "Glass",
            // Remembers what you copy, so it starts off and asks first.
            Key.clipboardHistory: false,
            Key.roundedCorners: true,
            Key.cornerRoundness: 1.0,
            Key.roundTopCorners: true,
            // Asks macOS for Screen Recording the first time, so it starts off.
            Key.fillNotchStrip: false,
            // Home stays the default: Apple's swipe-down-for-Search is documented for a touch screen.
            Key.swipeDownOpensSearch: false,
            // Nothing happens until the key is held, so the edges start on.
            Key.trackpadEdges: true,
            Key.edgeKey: EdgeKey.fn.rawValue,
            Key.edgeHoldsPointer: true,
        ])
        openOnHover = defaults.bool(forKey: Key.openOnHover)
        hoverDelay = defaults.double(forKey: Key.hoverDelay)
        haptics = defaults.bool(forKey: Key.haptics)
        showMenuBarIcon = defaults.bool(forKey: Key.showMenuBarIcon)
        showWithoutNotch = defaults.bool(forKey: Key.showWithoutNotch)
        searchHotKey = defaults.bool(forKey: Key.searchHotKey)
        assistant = defaults.bool(forKey: Key.assistant)
        voiceHotKey = defaults.bool(forKey: Key.voiceHotKey)
        speakAnswers = defaults.bool(forKey: Key.speakAnswers)
        nowPlaying = defaults.bool(forKey: Key.nowPlaying)
        artworkTint = defaults.bool(forKey: Key.artworkTint)
        musicReactive = defaults.bool(forKey: Key.musicReactive)
        clockMirror = defaults.bool(forKey: Key.clockMirror)
        appleTimers = defaults.bool(forKey: Key.appleTimers)
        calendar = defaults.bool(forKey: Key.calendar)
        downloads = defaults.bool(forKey: Key.downloads)
        battery = defaults.bool(forKey: Key.battery)
        audioDevices = defaults.bool(forKey: Key.audioDevices)
        privacyDots = defaults.bool(forKey: Key.privacyDots)
        volume = defaults.bool(forKey: Key.volume)
        brightness = defaults.bool(forKey: Key.brightness)
        unlock = defaults.bool(forKey: Key.unlock)
        showActivityBubbles = defaults.bool(forKey: Key.showActivityBubbles)
        saveChats = defaults.bool(forKey: Key.saveChats)
        learnFromAppLaunches = defaults.bool(forKey: Key.learnFromAppLaunches)
        assistantTools = defaults.bool(forKey: Key.assistantTools)
        searchFiles = defaults.bool(forKey: Key.searchFiles)
        searchShortcuts = defaults.bool(forKey: Key.searchShortcuts)
        searchWeb = defaults.bool(forKey: Key.searchWeb)
        webSearchEngine = defaults.string(forKey: Key.webSearchEngine) ?? "google"
        timerSound = defaults.string(forKey: Key.timerSound) ?? "Glass"
        clipboardHistory = defaults.bool(forKey: Key.clipboardHistory)
        roundedCorners = defaults.bool(forKey: Key.roundedCorners)
        cornerRoundness = min(max(defaults.double(forKey: Key.cornerRoundness), Self.roundnessRange.lowerBound), Self.roundnessRange.upperBound)
        roundTopCorners = defaults.bool(forKey: Key.roundTopCorners)
        fillNotchStrip = defaults.bool(forKey: Key.fillNotchStrip)
        swipeDownOpensSearch = defaults.bool(forKey: Key.swipeDownOpensSearch)
        trackpadEdges = defaults.bool(forKey: Key.trackpadEdges)
        edgeKey = defaults.string(forKey: Key.edgeKey) ?? EdgeKey.fn.rawValue
        edgeHoldsPointer = defaults.bool(forKey: Key.edgeHoldsPointer)
        var buttons = Self.decode([SearchService.Result?].self, defaults.data(forKey: Key.edgeButtons)) ?? EdgeActions.defaultButtons
        buttons += Array(repeating: nil, count: max(0, EdgeActions.buttonSlots - buttons.count))
        edgeButtons = Array(buttons.prefix(EdgeActions.buttonSlots))
        edgeShapes = Self.decode([String: SearchService.Result].self, defaults.data(forKey: Key.edgeShapes)) ?? EdgeActions.defaultShapes
    }

    private static func encode<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        guard let data, !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}
