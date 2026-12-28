import SwiftUI

/// The window's first page: the island's real state as a grouped list. What needs fixing, what is
/// running (with its controls), the Shelf, the suggestions Home will show, Apple Intelligence and
/// recent chats, and the shortcuts and gestures.
struct HomeView: View {
    let model: IslandModel
    let router: WindowRouter

    var body: some View {
        Form {
            let attention = model.attention
            if !attention.isEmpty {
                Section {
                    ForEach(attention) { item in
                        LabeledContent {
                            switch item.fix {
                            case .button(let title, let action): Button(title, action: action)
                            case .progress: ProgressView().controlSize(.small)
                            }
                        } label: {
                            Label { Text(item.title); Text(item.subtitle) } icon: { IconTile(symbol: item.symbol, tint: item.tint) }
                        }
                    }
                }
            }
            Section("In the island") { activities }
            Section("Shelf") { shelf }
            Section {
                ForEach(model.homeTiles) { tile in suggestion(tile) }
            } header: {
                Text("Suggestions in the island")
            } footer: {
                Text("When nothing is running, the island's Home shows these. Open Island learns them from what you open around this time of day.")
            }
            Section("Apple Intelligence") { intelligence }
            Section("Shortcuts and gestures") { shortcuts }
        }
        .formStyle(.grouped)
    }

    // MARK: In the island

    @ViewBuilder
    private var activities: some View {
        let running = model.activeActivities
        if running.isEmpty {
            LabeledContent {
                Menu("Start") {
                    Section("Timer") {
                        ForEach([(1, "1 Minute"), (5, "5 Minutes"), (10, "10 Minutes"), (25, "25 Minutes"), (60, "1 Hour")], id: \.0) { minutes, title in
                            Button(title) { model.timer.start(minutes: minutes) }
                        }
                    }
                    Divider()
                    Button("Stopwatch") {
                        model.stopwatch.reset()
                        model.stopwatch.start()
                    }
                }
                .fixedSize()
            } label: {
                Text("Nothing is running")
                Text("Music, timers, meetings and downloads appear here and in the island while they run.")
            }
        } else {
            ForEach(running, id: \.self) { activity in
                ActivityRow(model: model, activity: activity, placement: placement(of: activity))
            }
        }
    }

    private func placement(of activity: IslandModel.Activity) -> String {
        if model.isHidden(activity) { return "Hidden" }
        let index = model.shownActivities.firstIndex(of: activity) ?? .max
        if index == 0 { return "In the island" }
        return index <= 2 && model.prefs.showActivityBubbles ? "Beside the island" : "Waiting"
    }

    // MARK: Shelf

    @ViewBuilder
    private var shelf: some View {
        let items = model.shelf.items
        if items.isEmpty {
            LabeledContent {
                EmptyView()
            } label: {
                Text("The Shelf is empty")
                Text(model.geometry.hasNotch ? "Drag files onto the notch to keep them here." : "Drag files onto the island to keep them here.")
            }
        } else {
            ForEach(items.prefix(6)) { item in
                Label {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(nsImage: model.shelf.icon(for: item)).resizable().frame(width: 20, height: 20)
                }
                .draggable(item.url)
                .onTapGesture(count: 2) { model.shelf.open(item) }
                .contextMenu {
                    Button("Open") { model.shelf.open(item) }
                    Button("Show in Finder") { model.shelf.reveal(item) }
                    Button("AirDrop") { model.shelf.airDrop([item]) }
                    Divider()
                    Button("Remove from Shelf") { model.shelf.remove(item) }
                }
            }
            LabeledContent {
                HStack(spacing: 8) {
                    Button("AirDrop…") { model.shelf.airDrop() }
                    Button("Clear Shelf") { model.shelf.clear() }
                }
            } label: {
                Text(items.count > 6 ? "\(items.count) files, 6 shown" : (items.count == 1 ? "1 file" : "\(items.count) files"))
            }
        }
    }

    // MARK: Suggestions

    private func suggestion(_ tile: SearchService.Result) -> some View {
        LabeledContent {
            Button("Open") { model.runTile(tile) }
        } label: {
            Label {
                Text(tile.title)
                Text(suggestionDetail(tile))
            } icon: {
                switch tile.icon {
                case .file(let url): Image(nsImage: FileIcons.icon(for: url)).resizable().frame(width: 20, height: 20)
                case .symbol(let name, let tint): IconTile(symbol: name, tint: tint.color)
                case .glyph(let name): Image(systemName: name).frame(width: 20, height: 20)
                }
            }
        }
    }

