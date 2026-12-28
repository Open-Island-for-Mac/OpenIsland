import AVFoundation
import EventKit
import FoundationModels
import ServiceManagement
import Speech
import SwiftUI

// Every pane is a grouped Form, like System Settings: rows with a title and a secondary subtitle,
// dependent rows disabled rather than hidden, and no custom fills, padding or corners.

struct IslandPane: View {
    let model: IslandModel
    @Bindable var prefs: Prefs

    var body: some View {
        Form {
            Section("Opening") {
                SettingSwitch(title: "Open when the pointer rests on the island",
                              subtitle: "Opens what it's showing. You can always click it too.", isOn: $prefs.openOnHover)
                Slider(value: $prefs.hoverDelay, in: 0.1...1, step: 0.05) {
                    Text("Wait before opening")
                } minimumValueLabel: {
                    Text("Short")
                } maximumValueLabel: {
                    Text("Long")
                }
                .disabled(!prefs.openOnHover)
                SettingSwitch(title: "Haptic feedback", subtitle: "A light tap on the trackpad when the island opens, or when a swipe lands.", isOn: $prefs.haptics)
            }
            Section {
                SettingSwitch(title: "Swipe down opens Search",
                              subtitle: "With nothing running, a two-finger swipe down on the island opens Search instead of Home. With an activity running it still opens that activity.",
                              isOn: $prefs.swipeDownOpensSearch)
                LabeledContent("Hide an activity", value: "Swipe it sideways, or Control-click it")
                LabeledContent("Close the island", value: "Swipe up")
            } header: {
                Text("Gestures")
            } footer: {
                Text("Swipe with two fingers on the island. It follows your fingers and takes effect after a short pull; let go early and it springs back. With Open on hover on, the island opens before most swipes begin; Control-click an activity and choose Hide works either way. A hidden activity stays hidden until it ends; Control-click the island to show it again.")
            }
            Section("Displays") {
                LabeledContent("Showing on", value: showingOn)
                SettingSwitch(title: "Show on displays without a notch",
                              subtitle: "When no display has a notch, for example with the lid closed, the island appears at the top centre of the main display.",
                              isOn: $prefs.showWithoutNotch)
            }
            Section {
                SettingSwitch(title: "Round the corners of the screen",
                              subtitle: "Gives the bottom corners the same rounding as the top ones, like the OLED MacBook Pro. Screenshots and recordings stay square.",
                              isOn: $prefs.roundedCorners)
                SettingSwitch(title: "Round the top corners too",
                              subtitle: "The screen already rounds its top corners. This lets a rounder setting round them as well, so all four match.",
                              isOn: $prefs.roundTopCorners)
                    .disabled(!prefs.roundedCorners)
                LabeledContent("Roundness") {
                    HStack(spacing: 10) {
                        Text(prefs.cornerRoundness == 1 ? "Same as the screen" : "\(Int((prefs.cornerRoundness * 100).rounded()))%")
                            .foregroundStyle(.secondary)
                        Button("Reset") { prefs.cornerRoundness = 1 }
                            .disabled(prefs.cornerRoundness == 1)
                    }
                }
                .disabled(!prefs.roundedCorners)
                Slider(value: $prefs.cornerRoundness, in: Prefs.roundnessRange, step: 0.05) {
                    Text("Roundness")
                } minimumValueLabel: {
                    Text("Less")
                } maximumValueLabel: {
                    Text("More")
                }
                .labelsHidden()
                .disabled(!prefs.roundedCorners)
            } header: {
                Text("Screen corners")
            } footer: {
                Text("Built-in display only. The starting point is your display's own top-corner radius, read from macOS, so it follows any resolution. The top corners belong to the screen itself and can't be made less round: below “Same as the screen” only the bottom corners change.")
            }
            Section {
                SettingSwitch(title: "Fill the notch strip in full-screen apps",
                              subtitle: "Mirrors a full-screen app's picture over the whole screen, so it reaches the top edge beside the notch. A prototype.",
                              isOn: $prefs.fillNotchStrip)
                LabeledContent("Status", value: prefs.fillNotchStrip ? NotchStripMirror.shared.state.text : "Off")
                if prefs.fillNotchStrip, NotchStripMirror.shared.state == .needsPermission {
                    WarningRow(message: "Open Island needs Screen Recording to see the app's picture. Turn it on, then quit and reopen Open Island.",
                               buttonTitle: "Open Settings…") {
                        SystemSettings.privacy("Privacy_ScreenCapture")
                    }
                }
            } header: {
                Text("Full-screen apps")
            } footer: {
                Text("Protected video (Netflix, Disney+, Apple TV in Safari) can't be mirrored, so it is left as it is. The picture is stretched about 3% taller, so near the top of the screen clicks land up to 34 pt off, and it runs a frame or two behind.")
            }
            Section {
                SettingSwitch(title: "Show others beside the island", subtitle: "Up to two small circles, one on each side of the island.",
                              isOn: $prefs.showActivityBubbles)
            } header: {
                Text("More than one at a time")
            } footer: {
                Text("The activity you started or opened last takes the island. Alerts take over for a few seconds, then step back.")
            }
        }
        .formStyle(.grouped)
    }

