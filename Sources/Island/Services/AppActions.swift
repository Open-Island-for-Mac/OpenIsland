import Foundation

/// Things search can do inside apps and the system: "note buy milk", "remind me to call Mom",
/// "directions to SFO", "wifi", "lock screen"… Each is a URL, an AppleScript (macOS asks once
/// to let Island control that app) or a system command.
enum AppActions {
    typealias Result = SearchService.Result

    /// Actions understood from what's typed.
    static func results(for raw: String) -> [Result] {
        let text = raw.trimmingCharacters(in: .whitespaces)
        let lower = text.lowercased()
        guard lower.count >= 2 else { return [] }
        var out: [Result] = []

        func argument(after prefixes: [String]) -> String? {
            for prefix in prefixes where lower.hasPrefix(prefix) {
                let value = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value
            }
            return nil
        }

        if let body = argument(after: ["new note ", "note "]) {
            out.append(note(body))
        }
        if let item = argument(after: ["remind me to ", "new reminder ", "reminder "]) {
            out.append(reminder(item))
        }
        if let to = argument(after: ["email ", "mail "]) {
            out.append(Result(id: "act:mail:\(to)", section: .actions, title: "Email \(to)", subtitle: "Mail",
                              icon: .file(app("Mail")), target: .url("mailto:" + encode(to))))
        }
        if let to = argument(after: ["message ", "text "]) {
            out.append(Result(id: "act:message:\(to)", section: .actions, title: "Message \(to)", subtitle: "Messages",
                              icon: .file(app("Messages")), target: .url("imessage:" + encode(to))))
        }
        if let who = argument(after: ["facetime "]) {
            out.append(Result(id: "act:facetime:\(who)", section: .actions, title: "FaceTime \(who)", subtitle: "FaceTime",
                              icon: .file(app("FaceTime")), target: .url("facetime://" + encode(who))))
        }
        if let place = argument(after: ["directions to ", "navigate to ", "drive to "]) {
            out.append(Result(id: "act:directions:\(place)", section: .actions, title: "Directions to \(place)", subtitle: "Maps",
                              icon: .file(app("Maps")), target: .url("maps://?daddr=" + encode(place))))
        } else if let place = argument(after: ["maps ", "map ", "where is "]) {
            out.append(Result(id: "act:maps:\(place)", section: .actions, title: "Find \(place) in Maps", subtitle: "Maps",
                              icon: .file(app("Maps")), target: .url("maps://?q=" + encode(place))))
        }
        if let song = argument(after: ["play "]) {
            out.append(Result(id: "act:music:\(song)", section: .actions, title: "Find “\(song)” in Music", subtitle: "Music",
                              icon: .file(app("Music")), target: .url("music://music.apple.com/search?term=" + encode(song))))
        }

        for pane in settingsPanes where pane.keywords.contains(where: { matches(lower, $0) }) {
            out.append(Result(id: "act:settings:\(pane.id)", section: .actions, title: "\(pane.title) Settings",
                              subtitle: "System Settings", icon: .file(app("System Settings")),
                              target: .url("x-apple.systempreferences:" + pane.id)))
        }
        // Lock, sleep and the like run straight away, so they need the exact words.
        for command in systemCommands where command.keywords.contains(lower) {
            out.append(command.result)
        }
        return out
    }

    /// Shortcuts for the app that is the top hit, e.g. Notes › New Note.
    static func results(forApp name: String) -> [Result] {
        switch name {
        case "Notes": [note(nil)]
        case "Reminders": [reminder(nil)]
        case "Mail": [Result(id: "act:mail:new", section: .actions, title: "New Email", subtitle: "Mail",
                             icon: .file(app("Mail")), target: .url("mailto:"))]
        case "Messages": [Result(id: "act:message:new", section: .actions, title: "New Message", subtitle: "Messages",
                                 icon: .file(app("Messages")), target: .url("imessage:"))]
        case "System Settings": settingsPanes.prefix(4).map { pane in
            Result(id: "act:settings:\(pane.id)", section: .actions, title: "\(pane.title) Settings",
                   subtitle: "System Settings", icon: .file(app("System Settings")),
                   target: .url("x-apple.systempreferences:" + pane.id))
        }
        case "Finder": ["Downloads", "Documents", "Desktop"].map { folder in
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(folder)
            return Result(id: "act:folder:\(folder)", section: .actions, title: "Open \(folder)", subtitle: "Finder",
                          icon: .file(url), target: .file(url))
        }
        default: []
        }
    }

    // MARK: Catalog

    private struct Pane {
        let id: String
        let title: String
        let keywords: [String]
    }