    private func suggestionDetail(_ tile: SearchService.Result) -> String {
        if tile.target == .action(.openShelf) { return "\(model.shelf.items.count) files on the Shelf" }
        let uses = model.usage.uses(for: tile.id)
        return uses > 0 ? "Used \(uses) time\(uses == 1 ? "" : "s") recently" : "Suggested until Open Island learns what you use"
    }

    // MARK: Apple Intelligence

    @ViewBuilder
    private var intelligence: some View {
        LabeledContent("Status") { IntelligenceStatus() }
        let chats = model.history.chats.prefix(3)
        if chats.isEmpty {
            if model.prefs.saveChats {
                LabeledContent {
                    EmptyView()
                } label: {
                    Text("No chats yet")
                    Text(model.prefs.voiceHotKey ? "Press ⌥ Space, type a question and press Tab. Or press ⌥ ⇧ Space and talk."
                                                 : "Press ⌥ Space, type a question and press Tab.")
                }
            } else {
                LabeledContent {
                    Button("Turn On") { model.prefs.saveChats = true }
                } label: {
                    Text("Chats aren't being saved")
                    Text("Questions and answers aren't kept.")
                }
            }
        } else {
            ForEach(chats) { chat in
                Button {
                    router.revealChat = chat.id
                    router.page = .chats
                } label: {
                    LabeledContent {
                        Text(chat.date, format: .relative(presentation: .named))
                    } label: {
                        Label {
                            Text(chat.question).lineLimit(1)
                            Text(chat.answer).lineLimit(2)
                        } icon: {
                            Image(systemName: chat.source == .voice ? "waveform" : "magnifyingglass").foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Copy Answer") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(chat.answer, forType: .string)
                    }
                    Button("Ask Again") { model.ask(chat.question) }
                    Divider()
                    Button("Delete", role: .destructive) { model.history.delete(chat) }
                }
            }
            Button("Show All Chats") { router.page = .chats }
        }
    }

    // MARK: Shortcuts and gestures

    @ViewBuilder
    private var shortcuts: some View {
        let prefs = model.prefs
        LabeledContent("Search", value: prefs.searchHotKey ? "⌥ Space" : "Off")
        LabeledContent("Talk to Apple Intelligence",
                       value: !model.assistant.isAvailable ? "Needs Apple Intelligence" : (prefs.voiceHotKey ? "⌥ ⇧ Space" : "Off"))
        LabeledContent("Open the island",
                       value: prefs.openOnHover ? "Click it, swipe down on it with two fingers, or rest the pointer on it"
                                                : "Click it, or swipe down on it with two fingers")
        LabeledContent("Switch activities", value: "Open it, then swipe sideways with two fingers")
        LabeledContent("Hide an activity", value: "Swipe it sideways with two fingers, or Control-click it")
        LabeledContent("Close the island", value: "Swipe up on it with two fingers, or move away")
        LabeledContent("Keep files for later", value: model.geometry.hasNotch ? "Drag them onto the notch" : "Drag them onto the island")
        LabeledContent("More options", value: "Control-click the island")
    }
}

/// One running activity, with the controls the island has for it.
private struct ActivityRow: View {
    let model: IslandModel
    let activity: IslandModel.Activity
    let placement: String

    var body: some View {
        switch activity {
        case .music: music
        case .timer: timer
        case .clockTimer: clockTimer
        case .stopwatch: stopwatch
        case .calendar: calendar
        case .download: download
        }
    }

    @ViewBuilder
    private var music: some View {
        let playing = model.nowPlaying
        LabeledContent {
            ControlGroup {
                Button("Previous", systemImage: "backward.fill") { playing.previous() }.help("Previous")
                Button(playing.isPlaying ? "Pause" : "Play", systemImage: playing.isPlaying ? "pause.fill" : "play.fill") {
                    playing.togglePlayPause()
                }
                .help(playing.isPlaying ? "Pause" : "Play")
                Button("Next", systemImage: "forward.fill") { playing.next() }.help("Next")
            }
            .fixedSize()
        } label: {
            Label {
                Text(playing.track?.title ?? "Now Playing").lineLimit(1)
                Text(([playing.track?.artist, playing.sourceName].compactMap { $0 }.filter { !$0.isEmpty } + [placement]).joined(separator: " · "))
            } icon: {
                if let image = playing.artwork ?? playing.sourceIcon {
                    Image(nsImage: image).resizable().frame(width: 20, height: 20)
                        .clipShape(.rect(cornerRadius: 5.2, style: .continuous))
                } else {
                    IconTile(symbol: "music.note", tint: .pink)
                }
            }
        }
    }