    private var showingOn: String {
        guard model.isPresented else { return "Not showing" }
        let name = NSScreen.screens.first { $0.frame == model.geometry.screenFrame }?.localizedName ?? "Main display"
        return model.geometry.hasNotch ? name : name + ", no notch"
    }
}

struct ActivitiesPane: View {
    let model: IslandModel
    @Bindable var prefs: Prefs

    private static let sounds = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]

    var body: some View {
        Form {
            Section {
                SettingSwitch(title: "Now Playing", subtitle: "Music, podcasts and video from any app, with playback controls.",
                              symbol: "music.note", tint: .pink, isOn: $prefs.nowPlaying)
                SettingSwitch(title: "Use album colours", subtitle: "Colours the waveform and the glow from the artwork.",
                              isOn: $prefs.artworkTint)
                    .disabled(!prefs.nowPlaying)
                SettingSwitch(title: "Move with the music",
                              subtitle: "The bars and glow follow the beat. macOS asks once to let Open Island hear your Mac's sound. Nothing is recorded.",
                              isOn: $prefs.musicReactive)
                    .disabled(!prefs.nowPlaying)
                if prefs.nowPlaying, prefs.musicReactive,
                   model.audioLevels.status.hasPrefix("Couldn't") || model.audioLevels.status.hasPrefix("Failed") {
                    WarningRow(message: "Open Island can't hear your Mac's sound.", buttonTitle: "Open Settings…") {
                        SystemSettings.privacy("Privacy_AudioCapture")
                    }
                }
                LabeledContent("Helper") {
                    HStack(spacing: 8) {
                        switch model.nowPlaying.helperState {
                        case .running:
                            Label { Text("Running") } icon: { Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(.green) }
                        case .stopped:
                            Text(prefs.nowPlaying ? "Stopped" : "Off").foregroundStyle(.secondary)
                        case .unavailable(let reason):
                            Label(reason, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                        }
                        Button("Restart") { model.nowPlaying.restart() }.disabled(!prefs.nowPlaying)
                    }
                }
            } header: {
                Text("Now Playing")
            } footer: {
                Text("macOS only tells Apple software what's playing, so Island reads it through a small helper run by the built-in /usr/bin/perl. It only reads track info.")
            }
            Section {
                SettingSwitch(title: "Timers from Siri and Clock",
                              subtitle: "When you set a timer with Siri or in Clock, its countdown appears in the island.",
                              symbol: "timer", tint: .orange, isOn: $prefs.clockMirror)
                SettingSwitch(title: "Start timers in Clock",
                              subtitle: prefs.clockMirror
                                  ? "Timers from Search and Apple Intelligence become real Clock timers, so Clock and Siri list them and they ring with Clock's sound."
                                  : "Turn on “Timers from Siri and Clock” first, so a Clock timer's countdown can show in the island.",
                              isOn: $prefs.appleTimers)
                    .disabled(!prefs.clockMirror)
                if prefs.appleTimers, prefs.clockMirror {
                    LabeledContent("Clock shortcut") {
                        switch model.appleTimer.status {
                        case .ready:
                            Label { Text("Added") } icon: { Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(.green) }
                        case .preparing:
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Preparing…").foregroundStyle(.secondary)
                            }
                        case .waiting:
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Waiting for you to add it in Shortcuts…").foregroundStyle(.secondary)
                            }
                        case .missing:
                            HStack(spacing: 8) {
                                Text("Not added").foregroundStyle(.secondary)
                                Button("Add Shortcut…") { model.appleTimer.install() }
                            }
                        case .failed(let problem):
                            HStack(spacing: 8) {
                                Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                                Button("Try Again") { model.appleTimer.install() }
                            }
                        case .unavailable:
                            Text("Shortcuts isn't available").foregroundStyle(.secondary)
                        case .unknown:
                            ProgressView().controlSize(.small)
                        }
                    }
                    .onAppear { model.appleTimer.refresh() }
                }
                Picker("Sound when the island's own timer ends", selection: $prefs.timerSound) {
                    Text("None").tag("")
                    Divider()
                    ForEach(Self.sounds, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .onChange(of: prefs.timerSound) { _, sound in NSSound(named: sound)?.play() }
            } header: {
                Text("Timers")
            } footer: {
                Text("macOS doesn't let other apps start Clock timers directly, so Open Island uses one small shortcut, “Open Island Timer”, that you add once (preparing it needs an internet connection). Until then timers from Search and Apple Intelligence are the island's own and don't appear in Clock. Timers started from the menu bar, the island's timer controls or the stopwatch are always the island's. Clock timers play Clock's sound and are paused or cancelled in Clock.")
            }
            Section {
                SettingSwitch(title: "Upcoming meetings", subtitle: "A countdown before events in Calendar, with a Join button for video calls.",
                              symbol: "calendar", tint: .red, isOn: $prefs.calendar)
                if prefs.calendar, model.calendar.access == .denied {
                    WarningRow(message: "Open Island needs full access to Calendar.", buttonTitle: "Open Settings…") {
                        SystemSettings.privacy("Privacy_Calendars")
                    }
                }
            } header: {
                Text("Meetings")
            } footer: {
                Text("Join appears for Zoom, Google Meet, Microsoft Teams, Webex and FaceTime links.")
            }
            Section {
                SettingSwitch(title: "Download progress",
                              subtitle: "Files downloading to your Downloads folder, and a moment when each one finishes.",
                              symbol: "arrow.down.circle.fill", tint: .blue, isOn: $prefs.downloads)
            } header: {
                Text("Downloads")
            } footer: {
                Text("The first time, macOS asks to let Open Island see your Downloads folder.")
            }
        }
        .formStyle(.grouped)
    }
}

