import AppKit
import EventKit
import Observation
import SwiftUI

/// Upcoming events from Calendar: a countdown Live Activity before meetings, with a Join button
/// when the event has a video-call link.
@MainActor
@Observable
final class CalendarService {
    struct Event: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let color: Color
        let calendarName: String
        let location: String?
        let joinURL: URL?
    }

    enum Access: Equatable { case unknown, granted, denied }

    private(set) var access: Access = .unknown
    private(set) var upcoming: [Event] = []
    /// Updated every minute so views that depend on the time re-evaluate.
    private(set) var now = Date()

    /// The event to show in the island: starting within 15 minutes, or under way.
    var live: Event? {
        upcoming.first { $0.start.timeIntervalSince(now) <= 15 * 60 && $0.end > now }
    }

    @ObservationIgnored var onStartingSoon: ((Event) -> Void)?

    /// Events longer than this are left out, like all-day ones: a birthday entered as midnight to
    /// midnight, a conference day. A countdown of hours isn't worth the island's space.
    static let longestShown: TimeInterval = 5 * 3600

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var announced: Set<String> = []

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on {
            Task { await start() }
        } else {
            tickTask?.cancel()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            upcoming = []
        }
    }

    func openCalendar() {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Calendar.app"),
                                           configuration: NSWorkspace.OpenConfiguration())
    }

    func join(_ event: Event) {
        if let url = event.joinURL { NSWorkspace.shared.open(url) }
    }

    private func start() async {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            access = .granted
        case .notDetermined:
            let granted = (try? await store.requestFullAccessToEvents()) ?? false
            access = granted ? .granted : .denied
            if granted { store.reset() }   // a store queried before the grant stays empty otherwise
        default:
            access = .denied
        }
        guard enabled, access == .granted else { return }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                // Wake on the minute boundary.
                let wait = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                try? await Task.sleep(for: .seconds(wait + 0.2))
                guard let self, !Task.isCancelled else { return }
                self.now = Date()
                self.checkStartingSoon()
                if Calendar.current.component(.minute, from: self.now) % 15 == 0 { self.refresh() }
            }
        }
    }

    private func refresh() {
        guard access == .granted else { return }
        let start = Date().addingTimeInterval(-3600)
        let end = Date().addingTimeInterval(24 * 3600)
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        upcoming = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate.timeIntervalSince($0.startDate) <= Self.longestShown
                && $0.endDate > Date() && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .prefix(8)
            .map { event in
                Event(id: (event.eventIdentifier ?? UUID().uuidString) + "@\(event.startDate.timeIntervalSince1970)",
                      title: event.title?.isEmpty == false ? event.title! : "Event",
                      start: event.startDate, end: event.endDate,
                      color: Color(nsColor: event.calendar?.color ?? .systemBlue),
                      calendarName: event.calendar?.title ?? "",
                      location: event.location?.isEmpty == false ? event.location : nil,
                      joinURL: Self.meetingLink(in: event))
            }
        now = Date()
        checkStartingSoon()
    }

    /// One alert per event, a minute before it starts.
    private func checkStartingSoon() {
        for event in upcoming where !announced.contains(event.id) {
            let until = event.start.timeIntervalSince(now)
            if until <= 75, until > -120 {
                announced.insert(event.id)
                onStartingSoon?(event)
            }
        }
    }

    private static let meetingHosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                                       "webex.com", "facetime.apple.com", "whereby.com", "around.co", "meet.jit.si"]

    private static func meetingLink(in event: EKEvent) -> URL? {
        if let url = event.url.map(unwrap), isMeeting(url) { return url }
        let text = [event.location, event.notes].compactMap { $0 }.joined(separator: "\n")
        guard !text.isEmpty, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap(\.url)
            .map(unwrap)
            .first(where: isMeeting)
    }

    /// Outlook SafeLinks and Google redirects hide the real link in a query parameter.
    private static func unwrap(_ url: URL) -> URL {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(),
              host.hasSuffix("safelinks.protection.outlook.com") || host == "www.google.com" || host == "google.com",
              let inner = components.queryItems?.first(where: { $0.name == "url" || $0.name == "q" })?.value,
              let target = URL(string: inner) else { return url }
        return target
    }

    private static func isMeeting(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return meetingHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

#if DEBUG
extension CalendarService {
    func debugSet(_ events: [Event]) {
        upcoming = events
        now = Date()
        access = .granted
    }
}
#endif
