#if DEBUG
import AppKit
import SwiftUI

extension StopwatchService {
    func debugSet(elapsed: TimeInterval, laps: Int = 0) {
        reset()
        start()
        pause()
        accumulatedForDebug(elapsed)
        for i in 0..<laps { lapForDebug(TimeInterval(i + 1) * 30) }
    }
}

extension SearchService {
    func debugShow(query text: String, results list: [Result]) {
        debugReplace(query: text, results: list)
    }

    /// The empty search field: the four categories, or one category's own list.
    func debugCategories(_ scope: Scope?, clipboard history: ClipboardHistory? = nil) {
        if let history { clipboard = history }
        debugReplace(query: "", results: [])
        self.scope = scope
        refresh()
    }
}

/// `swift run Island --snapshots <dir>` renders every island state to PNG over a mock menu bar
/// with the hardware notch drawn in, so layouts can be checked without screen recording.
@MainActor
enum Snapshots {
    static func render(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1710, height: 1107),
                                     notchSize: CGSize(width: 185, height: 33.5), hasNotch: true)
        let artwork = sampleArtwork()
        let track = NowPlayingService.Track(title: "Midnight City", artist: "M83", album: "Hurry Up, We're Dreaming",
                                            duration: 243, elapsed: 71, timestamp: Date(), rate: 1,
                                            bundleID: "com.apple.Music")
        let battery = BatteryService.Snapshot(percent: 82, isCharging: true, onAC: true, isCharged: false)
        let files = ["/System/Applications/Notes.app", "/System/Applications/Music.app", "/etc/hosts"]
            .map { URL(fileURLWithPath: $0) }

        Prefs.shared.calendar = true
        Prefs.shared.downloads = true
        let start = Date().addingTimeInterval(4 * 60)
        let standup = CalendarService.Event(id: "e1", title: "Design review", start: start, end: start.addingTimeInterval(1800),
                                            color: .purple, calendarName: "Work", location: "Zoom",
                                            joinURL: URL(string: "https://zoom.us/j/123"))
        let later = CalendarService.Event(id: "e2", title: "Studio time", start: start.addingTimeInterval(7200),
                                          end: start.addingTimeInterval(10800), color: .orange, calendarName: "Team",
                                          location: nil, joinURL: nil)
        let lunch = CalendarService.Event(id: "e3", title: "Lunch with Sam", start: start.addingTimeInterval(4 * 3600),
                                          end: start.addingTimeInterval(5 * 3600), color: .green, calendarName: "Home",
                                          location: nil, joinURL: nil)
        func meeting(_ model: IslandModel) { model.calendar.debugSet([standup, later, lunch]) }
        let meetingAlert = IslandAlert(id: "meeting", glyph: .symbol("video.fill", tint: .purple), title: "Design review",
                                       subtitle: "\(start.formatted(date: .omitted, time: .shortened)) · Zoom",
                                       primary: IslandAlert.Action(title: "Join", role: .primary) {},
                                       secondary: IslandAlert.Action(title: "Dismiss") {}, duration: nil)
        func siriTimer(_ model: IslandModel) {
            model.clock.debugSet([ClockSyncService.ClockTimer(id: "t", title: "Siri Timer", duration: 300,
                                                             state: .running(fireDate: Date().addingTimeInterval(187)), fromSiri: true)])
        }
        // A Clock timer with its own (long) name, which tucks under the notch beside the countdown.
        func namedClockTimer(_ model: IslandModel) {
            model.clock.debugSet([ClockSyncService.ClockTimer(id: "n", title: "Sourdough second rise", duration: 2700,
                                                             state: .running(fireDate: Date().addingTimeInterval(1934)), fromSiri: false)])
        }
        func batteryPill(_ title: String, _ percent: Int, charging: Bool, lowPower: Bool = false, id: String = "battery") -> Pill {
            .battery(title, id: id, percent: percent, tone: BatteryTone(percent: percent, charging: charging, lowPower: lowPower))
        }
        func downloading(_ model: IslandModel) {
            model.downloads.debugSet([("Xcode_27.3_beta.xip", 0.42), ("Field-guide.pdf", 0.86)])
        }

        func playing(_ model: IslandModel) {
            model.nowPlaying.debugSet(track: track, artwork: artwork, playing: true)
            model.battery.debugSet(battery)
        }
        // Now Playing's other states: paused and a favourite; live radio from another app (no
        // length, no star, album instead of artist); long names and an hour-long track; no art.
        let radio = NowPlayingService.Track(title: "Radio 1 Dance", artist: "", album: "BBC Radio 1", duration: 0,
                                            elapsed: 1820, timestamp: Date(), rate: 1, bundleID: "com.spotify.client")
        let long = NowPlayingService.Track(title: "Concerto for Two Violins in D Minor, BWV 1043: I. Vivace",
                                           artist: "Academy of St Martin in the Fields, Sir Neville Marriner",
                                           album: "Bach: Violin Concertos", duration: 3725, elapsed: 65, timestamp: Date(),
                                           rate: 1, bundleID: "com.apple.Music")
        // As IslandModel.timerFinished shows it.
        let doneAlert = IslandAlert(id: "timer.done", glyph: .symbol("timer", tint: Palette.timer), title: "Timer",
                                    subtitle: "Time's up",
                                    primary: IslandAlert.Action(title: "Stop", role: .primary, symbol: "xmark") {},
                                    secondary: IslandAlert.Action(title: "Repeat", symbol: "arrow.clockwise", tint: Palette.timer,
                                                                  fill: Palette.timerFill) {},
                                    duration: nil, style: .capsule, titleTint: Palette.timer)
        let safari = URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app")
        let searchResults: [SearchService.Result] = [
            .init(id: "1", section: .top, title: "Safari", subtitle: "Application", icon: .file(safari), target: .app(safari)),
            .init(id: "2", section: .actions, title: "Start a 25 minute timer", subtitle: "Timer",
                  icon: .symbol("timer", .timer), target: .action(.startTimer(1500))),
            .init(id: "3", section: .files, title: "Safari Bookmarks.pdf", subtitle: "Yesterday · Documents",
                  icon: .file(URL(fileURLWithPath: "/etc/hosts")), target: .file(URL(fileURLWithPath: "/etc/hosts"))),
            .init(id: "4", section: .web, title: "Search the web for “safari”", subtitle: "Google",
                  icon: .symbol("safari.fill", .accent), target: .web("safari")),
        ]

        let scenes: [(String, (IslandModel) -> Void)] = [
            ("01-idle", { $0.debugStage(geometry: geometry) }),
            ("02-hover", { $0.debugStage(geometry: geometry, hovering: true) }),
            ("02b-home", { $0.battery.debugSet(battery); $0.shelf.debugSet(files); $0.debugStage(geometry: geometry, panel: .home) }),
            ("03-compact-music", { playing($0); $0.debugStage(geometry: geometry) }),
            ("04-compact-timer-and-music", { playing($0); $0.timer.start(seconds: 754); $0.debugStage(geometry: geometry) }),
            // The iPhone's shots 4 and 5: a 5:00 timer at 4:52 and at 4:47. Then halfway, so the dial
            // shows its hand; and music in the island with the timer as its bubble.
            ("04b-compact-timer", { $0.timer.debugSet(total: 300, remaining: 292); $0.debugStage(geometry: geometry) }),
            ("04c-compact-timer-half", { $0.timer.debugSet(total: 300, remaining: 150); $0.debugStage(geometry: geometry) }),
            // The iPhone's shot 7: music keeps the island but only its art, the timer is its bubble.
            ("04d-compact-music-timer-bubble", {
                $0.timer.debugSet(total: 300, remaining: 232)
                playing($0)
                $0.debugOrder([.music, .timer])
                $0.debugStage(geometry: geometry)
            }),
            // The iPhone's shot 1: the microphone is in use, and music keeps its waveform and width.
            ("04e-compact-music-and-mic", {
                playing($0)
                $0.privacy.debugSet(camera: false, microphone: true)
                $0.debugStage(geometry: geometry)
            }),
            // Shot 7 with the camera on: its circle follows the timer bubble.
            ("04f-compact-music-timer-bubble-and-camera", {
                $0.timer.debugSet(total: 300, remaining: 232)
                playing($0)
                $0.debugOrder([.music, .timer])
                $0.privacy.debugSet(camera: true, microphone: false)
                $0.debugStage(geometry: geometry)
            }),
            // Bubbles either side: the download's and the meeting's glyphs at the bubble's size.
            ("04g-compact-music-download-and-meeting-bubbles", {
                playing($0)
                downloading($0)
                meeting($0)
                $0.debugOrder([.music, .download, .calendar])
                $0.debugStage(geometry: geometry)
            }),
            ("05-compact-stopwatch", { $0.stopwatch.debugSet(elapsed: 83); $0.debugStage(geometry: geometry) }),
            ("06-pill-volume", { $0.debugStage(geometry: geometry, pill: Pill(id: "volume", glyph: .symbol("speaker.wave.3.fill", tint: .white), title: nil, accessory: .level(0.62, tint: .white))) }),
            // A pill keeps both its sides and stays centred, whatever bubbles are beside it.
            ("06b-pill-volume-with-bubbles", {
                playing($0)
                $0.timer.debugSet(total: 300, remaining: 232)
                $0.debugOrder([.music, .timer])
                $0.debugStage(geometry: geometry, pill: Pill(id: "volume", glyph: .symbol("speaker.wave.3.fill", tint: .white), title: nil, accessory: .level(0.62, tint: .white)))
            }),
            // Battery pills as IslandModel builds them, in Apple's charging-pill grammar (shot 9 is 07b).
            ("07-pill-charging", { $0.debugStage(geometry: geometry, pill: batteryPill("Charging", 82, charging: true)) }),
            ("07b-pill-charging-low", { $0.debugStage(geometry: geometry, pill: batteryPill("Charging", 18, charging: true)) }),
            ("07c-pill-low-power", { $0.debugStage(geometry: geometry, pill: batteryPill("Low Power", 64, charging: false, lowPower: true, id: "lowpower")) }),
            // As IslandModel.lowPowerChanged builds it: "Off" in place of the percent, in the usual colour.
            ("07d-pill-low-power-off", {
                $0.debugStage(geometry: geometry, pill: .battery("Low Power", id: "lowpower", percent: 64,
                                                                 tone: BatteryTone(percent: 64, charging: false, lowPower: false), label: "Off"))
            }),
            ("07e-pill-on-battery", { $0.debugStage(geometry: geometry, pill: batteryPill("On Battery", 47, charging: false)) }),
            ("07f-pill-low-battery", { $0.debugStage(geometry: geometry, pill: batteryPill("Low Battery", 9, charging: false)) }),
            ("07g-pill-charged", { $0.debugStage(geometry: geometry, pill: batteryPill("Charged", 100, charging: true)) }),
            ("08-pill-airpods", { $0.debugStage(geometry: geometry, pill: Pill(id: "audio", glyph: .symbol("airpodspro", tint: .white), title: "AirPods Pro", accessory: .text("Connected", tint: Palette.textSecondary))) }),
            ("09-pill-camera", { $0.debugStage(geometry: geometry, pill: Pill(id: "privacy", glyph: .dot(Palette.camera), title: "Camera", accessory: .symbol("video.fill", tint: Palette.camera))) }),
            ("10-alert-timer-done", { $0.debugStage(geometry: geometry, alert: doneAlert) }),
            // A Clock or Siri timer that finished (IslandModel.clockTimerFinished).
            ("10b-pill-clock-done", { $0.debugStage(geometry: geometry, pill: Pill(id: "clock.done", glyph: .symbol("timer", tint: Palette.timer), title: "Siri Timer", accessory: .text("Done", tint: Palette.timer))) }),
            ("11-expanded-music", { playing($0); $0.debugStage(geometry: geometry, panel: .activity(.music)) }),
            ("11b-expanded-music-paused-favorite", {
                $0.nowPlaying.debugSet(track: track, artwork: artwork, playing: false, favorite: true)
                $0.debugStage(geometry: geometry, panel: .activity(.music))
            }),
            ("11c-expanded-music-live-radio", {
                $0.nowPlaying.debugSet(track: radio, artwork: artwork, playing: true)
                $0.debugStage(geometry: geometry, panel: .activity(.music))
            }),
            ("11d-expanded-music-long", {
                $0.nowPlaying.debugSet(track: long, artwork: nil, playing: true)
                $0.debugStage(geometry: geometry, panel: .activity(.music))
            }),
            ("11e-expanded-nothing-playing", { $0.debugStage(geometry: geometry, panel: .activity(.music)) }),
            ("12-expanded-timer", { playing($0); $0.timer.start(seconds: 1500 - 263); $0.debugStage(geometry: geometry, panel: .activity(.timer)) }),
            ("12b-expanded-timer-5min", { $0.timer.debugSet(total: 300, remaining: 287); $0.debugStage(geometry: geometry, panel: .activity(.timer)) }),
            ("12c-expanded-timer-paused", { $0.timer.debugSet(total: 300, remaining: 287, paused: true); $0.debugStage(geometry: geometry, panel: .activity(.timer)) }),
            ("12d-expanded-timer-hour", { $0.timer.debugSet(total: 3700, remaining: 3640); $0.debugStage(geometry: geometry, panel: .activity(.timer)) }),
            ("13-expanded-stopwatch", { $0.stopwatch.debugSet(elapsed: 754.37, laps: 2); $0.battery.debugSet(battery); $0.debugStage(geometry: geometry, panel: .activity(.stopwatch)) }),
            // The band's battery: red at 18% even while charging; yellow in Low Power Mode.
            ("13b-expanded-stopwatch-battery-low", {
                $0.stopwatch.debugSet(elapsed: 754.37, laps: 2)
                $0.battery.debugSet(.init(percent: 18, isCharging: true, onAC: true, isCharged: false))
                $0.debugStage(geometry: geometry, panel: .activity(.stopwatch))
            }),
            ("13c-expanded-stopwatch-low-power", {
                $0.stopwatch.debugSet(elapsed: 754.37, laps: 2)
                $0.battery.debugSet(.init(percent: 64, isCharging: false, onAC: false, isCharged: false), lowPower: true)
                $0.debugStage(geometry: geometry, panel: .activity(.stopwatch))
            }),
            ("14-expanded-shelf", { $0.shelf.debugSet(files); $0.debugStage(geometry: geometry, panel: .shelf) }),
            ("15-search-results", { $0.search.debugShow(query: "safari", results: searchResults); $0.debugStage(geometry: geometry, panel: .search) }),
            ("15c-search-categories", { $0.search.debugCategories(nil); $0.debugStage(geometry: geometry, panel: .search) }),
            ("15d-search-clipboard-off", { $0.search.debugCategories(.clipboard, clipboard: $0.clipboard); $0.debugStage(geometry: geometry, panel: .search) }),
            ("15e-search-clipboard", {
                $0.clipboard.debugSet(["https://open-island-for-mac.github.io/OpenIsland/", "Meeting notes: ship the island on Friday", "42 * 17"])
                $0.search.debugCategories(.clipboard, clipboard: $0.clipboard)
                $0.debugStage(geometry: geometry, panel: .search)
            }),
            ("15f-search-actions", { $0.search.debugCategories(.actions); $0.debugStage(geometry: geometry, panel: .search) }),
            ("15b-search-apple-intelligence", {
                $0.search.debugShow(query: "how long should I boil an egg?", results: [])
                $0.assistant.debugSet(question: "How long should I boil an egg?",
                                      answer: "For a soft yolk, boil it for 6 to 7 minutes; for a firm, fully set yolk, 10 to 12 minutes. Start the timer once the water is at a rolling boil, then move the egg into cold water so it stops cooking and peels easily.")
                $0.debugStage(geometry: geometry, panel: .search)
            }),
            ("24-voice-listening", {
                $0.debugVoice(true)
                $0.voice.debugSet(phase: .listening, transcript: "How many of the planets in our solar system have rings", level: 0.7)
                $0.debugStage(geometry: geometry, panel: .voice)
            }),
            ("25-voice-answer", {
                $0.debugVoice(true)
                $0.voice.debugSet(phase: .finished, transcript: "Set a 12 minute pasta timer", level: 0)
                $0.assistant.debugSet(question: "Set a 12 minute pasta timer",
                                      answer: "Your 12 minute timer is running. I'll show the countdown in the island; the pasta should be al dente when it ends.")
                $0.debugStage(geometry: geometry, panel: .voice)
            }),
            ("16-compact-siri-timer", { siriTimer($0); $0.debugStage(geometry: geometry) }),
            ("17-expanded-siri-timer", { siriTimer($0); $0.battery.debugSet(battery); $0.debugStage(geometry: geometry, panel: .activity(.clockTimer)) }),
            ("17b-expanded-clock-timer-named", { namedClockTimer($0); $0.debugStage(geometry: geometry, panel: .activity(.clockTimer)) }),
            // Paused in Clock: "Paused" in place of its name, so the stopped countdown doesn't look stuck.
            ("17c-expanded-clock-timer-paused", {
                $0.clock.debugSet([ClockSyncService.ClockTimer(id: "n", title: "Sourdough second rise", duration: 2700,
                                                              state: .paused(remaining: 1934), fromSiri: false)])
                $0.debugStage(geometry: geometry, panel: .activity(.clockTimer))
            }),
            ("18-compact-meeting", { meeting($0); $0.debugStage(geometry: geometry) }),
            ("19-expanded-meeting", { meeting($0); $0.debugStage(geometry: geometry, panel: .activity(.calendar)) }),
            ("20-alert-meeting", { meeting($0); $0.debugStage(geometry: geometry, alert: meetingAlert) }),
            ("21-compact-download", { downloading($0); $0.debugStage(geometry: geometry) }),
            ("22-expanded-downloads", { downloading($0); $0.debugStage(geometry: geometry, panel: .activity(.download)) }),
            ("27-edge-buttons", {
                $0.edges.debugSet(buttons: EdgeActions.defaultButtons.compactMap { $0 }, selected: 2)
                $0.battery.debugSet(battery)
                $0.debugStage(geometry: geometry, panel: .edgeButtons)
            }),
            ("28-pill-brightness", { $0.debugStage(geometry: geometry, pill: Pill(id: "brightness", glyph: .symbol("sun.max.fill", tint: .white), title: nil, accessory: .level(0.55, tint: .white))) }),
            ("29-pill-scrub", { $0.debugStage(geometry: geometry, pill: Pill(id: "edge.scrub", glyph: .symbol("goforward", tint: .white), title: "2:14 of 4:05", accessory: .text("+0:38", tint: Palette.textSecondary))) }),
            ("30-pill-shape", { $0.debugStage(geometry: geometry, pill: Pill(id: "edge.shape.done", glyph: .symbol("triangle", tint: .white), title: "Screenshot")) }),
            ("23-three-activities-and-camera", { playing($0); siriTimer($0); $0.stopwatch.debugSet(elapsed: 42); $0.privacy.debugSet(camera: true, microphone: true); $0.debugStage(geometry: geometry) }),
        ]

        for (name, setup) in scenes {
            let model = IslandModel()
            setup(model)
            let renderer = ImageRenderer(content: Canvas(model: model, geometry: geometry))
            renderer.scale = 2
            guard let cg = renderer.cgImage else {
                print("failed: \(name)")
                continue
            }
            let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
            try? data?.write(to: directory.appendingPathComponent("\(name).png"))
            print("wrote \(name).png")
        }
        renderGlow(to: directory, geometry: geometry)
    }

    /// Every page of Island's window, drawn in a real (offscreen) window so Forms render natively.
    static func renderWindow(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let model = IslandModel()
        let router = WindowRouter()
        for (index, page) in AppPage.allCases.enumerated() {
            router.page = page
            let host = NSHostingView(rootView: AppWindowView(model: model, router: router))
            let window = NSWindow(contentRect: NSRect(x: -4000, y: 200, width: 760, height: 600),
                                  styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.contentView = host
            window.orderFrontRegardless()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) {
                    let name = String(format: "w%02d-%@.png", index + 1, page.rawValue)
                    try? data.write(to: directory.appendingPathComponent(name))
                    print("wrote \(name)")
                }
            }
            window.orderOut(nil)
        }
    }

    /// The edge light over a light window and over a dark desktop, since it has to work on both.
    static func renderGlow(to directory: URL, geometry: NotchGeometry) {
        let model = IslandModel()
        model.debugVoice(true)
        model.voice.debugSet(phase: .listening, transcript: "", level: 0.8)
        for (name, backdrop) in [("26-voice-glow", Color(red: 0.93, green: 0.93, blue: 0.95)),
                                 ("26b-voice-glow-dark", Color(red: 0.12, green: 0.13, blue: 0.17))] {
            let view = ZStack(alignment: .top) {
                backdrop
                Color.white.opacity(0.6).frame(height: 24)
                GlowView(model: model, cornerRadius: 12)
                    .environment(\.islandSnapshot, true)
            }
            .frame(width: 855, height: 553)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            if let cg = renderer.cgImage,
               let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                try? data.write(to: directory.appendingPathComponent(name + ".png"))
                print("wrote \(name).png")
            }
        }
    }

    private static func sampleArtwork() -> NSImage {
        NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
            NSColor(calibratedRed: 0.16, green: 0.10, blue: 0.32, alpha: 1).setFill()
            rect.fill()
            NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.55, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 60, y: 90, width: 180, height: 180)).fill()
            NSColor(calibratedRed: 0.35, green: 0.85, blue: 1.0, alpha: 1).setFill()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: 300, height: 70)).fill()
            return true
        }
    }

    /// A slice of desktop and translucent menu bar with the real notch drawn in red outline
    /// underneath, so any spot where the island fails to cover it would show.
    private struct Canvas: View {
        let model: IslandModel
        let geometry: NotchGeometry

        var body: some View {
            ZStack(alignment: .top) {
                Color(red: 0.36, green: 0.42, blue: 0.55)
                Color.white.opacity(0.10).frame(height: geometry.notchSize.height)
                UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8)
                    .fill(Color.red)
                    .frame(width: geometry.notchSize.width, height: geometry.notchSize.height)
                IslandRootView(model: model)
            }
            .frame(width: 760, height: geometry.notchSize.height + 480)
            .environment(\.islandSnapshot, true)
        }
    }
}
#endif