struct AlertsPane: View {
    @Bindable var prefs: Prefs

    var body: some View {
        Form {
            Section {
                SettingSwitch(title: "Charging", subtitle: "When you plug in or unplug, low battery, and Low Power Mode.",
                              symbol: "battery.100percent.bolt", tint: .green, isOn: $prefs.battery)
                SettingSwitch(title: "AirPods and audio devices", subtitle: "When headphones connect or the sound output changes.",
                              symbol: "headphones", tint: .blue, isOn: $prefs.audioDevices)
                SettingSwitch(title: "Camera and microphone in use", subtitle: "Green and orange dots beside the island while an app uses them.",
                              symbol: "video.fill", tint: .green, isOn: $prefs.privacyDots)
                SettingSwitch(title: "Volume", subtitle: "A level bar when you change the volume.",
                              symbol: "speaker.wave.3.fill", tint: .gray, isOn: $prefs.volume)
                SettingSwitch(title: "Brightness", subtitle: "A level bar when you change the screen's brightness.",
                              symbol: "sun.max.fill", tint: .gray, isOn: $prefs.brightness)
                SettingSwitch(title: "Unlock", subtitle: "A lock that opens when you unlock your Mac.",
                              symbol: "lock.open.fill", tint: .gray, isOn: $prefs.unlock)
            } header: {
                Text("Alerts")
            } footer: {
                Text("Alerts show for a few seconds, then the island goes back to what it was showing.")
            }
        }
        .formStyle(.grouped)
    }
}

struct SearchPane: View {
    let model: IslandModel
    @Bindable var prefs: Prefs

