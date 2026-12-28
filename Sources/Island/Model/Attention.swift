import AVFoundation
import FoundationModels
import ServiceManagement
import Speech
import SwiftUI

/// Something keeping part of Island from working, with the fix. Home lists them all; each also
/// badges the one page that owns its fix.
struct AttentionItem: Identifiable {
    enum Fix {
        case button(String, @MainActor () -> Void)
        case progress
    }

    let id: String
    let page: AppPage
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    let fix: Fix
    var badges = true
}

extension IslandModel {
    var attention: [AttentionItem] {
        var items: [AttentionItem] = []
        if !isPresented {
            items.append(AttentionItem(id: "hidden", page: .island, symbol: "capsule.fill", tint: Color(white: 0.16),
                                       title: "The island is hidden", subtitle: "No display has a notch.",
                                       fix: .button("Use Main Display") { [prefs] in prefs.showWithoutNotch = true }))
        }
        if prefs.assistant || prefs.voiceHotKey {
            switch SystemLanguageModel.default.availability {
            case .unavailable(.appleIntelligenceNotEnabled):
                items.append(AttentionItem(id: "ai-off", page: .intelligence, symbol: "apple.intelligence", tint: .indigo,
                                           title: "Apple Intelligence is off",
                                           subtitle: "Turn it on to ask questions in search and by voice.",
                                           fix: .button("Open Settings…") { SystemSettings.open("com.apple.Siri-Settings.extension") }))
            case .unavailable(.modelNotReady):
                items.append(AttentionItem(id: "ai-ready", page: .intelligence, symbol: "apple.intelligence", tint: .indigo,
                                           title: "Apple Intelligence is getting ready",
                                           subtitle: "It's downloading to this Mac. Questions work when it's done.",
                                           fix: .progress, badges: false))
            default:
                break
            }
        }
        if prefs.calendar, calendar.access == .denied {
            items.append(AttentionItem(id: "calendar", page: .activities, symbol: "calendar", tint: .red,
                                       title: "Open Island can't see your calendars",
                                       subtitle: "Upcoming meetings need full access to Calendar.",
                                       fix: .button("Open Settings…") { SystemSettings.privacy("Privacy_Calendars") }))
        }
        if prefs.voiceHotKey {
            let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
            let speech = SFSpeechRecognizer.authorizationStatus()
            let micDenied = microphone == .denied || microphone == .restricted
            if micDenied || speech == .denied || speech == .restricted {
                items.append(AttentionItem(id: "voice", page: .intelligence, symbol: "mic.fill", tint: .orange,
                                           title: "Open Island can't hear you",
                                           subtitle: "Talking with ⌥ ⇧ Space needs the microphone and speech recognition.",
                                           fix: .button("Open Settings…") {
                                               SystemSettings.privacy(micDenied ? "Privacy_Microphone" : "Privacy_SpeechRecognition")
                                           }))
            }
        }
        if prefs.nowPlaying, case .unavailable(let reason) = nowPlaying.helperState {
            items.append(AttentionItem(id: "nowplaying", page: .activities, symbol: "music.note", tint: .pink,
                                       title: "Now Playing isn't working", subtitle: reason,
                                       fix: .button("Restart") { [nowPlaying] in nowPlaying.restart() }))
        }
        if prefs.appleTimers, prefs.clockMirror {
            switch appleTimer.status {
            case .missing, .failed:
                items.append(AttentionItem(id: "clock-timers", page: .activities, symbol: "timer", tint: .orange,
                                           title: "Timers aren't in Clock yet",
                                           subtitle: "Add one small shortcut and timers from Search and Apple Intelligence become real Clock timers.",
                                           fix: .button("Add Shortcut…") { [appleTimer] in appleTimer.install() }))
            case .unknown, .preparing, .waiting, .ready, .unavailable:
                break
            }
        }
        if SMAppService.mainApp.status == .requiresApproval {
            items.append(AttentionItem(id: "login", page: .general, symbol: "gearshape.fill", tint: .gray,
                                       title: "Allow Open Island to open at login",
                                       subtitle: "Login Items is waiting for your approval.",
                                       fix: .button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }))
        }
        return items
    }

    /// "Ask Again" from Chats: the question goes back into search with Apple Intelligence answering.
    func ask(_ question: String) {
        open(.search)
        search.query = question
        assistant.ask(question)
    }
}
