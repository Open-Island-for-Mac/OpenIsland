import SwiftUI
import UniformTypeIdentifiers

/// Settings for the trackpad's edges: the key, what each edge does, the pointer, the top edge's
/// buttons and the shapes.
struct TrackpadPane: View {
    let model: IslandModel
    @Bindable var prefs: Prefs
    @State private var trusted = PointerLock.isTrusted
    @State private var globeAction = TrackpadPane.globeAction()
    @State private var shortcuts: [String] = []

    var body: some View {
        Form {
            Section {
                SettingSwitch(title: "Use the trackpad's edges",
                              subtitle: "While you hold the key below, the edges of the trackpad become controls. Let go and it's a normal trackpad again.",
                              isOn: $prefs.trackpadEdges)
                Picker("Hold", selection: $prefs.edgeKey) {
                    ForEach(EdgeKey.allCases) { key in Text(key.title).tag(key.rawValue) }
                }
                .disabled(!prefs.trackpadEdges)
                if prefs.trackpadEdges, prefs.edgeKeyChoice == .fn, let globe = Self.globeWarning(globeAction) {
                    WarningRow(message: "Pressing 🌐 on its own also \(globe), so that may happen when you let go. Choose another key here, or set “Press 🌐 key to” to Do Nothing.",
                               buttonTitle: "Keyboard Settings…") {
                        SystemSettings.open("com.apple.Keyboard-Settings.extension")
                    }
                }
                if prefs.trackpadEdges, prefs.edgeKeyChoice != .fn {
                    Text("While you hold \(prefs.edgeKeyChoice.shortName), a click with one finger goes to the edges, so \(prefs.edgeKeyChoice.shortName)-click won't reach apps. The left-hand key still works as usual.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Trackpad", value: model.edges.status.text)
            } header: {
                Text("Trackpad edges")
            }

            Section {
                EdgeRow(symbol: "speaker.wave.2.fill", title: "Right edge", detail: "Slide up or down for volume")
                EdgeRow(symbol: "sun.max.fill", title: "Left edge", detail: "Slide up or down for brightness")
                EdgeRow(symbol: "goforward", title: "Bottom edge", detail: "Slide sideways to move through what's playing")
                EdgeRow(symbol: "rectangle.topthird.inset.filled", title: "Top edge", detail: "Slide across, then lift on a button")
                EdgeRow(symbol: "playpause.fill", title: "Tap near the top", detail: "Play or pause")
                EdgeRow(symbol: "speaker.slash.fill", title: "Tap a top corner", detail: "Mute or unmute")
                EdgeRow(symbol: "scribble", title: "Draw in the middle", detail: "Run that shape's action")
            } header: {
                Text("Hold \(prefs.edgeKeyChoice.shortName), then")
            } footer: {
                Text("Use one finger, starting on the edge. A second finger cancels, so scrolling with two fingers still works while you hold the key. On the top edge, slide down off it to put the buttons away without choosing.")
            }
            .disabled(!prefs.trackpadEdges)

            Section {
                SettingSwitch(title: "Keep the pointer still",
                              subtitle: "While your finger is on an edge, the pointer stays put and the trackpad doesn't click.",
                              isOn: $prefs.edgeHoldsPointer)
                if prefs.edgeHoldsPointer {
                    if trusted {
                        LabeledContent("Accessibility", value: "Allowed")
                    } else {
                        WarningRow(message: "Open Island needs Accessibility for this. Without it the pointer may still move, and a tap also clicks whatever is under the pointer.",
                                   buttonTitle: "Allow…") {
                            PointerLock.askForTrust()
                            SystemSettings.privacy("Privacy_Accessibility")
                        }
                    }
                }
            } header: {
                Text("Pointer")
            } footer: {
                Text("Accessibility lets Open Island hold back the trackpad's own movement and clicks, only while a finger is using an edge. It doesn't read what's on screen.")
            }
            .disabled(!prefs.trackpadEdges)

            Section {
                ForEach(0..<EdgeActions.buttonSlots, id: \.self) { slot in
                    EdgeActionPicker(title: "Button \(slot + 1)", selection: buttonBinding(slot), shortcuts: shortcuts)
                }
                Button("Restore the Usual Buttons") { prefs.edgeButtons = EdgeActions.defaultButtons }
            } header: {
                Text("Top edge buttons")
            } footer: {
                Text("Left to right, as on the trackpad. Empty buttons are left out.")
            }
            .disabled(!prefs.trackpadEdges)

            Section {
                ForEach(EdgeShape.allCases) { shape in
                    EdgeActionPicker(title: shape.title, subtitle: shape.hint, symbol: shape.symbol,
                                     selection: shapeBinding(shape), shortcuts: shortcuts)
                }
                Button("Restore the Usual Shapes") { prefs.edgeShapes = EdgeActions.defaultShapes }
            } header: {
                Text("Shapes")
            } footer: {
                Text("Draw with one finger in the middle of the trackpad, away from the edges, then lift.")
            }
            .disabled(!prefs.trackpadEdges)
        }
        .formStyle(.grouped)
        .task { shortcuts = await Self.loadShortcuts() }
        // Coming back from System Settings: the answer may have changed.
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            trusted = PointerLock.isTrusted
            globeAction = Self.globeAction()
        }
    }

