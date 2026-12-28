import AppKit
import Observation
import SwiftUI

/// Spotlight in the island: apps, files, a calculator, quick actions and a web fallback.
@MainActor
@Observable
final class SearchService {
    enum Action: Equatable, Codable {
        case startTimer(TimeInterval)
        case startStopwatch
        case startVoice
        case openShelf
        case enableClipboard
        case openSettings
        case quit
        // For the trackpad's edge buttons and shapes.
        case openSearch
        case playPause
        case nextTrack
        case previousTrack
        case toggleMute

        /// Hands the island to another panel instead of closing it.
        var keepsIslandOpen: Bool {
            self == .openShelf || self == .startVoice || self == .enableClipboard || self == .openSearch
        }
    }

    /// The four places search can be narrowed to, as in Apple's own island (⌘1 to ⌘4).
    enum Scope: String, CaseIterable, Identifiable {
        case applications, files, actions, clipboard
        var id: String { rawValue }

        var title: String {
            switch self {
            case .applications: "Applications"
            case .files: "Files"
            case .actions: "Actions"
            case .clipboard: "Clipboard"
            }
        }

        var symbol: String {
            switch self {
            case .applications: "square.grid.2x2"
            case .files: "folder"
            case .actions: "square.2.layers.3d"
            case .clipboard: "doc.on.clipboard"
            }
        }

        var shortcut: String { "⌘\(Scope.allCases.firstIndex(of: self)! + 1)" }
    }

    struct Result: Identifiable, Equatable, Codable {
        enum Section: String, Codable {
            case ai = "Apple Intelligence", top = "Top Hit", actions = "Actions", shortcuts = "Shortcuts",
                 apps = "Applications", files = "Files", web = "Web", clipboard = "Clipboard", categories = "Search in"
        }
        enum Icon: Equatable, Codable {
            case file(URL)
            case symbol(String, Tint)
            /// A bare white glyph, as on Apple's category rows.
            case glyph(String)
        }
        enum Target: Equatable, Codable {
            case app(URL)
            case file(URL)
            case copy(String)
            case action(Action)
            case web(String)
            case ask(String)
            /// A link: mailto:, maps://, x-apple.systempreferences:…
            case url(String)
            /// One of the user's Shortcuts, by name.
            case shortcut(String)
            /// AppleScript for a scriptable app (Notes, Reminders, System Events).
            case script(String)
            case command(String, [String])
            /// Picks a search category (Applications, Files, Actions or Clipboard).
            case scope(String)
            /// A line of information; Return does nothing.
            case note

            /// Worth remembering for Home (not one-off answers, sums or web searches).
            var isRepeatable: Bool {
                switch self {
                case .copy, .web, .ask, .scope, .note: false
                default: true
                }
            }
        }

        let id: String
        var section: Section
        var title: String
        var subtitle: String
        var icon: Icon
        var target: Target
        /// Shown at the end of the row, such as the ⌘1 on a category.
        var hint: String? = nil
    }

    struct App: Sendable {
        let name: String
        let url: URL
        let key: String   // lowercased name for matching
    }

    var query = "" {
        didSet {
            guard query != oldValue else { return }
            pinnedID = nil
            selection = 0
            scheduleUpdate()
        }
    }
    /// The category search is narrowed to, if any.
    var scope: Scope? {
        didSet {
            guard scope != oldValue else { return }
            pinnedID = nil
            selection = 0
            fileHits = []
            recentFiles = []
            scheduleUpdate()
        }
    }
    /// Search's Clipboard category reads from here.
    @ObservationIgnored weak var clipboard: ClipboardHistory?
    @ObservationIgnored private var recentFiles: [Result] = []
    private(set) var results: [Result] = []
    private(set) var suggestions: [Result] = []
    var selection = 0 {
        didSet {
            let list = query.isEmpty ? suggestions : results
            if list.indices.contains(selection), selection != 0 || pinnedID != nil { pinnedID = list[selection].id }
        }
    }
    /// The row the user moved to, so results arriving later (Spotlight) don't move the selection.
    @ObservationIgnored private var pinnedID: String?