    var body: some View {
        Form {
            Section {
                SettingSwitch(title: "Search with ⌥ Space", subtitle: "Opens search in the island from any app.", isOn: $prefs.searchHotKey)
            }
            Section {
                SettingSwitch(title: "Files and folders", subtitle: "Documents and folders in your home folder, found with Spotlight.",
                              isOn: $prefs.searchFiles)
                SettingSwitch(title: "Shortcuts", subtitle: "Run your shortcuts by name.", isOn: $prefs.searchShortcuts)
                SettingSwitch(title: "Search the web", subtitle: "The last result searches the web for what you typed.",
                              isOn: $prefs.searchWeb)
                Picker("Search engine", selection: $prefs.webSearchEngine) {
                    ForEach(SearchService.WebEngine.allCases) { Text($0.name).tag($0.rawValue) }
                }
                .pickerStyle(.menu)
                .disabled(!prefs.searchWeb)
                SettingSwitch(title: "Clipboard history",
                              subtitle: "Lets the Clipboard category (⌘4) find text you copied. Kept in memory only and never saved; copies from password managers are skipped.",
                              isOn: $prefs.clipboardHistory)
                if prefs.clipboardHistory, model.clipboard.access == .needsSetting || model.clipboard.access == .denied {
                    WarningRow(message: "macOS has to allow it: choose Always Allow for Open Island under Paste from Other Apps.",
                               buttonTitle: "Open Settings…") {
                        SystemSettings.open("com.apple.settings.PrivacySecurity.extension")
                    }
                }
            } header: {
                Text("Results")
            } footer: {
                Text("Apps, calculations and quick actions, such as “timer 25” or “note buy milk”, are always included.")
            }
        }
        .formStyle(.grouped)
    }
}

struct IntelligencePane: View {
    let model: IslandModel
    @Bindable var prefs: Prefs

    var body: some View {
        let available = model.assistant.isAvailable
        Form {
            Section {
                LabeledContent("Status") { IntelligenceStatus() }
                LabeledContent("Language", value: language)
            } footer: {
                Text("Answers come from Apple's on-device model, so what you ask stays on this Mac.")
            }
            Section("In search") {
                SettingSwitch(title: "Ask Apple Intelligence",
                              subtitle: "When nothing else matches, asking becomes the top result. Press Tab to ask.", isOn: $prefs.assistant)
                    .disabled(!available)
            }
            Section {
                SettingSwitch(title: "Talk with ⌥ ⇧ Space", subtitle: "The edges of the screen glow while Open Island listens. Press again to stop.",
                              isOn: $prefs.voiceHotKey)
                    .disabled(!available)
                SettingSwitch(title: "Read answers aloud", subtitle: "Uses the voice chosen in Accessibility › Read & Speak.",
                              isOn: $prefs.speakAnswers)
                    .disabled(!prefs.voiceHotKey || !available)
                if prefs.voiceHotKey {
                    permission("Microphone", purpose: "For talking to Apple Intelligence.", symbol: "mic.fill", tint: .orange,
                               allowed: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, anchor: "Privacy_Microphone")
                    permission("Speech Recognition", purpose: "Turns what you say into a question.", symbol: "waveform", tint: .gray,
                               allowed: SFSpeechRecognizer.authorizationStatus() == .authorized, anchor: "Privacy_SpeechRecognition")
                }
            } header: {
                Text("Voice")
            } footer: {
                Text("What you say is recognised on this Mac when your language supports it. After an answer, Open Island listens for a follow-up for a few seconds.")
            }
            Section("Actions") {
                SettingSwitch(title: "Let Apple Intelligence take actions",
                              subtitle: "When you ask, it can play music, change the volume, start timers, open apps, add reminders and run your shortcuts.",
                              isOn: $prefs.assistantTools)
                    .disabled(!available)
            }
            Section("Chats") {
                SettingSwitch(title: "Save chats", subtitle: "Keeps your questions and answers in Chats, on this Mac.", isOn: $prefs.saveChats)
            }
        }
        .formStyle(.grouped)
    }

    private var language: String {
        let name = Locale.current.localizedString(forIdentifier: Locale.current.identifier) ?? "This language"
        return name + (SystemLanguageModel.default.supportsLocale(.current) ? " · Supported" : " · Not supported yet")
    }

    private func permission(_ name: String, purpose: String, symbol: String, tint: Color, allowed: Bool, anchor: String) -> some View {
        LabeledContent {
            if allowed {
                Text("Allowed").foregroundStyle(.secondary)
            } else {
                Button("Open Settings…") { SystemSettings.privacy(anchor) }
            }
        } label: {
            Label { Text(name); Text(purpose) } icon: { IconTile(symbol: symbol, tint: tint) }
        }
    }
}