    private func buttonBinding(_ slot: Int) -> Binding<SearchService.Result?> {
        Binding(get: { prefs.edgeButtons.indices.contains(slot) ? prefs.edgeButtons[slot] : nil },
                set: { value in
                    var buttons = prefs.edgeButtons
                    guard buttons.indices.contains(slot) else { return }
                    buttons[slot] = value
                    prefs.edgeButtons = buttons
                })
    }

    private func shapeBinding(_ shape: EdgeShape) -> Binding<SearchService.Result?> {
        Binding(get: { prefs.edgeShapes[shape.rawValue] },
                set: { value in
                    var shapes = prefs.edgeShapes
                    shapes[shape.rawValue] = value
                    prefs.edgeShapes = shapes
                })
    }

    /// Keyboard › "Press 🌐 key to". macOS only writes it once you change it; the Mac's default is
    /// Emoji & Symbols.
    private static func globeAction() -> Int {
        (UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int) ?? 2
    }

    private static func globeWarning(_ action: Int) -> String? {
        switch action {
        case 0: nil
        case 1: "changes the input source"
        case 3: "starts Dictation"
        default: "shows Emoji & Symbols"
        }
    }

    private static func loadShortcuts() async -> [String] {
        await Task.detached(priority: .utility) { () -> [String] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
                .filter { !$0.isEmpty && $0 != AppleTimerService.shortcutName }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }.value
    }
}

private struct EdgeRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        LabeledContent {
            Text(detail).foregroundStyle(.secondary)
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(.secondary)
            }
        }
    }
}

/// Chooses what a button or shape does: one of Open Island's actions, a shortcut or an app.
private struct EdgeActionPicker: View {
    let title: String
    var subtitle: String?
    var symbol: String?
    @Binding var selection: SearchService.Result?
    let shortcuts: [String]

    var body: some View {
        LabeledContent {
            Menu {
                Button("None") { selection = nil }
                Divider()
                ForEach(EdgeActions.builtIn, id: \.id) { action in
                    Button { selection = action } label: { Label(action.title, systemImage: Self.symbol(for: action)) }
                }
                Divider()
                if !shortcuts.isEmpty {
                    Menu("Shortcuts") {
                        ForEach(shortcuts, id: \.self) { name in
                            Button(name) { selection = EdgeActions.shortcut(name) }
                        }
                    }
                }
                Button("Choose App…") {
                    if let url = Self.chooseApp() { selection = EdgeActions.app(url) }
                }
            } label: {
                Text(selection?.title ?? "None")
            }
            .fixedSize()
        } label: {
            if let symbol {
                Label {
                    Text(title)
                    if let subtitle { Text(subtitle) }
                } icon: {
                    Image(systemName: symbol).foregroundStyle(.secondary)
                }
            } else {
                Text(title)
            }
        }
    }

    private static func symbol(for action: SearchService.Result) -> String {
        if case .symbol(let name, _) = action.icon { return name }
        if case .glyph(let name) = action.icon { return name }
        return "app"
    }

    private static func chooseApp() -> URL? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        return panel.runModal() == .OK ? panel.url : nil
    }
}