    private static let settingsPanes: [Pane] = [
        Pane(id: "com.apple.wifi-settings-extension", title: "Wi-Fi", keywords: ["wifi", "wi-fi", "wireless", "network"]),
        Pane(id: "com.apple.BluetoothSettings", title: "Bluetooth", keywords: ["bluetooth"]),
        Pane(id: "com.apple.Battery-Settings.extension", title: "Battery", keywords: ["battery", "low power"]),
        Pane(id: "com.apple.Displays-Settings.extension", title: "Displays", keywords: ["display", "displays", "brightness", "resolution"]),
        Pane(id: "com.apple.Sound-Settings.extension", title: "Sound", keywords: ["sound", "audio output", "speakers"]),
        Pane(id: "com.apple.Notifications-Settings.extension", title: "Notifications", keywords: ["notifications"]),
        Pane(id: "com.apple.Focus-Settings.extension", title: "Focus", keywords: ["focus", "do not disturb", "dnd"]),
        Pane(id: "com.apple.settings.PrivacySecurity.extension", title: "Privacy & Security", keywords: ["privacy", "security", "permissions"]),
        Pane(id: "com.apple.Wallpaper-Settings.extension", title: "Wallpaper", keywords: ["wallpaper", "background"]),
        Pane(id: "com.apple.Keyboard-Settings.extension", title: "Keyboard", keywords: ["keyboard", "shortcuts settings"]),
        Pane(id: "com.apple.Trackpad-Settings.extension", title: "Trackpad", keywords: ["trackpad", "gestures"]),
        Pane(id: "com.apple.Siri-Settings.extension", title: "Apple Intelligence & Siri", keywords: ["siri", "apple intelligence"]),
        Pane(id: "com.apple.Desktop-Settings.extension", title: "Desktop & Dock", keywords: ["dock", "desktop & dock", "stage manager"]),
        Pane(id: "com.apple.Software-Update-Settings.extension", title: "Software Update", keywords: ["software update", "update macos"]),
    ]

    private struct Command {
        let keywords: [String]
        let result: Result
    }

    /// Lock Screen, Sleep, Screenshot and Light / Dark Mode, for the trackpad's edge buttons.
    static var systemCommandResults: [Result] { systemCommands.map(\.result) }

    private static let systemCommands: [Command] = [
        Command(keywords: ["lock screen", "lock mac", "lock"],
                result: Result(id: "act:lock", section: .actions, title: "Lock Screen", subtitle: "Turns off the display",
                               icon: .symbol("lock.fill", .secondary), target: .command("/usr/bin/pmset", ["displaysleepnow"]))),
        Command(keywords: ["sleep", "sleep mac"],
                result: Result(id: "act:sleep", section: .actions, title: "Sleep", subtitle: "Puts your Mac to sleep",
                               icon: .symbol("moon.fill", .indigo), target: .command("/usr/bin/pmset", ["sleepnow"]))),
        Command(keywords: ["screenshot", "screen shot", "screen recording", "record screen"],
                result: Result(id: "act:screenshot", section: .actions, title: "Screenshot", subtitle: "Capture or record the screen",
                               icon: .file(app("Screenshot")), target: .file(app("Screenshot")))),
        Command(keywords: ["dark mode", "light mode", "appearance"],
                result: Result(id: "act:appearance", section: .actions, title: "Switch Light / Dark Mode", subtitle: "Appearance",
                               icon: .symbol("circle.lefthalf.filled", .secondary),
                               target: .script("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"))),
    ]

    private static func note(_ body: String?) -> Result {
        let script = body.map { "tell application \"Notes\"\nmake new note with properties {body:\"\(escape($0))\"}\nactivate\nend tell" }
            ?? "tell application \"Notes\"\nactivate\nmake new note\nend tell"
        return Result(id: body == nil ? "act:note:new" : "act:note", section: .actions,
                      title: body.map { "New note: “\($0)”" } ?? "New Note", subtitle: "Notes",
                      icon: .file(app("Notes")), target: .script(script))
    }

    static func reminder(_ item: String?) -> Result {
        let script = item.map { "tell application \"Reminders\" to make new reminder with properties {name:\"\(escape($0))\"}" }
            ?? "tell application \"Reminders\" to activate"
        return Result(id: item == nil ? "act:reminder:new" : "act:reminder", section: .actions,
                      title: item.map { "Remind me to \($0)" } ?? "New Reminder", subtitle: "Reminders",
                      icon: .file(app("Reminders")), target: .script(script))
    }

    private static func matches(_ text: String, _ keyword: String) -> Bool {
        text == keyword || (text.count >= 3 && keyword.hasPrefix(text))
    }

    private static func app(_ name: String) -> URL {
        for folder in ["/System/Applications", "/System/Applications/Utilities", "/Applications"] {
            let url = URL(fileURLWithPath: "\(folder)/\(name).app")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return URL(fileURLWithPath: "/System/Applications/\(name).app")
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func encode(_ text: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=#?")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }
}