    @ObservationIgnored var onAction: ((Action) -> Void)?
    /// Called after a result was opened, so the island can close.
    @ObservationIgnored var onFinished: (() -> Void)?
    /// Hands a question to Apple Intelligence; the island stays open to show the answer.
    @ObservationIgnored var onAsk: ((String) -> Void)?
    @ObservationIgnored var assistantAvailable: () -> Bool = { false }
    /// What search includes, from Settings › Search.
    @ObservationIgnored var includeFiles = true
    @ObservationIgnored var includeShortcuts = true
    @ObservationIgnored var includeWeb = true
    @ObservationIgnored var webEngine = WebEngine.google

    enum WebEngine: String, CaseIterable, Identifiable {
        case google, bing, duckDuckGo, ecosia, yahoo
        var id: String { rawValue }
        var name: String {
            switch self {
            case .google: "Google"
            case .bing: "Bing"
            case .duckDuckGo: "DuckDuckGo"
            case .ecosia: "Ecosia"
            case .yahoo: "Yahoo"
            }
        }
        var prefix: String {
            switch self {
            case .google: "https://www.google.com/search?q="
            case .bing: "https://www.bing.com/search?q="
            case .duckDuckGo: "https://duckduckgo.com/?q="
            case .ecosia: "https://www.ecosia.org/search?q="
            case .yahoo: "https://search.yahoo.com/search?p="
            }
        }
    }

    /// Called whenever a result is used, so Home can learn what you reach for.
    @ObservationIgnored var onUsed: ((Result) -> Void)?

    @ObservationIgnored private var shortcuts: [String] = []
    @ObservationIgnored private var shortcutsLoadedAt: Date?

    @ObservationIgnored private var apps: [App] = []
    @ObservationIgnored private var appsLoadedAt: Date?
    @ObservationIgnored private var fileHits: [Result] = []
    @ObservationIgnored private var fileQuery: NSMetadataQuery?
    @ObservationIgnored private var fileObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var updateTask: Task<Void, Never>?
    @ObservationIgnored private var launchCounts: [String: Int] =
        UserDefaults.standard.dictionary(forKey: "searchLaunchCounts") as? [String: Int] ?? [:]

    /// Height of the results panel for the current content, so the window knows what to catch.
    var panelHeight: CGFloat {
        let rows = query.isEmpty ? suggestions.count : results.count
        guard rows > 0 else { return 0 }
        let headers = CGFloat(Set((query.isEmpty ? suggestions : results).map(\.section)).subtracting([.categories]).count)
        return min(340, CGFloat(rows) * 44 + headers * 24 + Space.m * 2)
    }

    // MARK: Session

    func begin() {
        scope = nil
        query = ""
        selection = 0
        results = []
        loadAppsIfNeeded()
        loadShortcutsIfNeeded()
        rebuildSuggestions()
    }

    func end() {
        updateTask?.cancel()
        stopFileQuery()
        scope = nil
        query = ""
        results = []
    }

    /// ⌘1 to ⌘4: narrow search to a category; the same key again goes back to everything.
    func toggleScope(_ scope: Scope) {
        self.scope = self.scope == scope ? nil : scope
    }

    /// Rebuild what's shown for an empty query (the clipboard changed, or permission was granted).
    func refresh() { rebuildSuggestions() }

    func move(_ delta: Int) {
        let count = query.isEmpty ? suggestions.count : results.count
        guard count > 0 else { return }
        selection = (selection + delta + count) % count
    }

    func activateSelected() {
        let list = query.isEmpty ? suggestions : results
        guard list.indices.contains(selection) else { return }
        activate(list[selection])
    }