    @ViewBuilder
    private var timer: some View {
        let timer = model.timer
        LabeledContent {
            ControlGroup {
                Button(timer.isPaused ? "Resume" : "Pause", systemImage: timer.isPaused ? "play.fill" : "pause.fill") {
                    timer.isPaused ? timer.resume() : timer.pause()
                }
                Button("Add 1 Minute", systemImage: "goforward.60") { timer.add(60) }
                Button("Cancel", systemImage: "xmark") { timer.cancel() }
            }
            .fixedSize()
        } label: {
            Label {
                Text("Timer")
                if timer.isPaused {
                    Text("Paused · \(TimerService.format(timer.remaining(at: .now))) left · \(placement)")
                } else {
                    let end = Date().addingTimeInterval(timer.remaining(at: .now))
                    Text("\(Text(timerInterval: Date.now...end, countsDown: true)) left · ends \(end.formatted(date: .omitted, time: .shortened)) · \(placement)")
                }
            } icon: {
                IconTile(symbol: "timer", tint: .orange)
            }
        }
    }

    @ViewBuilder
    private var clockTimer: some View {
        if let primary = model.clock.primary {
            LabeledContent {
                Button("Open Clock") { model.clock.openClock() }
            } label: {
                Label {
                    Text(primary.title)
                    let more = model.clock.timers.count > 1 ? " · \(model.clock.timers.count - 1) more" : ""
                    if primary.isPaused {
                        Text("Paused · \(TimerService.format(primary.remaining(at: .now))) left\(more) · \(placement)")
                    } else {
                        let end = Date().addingTimeInterval(primary.remaining(at: .now))
                        Text("\(Text(timerInterval: Date.now...end, countsDown: true)) left · \(primary.fromSiri ? "Siri" : "Clock")\(more) · \(placement)")
                    }
                } icon: {
                    IconTile(symbol: "timer", tint: .orange)
                }
            }
        }
    }

    @ViewBuilder
    private var stopwatch: some View {
        let stopwatch = model.stopwatch
        LabeledContent {
            ControlGroup {
                Button("Lap", systemImage: "flag.fill") { stopwatch.lap() }.disabled(!stopwatch.isRunning)
                Button(stopwatch.isRunning ? "Pause" : "Resume", systemImage: stopwatch.isRunning ? "pause.fill" : "play.fill") {
                    stopwatch.toggle()
                }
                Button("Reset", systemImage: "arrow.counterclockwise") { stopwatch.reset() }
            }
            .fixedSize()
        } label: {
            Label {
                Text("Stopwatch")
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let elapsed = StopwatchService.format(stopwatch.elapsed(at: context.date))
                    let laps = stopwatch.laps.isEmpty ? "" : " · \(stopwatch.laps.count) laps"
                    Text("\(stopwatch.isRunning ? elapsed : "Paused at \(elapsed)")\(laps) · \(placement)")
                }
            } icon: {
                IconTile(symbol: "stopwatch.fill", tint: .orange)
            }
        }
    }

    @ViewBuilder
    private var calendar: some View {
        if let event = model.calendar.live {
            LabeledContent {
                if event.joinURL != nil {
                    Button("Join", systemImage: "video.fill") { model.calendar.join(event) }.buttonStyle(.borderedProminent)
                } else {
                    Button("Open Calendar") { model.calendar.openCalendar() }
                }
            } label: {
                Label {
                    Text(event.title)
                    if event.start > model.calendar.now {
                        Text("Starts \(event.start.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))) · \(event.calendarName) · \(placement)")
                    } else {
                        Text("Now · ends \(event.end.formatted(date: .omitted, time: .shortened)) · \(placement)")
                    }
                } icon: {
                    IconTile(symbol: event.joinURL != nil ? "video.fill" : "calendar", tint: event.color)
                }
            }
        }
    }

    @ViewBuilder
    private var download: some View {
        let downloads = model.downloads
        LabeledContent {
            ProgressView(value: downloads.overallFraction).frame(width: 96)
        } label: {
            Label {
                Text(downloads.active.count == 1 ? downloads.active[0].name : "\(downloads.active.count) downloads")
                    .lineLimit(1).truncationMode(.middle)
                Text("\(downloads.overallFraction.formatted(.percent.precision(.fractionLength(0)))) · \(placement)")
            } icon: {
                IconTile(symbol: "arrow.down.circle.fill", tint: .blue)
            }
        }
    }
}