struct PrivacyPane: View {
    let model: IslandModel
    @Bindable var prefs: Prefs
    @State private var confirmChats = false
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section {
                row("Calendars", "For upcoming meetings.", "calendar", .red,
                    status: calendarStatus, anchor: "Privacy_Calendars")
                row("Microphone", "For talking to Apple Intelligence.", "mic.fill", .orange,
                    status: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? "Allowed" : nil, anchor: "Privacy_Microphone")
                row("Speech Recognition", "Turns what you say into a question.", "waveform", .gray,
                    status: SFSpeechRecognizer.authorizationStatus() == .authorized ? "Allowed" : nil, anchor: "Privacy_SpeechRecognition")
                row("System Audio Recording", "For Move with the music. Nothing is recorded.", "speaker.wave.2.fill", .pink,
                    status: model.audioLevels.status == "Following the music" ? "Allowed" : nil, anchor: "Privacy_AudioCapture")
                row("Automation", "For notes, reminders, music and Dark Mode from search and Apple Intelligence.", "gearshape.2.fill", .gray,
                    status: nil, anchor: "Privacy_Automation")
                row("Downloads Folder", "For download progress.", "folder.fill", .blue, status: nil, anchor: "Privacy_FilesAndFolders")
            } header: {
                Text("Permissions")
            } footer: {
                Text("macOS asks the first time a feature needs one of these. Battery, audio devices and the camera and microphone dots need no permission.")
            }
            Section {
                LabeledContent("Chats") {
                    HStack(spacing: 8) {
                        Text("\(model.history.chats.count) saved").foregroundStyle(.secondary)
                        Button("Clear…") { confirmChats = true }.disabled(model.history.chats.isEmpty)
                    }
                }
                SettingSwitch(title: "Learn from apps you open",
                              subtitle: "Apps you open anywhere count toward the island's suggestions. When this is off, Open Island learns only from what you open with it.",
                              isOn: $prefs.learnFromAppLaunches)
                LabeledContent("Suggestions") {
                    HStack(spacing: 8) {
                        Text("\(model.usage.entries.count) learned").foregroundStyle(.secondary)
                        Button("Reset…") { confirmReset = true }
                    }
                }
                Button("Show in Finder") {
                    let folder = AppPaths.support
                    NSWorkspace.shared.activateFileViewerSelecting([folder])
                }
            } header: {
                Text("Data on this Mac")
            } footer: {
                Text("Island keeps these in ~/Library/Application Support/Open Island. They aren't sent anywhere.")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete all chats?", isPresented: $confirmChats) {
            Button("Delete All Chats", role: .destructive) { model.history.clear() }
        } message: {
            Text("This removes \(model.history.chats.count) chats from this Mac. You can't undo this.")
        }
        .confirmationDialog("Reset suggestions?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) {
                model.usage.reset()
                UserDefaults.standard.removeObject(forKey: "searchLaunchCounts")
            }
        } message: {
            Text("Open Island forgets what you've used and starts learning again.")
        }
    }

    private var calendarStatus: String? {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: "Allowed"
        case .writeOnly: "Add only"
        case .notDetermined: "Not asked yet"
        default: nil
        }
    }

    private func row(_ name: String, _ purpose: String, _ symbol: String, _ tint: Color, status: String?, anchor: String) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                if let status { Text(status).foregroundStyle(.secondary) }
                if status != "Allowed" { Button("Open Settings…") { SystemSettings.privacy(anchor) } }
            }
        } label: {
            Label { Text(name); Text(purpose) } icon: { IconTile(symbol: symbol, tint: tint) }
        }
    }
}

struct GeneralPane: View {
    let model: IslandModel
    @Bindable var prefs: Prefs
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(get: { loginStatus == .enabled }, set: setLaunchAtLogin))
                if loginStatus == .requiresApproval {
                    WarningRow(message: "Login Items is waiting for your approval.", buttonTitle: "Open Login Items…") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
                if let loginError {
                    Text(loginError).font(.subheadline).foregroundStyle(.red)
                }
                SettingSwitch(title: "Show in the menu bar", subtitle: "A capsule icon with timers, the Shelf and this window.",
                              isOn: $prefs.showMenuBarIcon)
            } footer: {
                if !prefs.showMenuBarIcon {
                    Text("To come back here, Control-click the island and choose Settings, or open Open Island again from Applications.")
                }
            }
            Section("About") {
                LabeledContent("Version", value: version).textSelection(.enabled)
            }
            Section {
                Button("Quit Open Island") { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
        .onAppear { loginStatus = SMAppService.mainApp.status }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String else { return "dev" }
        return "\(short) (\(info?["CFBundleVersion"] as? String ?? "1"))"
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change the login item: \(error.localizedDescription). Move Open Island to the Applications folder and try again."
        }
        loginStatus = SMAppService.mainApp.status
    }
}
