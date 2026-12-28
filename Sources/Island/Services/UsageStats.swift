import AppKit
import Observation

/// Learns what you reach for and when, so Home can offer it: things you run from search or Home,
/// and apps you open. Recent uses count most, and uses at about this time of day count more.
/// Kept on this Mac in ~/Library/Application Support/Open Island/usage.json.
@MainActor
@Observable
final class UsageStats {
    struct Entry: Codable {
        var result: SearchService.Result
        var uses: [Date]
        /// Apps opened outside Island count a little less than things you ran from it.
        var weight: Double
    }

    private(set) var entries: [String: Entry] = [:]
    /// Settings › Privacy › Learn from apps you open.
    @ObservationIgnored var learnsFromLaunches = true
    @ObservationIgnored private var launchObserver: NSObjectProtocol?

    @ObservationIgnored private let url: URL = {
        let folder = AppPaths.support
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("usage.json")
    }()

    init() {
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder.usage.decode([String: Entry].self, from: data) {
            entries = saved
        }
    }

    func start() {
        guard launchObserver == nil else { return }
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let app, app.activationPolicy == .regular, let bundle = app.bundleURL,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier, app.bundleIdentifier != "com.apple.finder" else { return }
            let name = app.localizedName ?? bundle.deletingPathExtension().lastPathComponent
            MainActor.assumeIsolated {
                guard self?.learnsFromLaunches == true else { return }
                self?.record(SearchService.Result(id: "app:" + bundle.path, section: .apps, title: name, subtitle: "Application",
                                                  icon: .file(bundle), target: .app(bundle)), weight: 0.6)
            }
        }
    }

    func record(_ result: SearchService.Result, weight: Double = 1) {
        // A note or reminder with its text is a one-off; "New Note" itself is worth learning.
        guard result.target.isRepeatable, !Self.isOneOff(result) else { return }
        let now = Date()
        var entry = entries[result.id] ?? Entry(result: result, uses: [], weight: weight)
        // Opening an app from search also reports a launch; count it once.
        if let last = entry.uses.last, now.timeIntervalSince(last) < 10 { return }
        entry.result = result
        entry.uses = Array((entry.uses + [now]).suffix(40))
        entry.weight = max(entry.weight, weight)
        entries[result.id] = entry
        // Forget what you haven't touched in two months.
        entries = entries.filter { now.timeIntervalSince($0.value.uses.last ?? .distantPast) < 60 * 86_400 }
        save()
    }

    /// Commands that act at once (Sleep, Lock, Quit) and actions aimed at one person or place
    /// ("Email Sam", "Directions to SFO") make poor Home tiles.
    private static func isOneOff(_ result: SearchService.Result) -> Bool {
        if case .command = result.target { return true }
        if case .action(.quit) = result.target { return true }
        // Trackpad-edge actions (Search, Mute, Play / Pause) would only crowd Home.
        if result.id.hasPrefix("edge:") { return true }
        if result.id.hasSuffix(":new") { return false }
        return ["act:note", "act:reminder", "act:mail:", "act:message:", "act:facetime:", "act:directions:", "act:maps:", "act:music:"]
            .contains { result.id.hasPrefix($0) }
    }

    func uses(for id: String) -> Int { entries[id]?.uses.count ?? 0 }

    /// Forget everything learned (Settings › Privacy › Reset suggestions).
    func reset() {
        entries = [:]
        save()
    }

    /// The best things to offer right now, most likely first.
    func suggestions(limit: Int, now: Date = Date()) -> [SearchService.Result] {
        entries.values
            .map { ($0.result, score($0, now: now)) }
            .filter { $0.1 > 0.05 }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map(\.0)
    }

    private func score(_ entry: Entry, now: Date) -> Double {
        let hourNow = Self.hour(of: now)
        return entry.weight * entry.uses.reduce(0) { total, date in
            let days = max(0, now.timeIntervalSince(date)) / 86_400
            let recency = pow(0.5, days / 7)              // a use a week ago counts half
            var gap = abs(Self.hour(of: date) - hourNow)
            gap = min(gap, 24 - gap)
            let timeOfDay = 0.25 + exp(-(gap * gap) / 8)  // within a couple of hours of now counts most
            return total + recency * timeOfDay
        }
    }

    private static func hour(of date: Date) -> Double {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
    }

    private func save() {
        guard let data = try? JSONEncoder.usage.encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

extension SearchService.Result {
    /// A one- or two-word name for a Home tile.
    var tileTitle: String {
        switch target {
        case .action(.startTimer(let seconds)):
            if seconds >= 3600, seconds.truncatingRemainder(dividingBy: 3600) == 0 { "\(Int(seconds / 3600)) hr" }
            else if seconds >= 60 { "\(Int(seconds / 60)) min" }
            else { "\(Int(seconds)) sec" }
        case .action(.startStopwatch): "Stopwatch"
        case .action(.startVoice): "Talk"
        case .action(.openShelf): "Shelf"
        case .action(.openSettings): "Settings"
        default: title.hasSuffix(" Settings") ? String(title.dropLast(" Settings".count)) : title
        }
    }
}

private extension JSONEncoder {
    static var usage: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var usage: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