    /// Tab: ask Apple Intelligence about whatever is typed.
    func askCurrent() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, assistantAvailable() else { return }
        onAsk?(text)
    }

    /// For the assistant's open_app tool.
    func openApp(named name: String) -> Bool {
        guard let app = scoredApps(for: name).first?.app, (Self.score(app.key, name.lowercased()) ?? 0) >= 500 else { return false }
        NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    func activate(_ result: Result) {
        if result.target.isRepeatable { onUsed?(result) }
        if case .ask(let text) = result.target {
            onAsk?(text)
            return
        }
        // Picking a category, or reading a note, never closes the island.
        if case .scope(let raw) = result.target {
            scope = Scope(rawValue: raw)
            return
        }
        if case .note = result.target { return }
        switch result.target {
        case .app(let url):
            launchCounts[url.path, default: 0] += 1
            UserDefaults.standard.set(launchCounts, forKey: "searchLaunchCounts")
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        case .file(let url):
            NSWorkspace.shared.open(url)
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .action(let action):
            onAction?(action)
            if action.keepsIslandOpen { return }
        case .ask:
            break
        case .url(let link):
            if let url = URL(string: link) { NSWorkspace.shared.open(url) }
        case .shortcut(let name):
            Self.run("/usr/bin/shortcuts", ["run", name])
        case .script(let source):
            Self.run("/usr/bin/osascript", ["-e", source])
        case .command(let path, let arguments):
            Self.run(path, arguments)
        case .scope, .note:
            break
        case .web(let text):
            // URLComponents leaves "+" alone, which search engines read as a space ("c++" → "c").
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "+&=#")
            let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
            if let url = URL(string: webEngine.prefix + encoded) { NSWorkspace.shared.open(url) }
        }
        onFinished?()
    }

    /// Runs a helper tool without waiting for it.
    private static func run(_ path: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    func reveal(_ result: Result) {
        switch result.target {
        case .app(let url), .file(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
            onFinished?()
        default:
            activate(result)
        }
    }

    // MARK: Building results

    private func scheduleUpdate() {
        updateTask?.cancel()
        updateTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            guard let self, !Task.isCancelled else { return }
            self.rebuild()
            if self.includeFiles { self.startFileQuery(for: self.query) }
        }
    }

    private func rebuild() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            results = []
            rebuildSuggestions()
            return
        }
        if scope != nil {
            apply(scopedResults(for: text))
            return
        }
        var list: [Result] = []

        let calculation = Calculator.evaluate(text).map { value -> Result in
            let formatted = Calculator.format(value)
            return Result(id: "calc", section: .top, title: "= \(formatted)", subtitle: "Press Return to copy",
                          icon: .symbol("equal.square.fill", .accent), target: .copy(formatted))
        }
        let actions = Self.actions(for: text) + AppActions.results(for: text)
        let apps = scoredApps(for: text).prefix(5)
        // A "good" match: an app whose name (or a word in it, or its initials) starts with the text.
        let strongApp = (apps.first?.score ?? 0) >= 650
        let hasGoodMatch = calculation != nil || !actions.isEmpty || strongApp

        // With no good match, or when it reads like a question, Apple Intelligence is the top hit.
        let ask = assistantAvailable() && text.count >= 2
            ? Result(id: "ask", section: .ai, title: "Ask Apple Intelligence", subtitle: "“\(text)” · Tab",
                     icon: .symbol("apple.intelligence", .accent), target: .ask(text))
            : nil
        let askFirst = ask != nil && (!hasGoodMatch || Self.looksLikeQuestion(text))
        if askFirst, let ask { list.append(ask) }

        if let calculation { list.append(calculation) }
        let appRows = apps.map { app, _ in
            Result(id: "app:" + app.url.path, section: .apps, title: app.name, subtitle: "Application",
                   icon: .file(app.url), target: .app(app.url))
        }
        if strongApp, !askFirst, calculation == nil, var top = appRows.first {
            // An app whose name you're typing beats actions that merely share a prefix
            // ("not" is Notes, not Notifications Settings; "qui" is QuickTime, not Quit).
            top.section = .top
            list.append(top)
            // What you can do in that app, right under it (Notes › New Note).
            if let app = apps.first?.app {
                list += AppActions.results(forApp: app.name).map { var action = $0; action.section = .top; return action }
            }
            list += actions
            list += appRows.dropFirst()
        } else {
            list += actions
            list += appRows
        }
        if includeShortcuts { list += matchingShortcuts(for: text) }
        // Keep earlier Spotlight hits that still match while the new query gathers.
        let needle = text.lowercased()
        list += fileHits.filter { $0.title.lowercased().contains(needle) }
        if !askFirst, let ask { list.append(ask) }
        if includeWeb {
            list.append(Result(id: "web", section: .web, title: "Search the web for “\(text)”", subtitle: webEngine.name,
                               icon: .symbol("safari.fill", .accent), target: .web(text)))
        }

        apply(list)
    }

    private func apply(_ list: [Result]) {
        results = list
        if let pinnedID, let index = list.firstIndex(where: { $0.id == pinnedID }) {
            selection = index
        } else {
            selection = min(selection, max(0, list.count - 1))
        }
    }

    private func appRow(_ app: App) -> Result {
        Result(id: "app:" + app.url.path, section: .apps, title: app.name, subtitle: "Application",
               icon: .file(app.url), target: .app(app.url))
    }

    /// What you typed, searched only inside the chosen category.
    private func scopedResults(for text: String) -> [Result] {
        let needle = text.lowercased()
        switch scope {
        case .applications, nil:
            return scoredApps(for: text).prefix(10).map { appRow($0.app) }
        case .files:
            return fileHits.filter { $0.title.lowercased().contains(needle) }
        case .actions:
            var list = Self.actions(for: text) + AppActions.results(for: text)
            if includeShortcuts { list += matchingShortcuts(for: text) }
            return list
        case .clipboard:
            return clipboardRows().filter { row in
                if case .copy(let copied) = row.target { return copied.lowercased().contains(needle) }
                return false
            }
        }
    }

    /// The four categories, or the chosen category's own list before anything is typed.
    private func rebuildSuggestions() {
        loadAppsIfNeeded()
        switch scope {
        case nil:
            suggestions = Scope.allCases.map { scope in
                Result(id: "scope:" + scope.rawValue, section: .categories, title: scope.title, subtitle: "",
                       icon: .glyph(scope.symbol), target: .scope(scope.rawValue), hint: scope.shortcut)
            }
        case .applications:
            suggestions = apps
                .sorted { a, b in
                    let (x, y) = (launchCounts[a.url.path, default: 0], launchCounts[b.url.path, default: 0])
                    return x != y ? x > y : a.name < b.name
                }
                .prefix(10).map(appRow)
        case .files:
            suggestions = recentFiles.isEmpty
                ? [Result(id: "note:files", section: .files, title: includeFiles ? "No recent files" : "File search is off",
                          subtitle: includeFiles ? "Files you open appear here" : "Turn it on in Settings › Search",
                          icon: .glyph("folder"), target: .note)]
                : recentFiles
        case .actions:
            let shortcutRows = includeShortcuts ? shortcuts.prefix(6).map { name in
                Result(id: "shortcut:" + name, section: .shortcuts, title: name, subtitle: "Run shortcut",
                       icon: .file(URL(fileURLWithPath: "/System/Applications/Shortcuts.app")), target: .shortcut(name))
            } : []
            suggestions = [
                Result(id: "a:timer5", section: .actions, title: "Start a 5 minute timer", subtitle: "Type “timer 25” for any length",
                       icon: .symbol("timer", .timer), target: .action(.startTimer(300))),
                Result(id: "a:stopwatch", section: .actions, title: "Start the stopwatch", subtitle: "Stopwatch",
                       icon: .symbol("stopwatch.fill", .timer), target: .action(.startStopwatch)),
                Result(id: "a:shelf", section: .actions, title: "Open the Shelf", subtitle: "Drop files on the island to keep them handy",
                       icon: .symbol("tray.full.fill", .accent), target: .action(.openShelf)),
                Result(id: "a:voice", section: .actions, title: "Talk to Apple Intelligence", subtitle: "⌥ ⇧ Space",
                       icon: .symbol("waveform", .indigo), target: .action(.startVoice)),
            ] + shortcutRows
        case .clipboard:
            suggestions = clipboardRows()
        }
        selection = 0
    }

    private func clipboardRows() -> [Result] {
        let settings = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        switch clipboard?.access ?? .off {
        case .off:
            return [Result(id: "clip:on", section: .clipboard, title: "Turn on clipboard history",
                           subtitle: "Remembers text you copy. Kept in memory only.",
                           icon: .glyph("doc.on.clipboard"), target: .action(.enableClipboard))]
        case .needsSetting:
            return [Result(id: "clip:allow", section: .clipboard, title: "Allow Open Island to read the clipboard",
                           subtitle: "Privacy & Security › Paste from Other Apps › Always Allow",
                           icon: .glyph("lock.open"), target: .url(settings))]
        case .denied:
            return [Result(id: "clip:denied", section: .clipboard, title: "Clipboard access is blocked",
                           subtitle: "Allow it in Privacy & Security › Paste from Other Apps",
                           icon: .glyph("lock"), target: .url(settings))]
        case .allowed:
            let items = clipboard?.items ?? []
            guard !items.isEmpty else {
                return [Result(id: "clip:none", section: .clipboard, title: "Nothing copied yet",
                               subtitle: "Text you copy appears here", icon: .glyph("doc.on.clipboard"), target: .note)]
            }
            return items.map { item in
                let firstLine = item.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? item.text
                return Result(id: "clip:" + item.id.uuidString, section: .clipboard,
                              title: String(firstLine.prefix(90)),
                              subtitle: item.date.formatted(.relative(presentation: .named)),
                              icon: .glyph("doc.on.clipboard"), target: .copy(item.text))
            }
        }
    }

    /// Quick actions understood from what's typed: "timer 10", "25m", "1h30m", "stopwatch", "shelf"…
    static func actions(for text: String) -> [Result] {
        let lower = text.lowercased()
        var list: [Result] = []
        if let seconds = parseDuration(lower) {
            list.append(Result(id: "a:timer:\(Int(seconds))", section: .actions, title: "Start a \(describe(seconds)) timer",
                               subtitle: "Timer", icon: .symbol("timer", .timer),
                               target: .action(.startTimer(seconds))))
        }
        let words: [(String, Result)] = [
            ("stopwatch", Result(id: "a:stopwatch", section: .actions, title: "Start the stopwatch", subtitle: "Stopwatch",
                                 icon: .symbol("stopwatch.fill", .timer), target: .action(.startStopwatch))),
            ("shelf", Result(id: "a:shelf", section: .actions, title: "Open the Shelf", subtitle: "Open Island",
                             icon: .symbol("tray.full.fill", .accent), target: .action(.openShelf))),
            ("voice", Result(id: "a:voice", section: .actions, title: "Talk to Apple Intelligence", subtitle: "⌥ ⇧ Space",
                             icon: .symbol("waveform", .indigo), target: .action(.startVoice))),
            ("talk", Result(id: "a:voice", section: .actions, title: "Talk to Apple Intelligence", subtitle: "⌥ ⇧ Space",
                            icon: .symbol("waveform", .indigo), target: .action(.startVoice))),
            ("settings", Result(id: "a:settings", section: .actions, title: "Open Island Settings", subtitle: "Open Island",
                                icon: .symbol("gearshape.fill", .secondary), target: .action(.openSettings))),
            ("quit island", Result(id: "a:quit", section: .actions, title: "Quit Open Island", subtitle: "Open Island",
                                   icon: .symbol("power", .danger), target: .action(.quit))),
        ]
        // Quitting needs the whole word; everything else matches from 3 letters.
        for (word, result) in words where word == "quit island" ? (lower == "quit" || lower == "quit island")
                                                                    : (lower.count >= 3 && word.hasPrefix(lower)) {
            list.append(result)
        }
        return list
    }

    static func looksLikeQuestion(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.hasSuffix("?") { return true }
        let starters = ["what", "why", "how", "who", "when", "where", "which", "can ", "could ", "should ", "is ", "are ",
                        "do ", "does ", "explain", "write", "summarize", "summarise", "translate", "define", "tell me", "help me"]
        return lower.split(separator: " ").count >= 3 && starters.contains { lower.hasPrefix($0) }
    }

    static func parseDuration(_ text: String) -> TimeInterval? {
        // "start a 5 minute timer", "set a timer for 10 minutes", "timer 25": drop the filler around the
        // length. Once the word "timer" is there, a bare number means minutes.
        var words = text.split(separator: " ").map(String.init)
        let hadPrefix = words.contains("timer")
        if hadPrefix {
            let filler: Set<String> = ["start", "set", "begin", "create", "make", "a", "an", "the", "new", "timer", "for", "of", "me", "please"]
            words.removeAll { filler.contains($0) }
        }
        let body = words.joined(separator: " ")
        let units: [(String, Double)] = [("hours", 3600), ("hour", 3600), ("hrs", 3600), ("hr", 3600), ("h", 3600),
                                         ("minutes", 60), ("minute", 60), ("mins", 60), ("min", 60), ("m", 60),
                                         ("seconds", 1), ("second", 1), ("secs", 1), ("sec", 1), ("s", 1)]
        var total: Double = 0
        var rest = Substring(body.replacingOccurrences(of: " ", with: ""))
        var sawUnit = false
        while !rest.isEmpty {
            let digits = rest.prefix { $0.isNumber || $0 == "." }
            guard !digits.isEmpty, let value = Double(digits) else { return nil }
            rest = rest.dropFirst(digits.count)
            if let unit = units.first(where: { rest.hasPrefix($0.0) }) {
                total += value * unit.1
                rest = rest.dropFirst(unit.0.count)
                sawUnit = true
            } else if rest.isEmpty && hadPrefix {
                total += value * 60   // "timer 10" means minutes
                sawUnit = true
            } else {
                return nil
            }
        }
        guard sawUnit, total >= 1, total <= 24 * 3600 else { return nil }
        return total
    }

    nonisolated static func describe(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) hour") }
        if m > 0 { parts.append("\(m) minute") }
        if sec > 0 { parts.append("\(sec) second") }
        return parts.joined(separator: " ")
    }

    // MARK: Shortcuts

    /// For the assistant: runs the shortcut whose name best matches.
    func runShortcut(named name: String) -> String {
        loadShortcutsIfNeeded()
        let wanted = name.lowercased()
        guard let best = shortcuts
            .compactMap({ shortcut in Self.score(shortcut.lowercased(), wanted).map { (shortcut, $0) } })
            .max(by: { $0.1 < $1.1 }), best.1 >= 400 else {
            return "Couldn't find a shortcut called \(name)."
        }
        Self.run("/usr/bin/shortcuts", ["run", best.0])
        return "Running your \(best.0) shortcut."
    }

    private func matchingShortcuts(for text: String) -> [Result] {
        let q = text.lowercased()
        guard q.count >= 2 else { return [] }
        let shortcutsApp = URL(fileURLWithPath: "/System/Applications/Shortcuts.app")
        return shortcuts
            .compactMap { name -> (String, Int)? in
                if let score = Self.score(name.lowercased(), q) { return (name, score) }
                if q.hasPrefix("run "), let score = Self.score(name.lowercased(), String(q.dropFirst(4))) { return (name, score) }
                return nil
            }
            .filter { $0.1 >= 500 }
            .sorted { $0.1 > $1.1 }
            .prefix(4)
            .map { name, _ in
                Result(id: "shortcut:" + name, section: .shortcuts, title: name, subtitle: "Run shortcut",
                       icon: .file(shortcutsApp), target: .shortcut(name))
            }
    }

    /// Your Shortcuts, from the `shortcuts` command-line tool.
    func loadShortcutsIfNeeded() {
        if let loaded = shortcutsLoadedAt, Date().timeIntervalSince(loaded) < 300 { return }
        shortcutsLoadedAt = Date()
        Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let names = String(decoding: data, as: UTF8.self)
                .split(separator: "\n").map(String.init)
                // Island's own helper for Clock timers isn't something to run from search or by voice.
                .filter { !$0.isEmpty && $0 != AppleTimerService.shortcutName }
            await MainActor.run { [weak self] in self?.shortcuts = names }
        }
    }

    // MARK: Apps

    private func loadAppsIfNeeded() {
        if let loaded = appsLoadedAt, Date().timeIntervalSince(loaded) < 600 { return }
        appsLoadedAt = Date()
        Task.detached(priority: .userInitiated) {
            let found = Self.enumerateApps()
            await MainActor.run { [weak self] in
                self?.apps = found
                self?.rebuildSuggestions()
            }
        }
    }

    /// Lists apps straight from disk, so search works even if Spotlight indexing is off.
    nonisolated private static func enumerateApps() -> [App] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let roots = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                     "/System/Volumes/Preboot/Cryptexes/App/System/Applications", "/System/Library/CoreServices/Applications",
                     home.appendingPathComponent("Applications").path]
        var seen = Set<String>()
        var apps: [App] = []
        func add(_ url: URL) {
            let name = fm.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            guard seen.insert(name.lowercased()).inserted else { return }
            apps.append(App(name: name, url: url, key: name.lowercased()))
        }
        for root in roots {
            guard let entries = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil,
                                                            options: [.skipsHiddenFiles]) else { continue }
            for entry in entries {
                if entry.pathExtension == "app" {
                    add(entry)
                } else if (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                          let inner = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    inner.filter { $0.pathExtension == "app" }.forEach(add)   // e.g. /Applications/Adobe Photoshop/…
                }
            }
        }
        add(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        return apps
    }

    private func scoredApps(for text: String) -> [(app: App, score: Int)] {
        let q = text.lowercased()
        return apps
            .compactMap { app -> (app: App, score: Int)? in
                guard let score = Self.score(app.key, q) else { return nil }
                return (app, score + min(launchCounts[app.url.path, default: 0] * 15, 150))
            }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.app.name < $1.app.name }
    }

    /// Prefix beats word-start beats initials beats substring beats in-order letters.
    static func score(_ name: String, _ q: String) -> Int? {
        if name == q { return 1000 }
        if name.hasPrefix(q) { return 900 - min(name.count - q.count, 50) }
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "." })
        if words.contains(where: { $0.hasPrefix(q) }) { return 700 }
        let initials = String(words.compactMap(\.first))
        if q.count >= 2, initials.hasPrefix(q) { return 650 }
        if name.contains(q) { return 500 }
        var index = name.startIndex
        for char in q {
            guard let found = name[index...].firstIndex(of: char) else { return nil }
            index = name.index(after: found)
        }
        return q.count >= 2 ? 200 : nil
    }

    // MARK: Files (Spotlight)

    private func startFileQuery(for text: String) {
        stopFileQuery()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            if scope == .files, includeFiles { startRecentFilesQuery() }
            return
        }
        if let scope, scope != .files { return }
        guard trimmed.count >= 2, Calculator.evaluate(trimmed) == nil else {
            if !fileHits.isEmpty { fileHits = []; rebuild() }
            return
        }
        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "%K CONTAINS[cd] %@ AND %K != 'com.apple.application-bundle'",
                                      NSMetadataItemFSNameKey, trimmed, NSMetadataItemContentTypeKey)
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        // Most files have no last-used date, so fall back to when they last changed.
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey as String, ascending: false),
                                 NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)]
        let center = NotificationCenter.default
        for name in [NSNotification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            fileObservers.append(center.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let current = self.fileQuery else { return }
                    self.collectFiles(from: current, for: trimmed)
                }
            })
        }
        fileQuery = query
        query.start()
    }

    /// Files you opened lately, for the Files category before anything is typed.
    private func startRecentFilesQuery() {
        let query = NSMetadataQuery()
        let since = Date().addingTimeInterval(-30 * 86_400) as NSDate
        query.predicate = NSPredicate(format: "%K >= %@ AND %K != 'com.apple.application-bundle'",
                                      NSMetadataItemLastUsedDateKey as String, since, NSMetadataItemContentTypeKey)
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey as String, ascending: false)]
        let center = NotificationCenter.default
        for name in [NSNotification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            fileObservers.append(center.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let current = self.fileQuery else { return }
                    current.disableUpdates()
                    var rows: [Result] = []
                    for index in 0..<min(current.resultCount, 10) {
                        guard let item = current.result(at: index) as? NSMetadataItem,
                              let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
                        let url = URL(fileURLWithPath: path)
                        let when = (item.value(forAttribute: NSMetadataItemLastUsedDateKey as String) as? Date)
                            .map { $0.formatted(.relative(presentation: .named)) } ?? ""
                        rows.append(Result(id: "file:" + path, section: .files, title: url.lastPathComponent,
                                           subtitle: [when, url.deletingLastPathComponent().lastPathComponent]
                                               .filter { !$0.isEmpty }.joined(separator: " · "),
                                           icon: .file(url), target: .file(url)))
                    }
                    current.enableUpdates()
                    self.recentFiles = rows
                    if self.query.isEmpty, self.scope == .files { self.rebuildSuggestions() }
                }
            })
        }
        fileQuery = query
        query.start()
    }

    private func collectFiles(from query: NSMetadataQuery, for text: String) {
        guard query === fileQuery else { return }
        query.disableUpdates()
        var hits: [Result] = []
        for index in 0..<min(query.resultCount, 6) {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            let url = URL(fileURLWithPath: path)
            let parent = url.deletingLastPathComponent().lastPathComponent
            let date = item.value(forAttribute: NSMetadataItemLastUsedDateKey as String) as? Date
                ?? item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date
            let when = date.map { $0.formatted(.relative(presentation: .named)) } ?? ""
            hits.append(Result(id: "file:" + path, section: .files, title: url.lastPathComponent,
                               subtitle: [when, parent].filter { !$0.isEmpty }.joined(separator: " · "),
                               icon: .file(url), target: .file(url)))
        }
        query.enableUpdates()
        fileHits = hits
        rebuild()
    }

    #if DEBUG
    func debugReplace(query text: String, results list: [Result]) {
        updateTask?.cancel()
        query = text
        updateTask?.cancel()
        results = list
        selection = 0
    }
    #endif

    private func stopFileQuery() {
        fileQuery?.stop()
        fileQuery = nil
        fileObservers.forEach(NotificationCenter.default.removeObserver)
        fileObservers.removeAll()
    }
}
