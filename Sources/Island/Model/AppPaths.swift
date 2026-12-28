import Foundation

/// Where Open Island keeps its files, and the one-time move from its old name ("Island",
/// app ID dev.local.Island) so chats, suggestions and settings carry over.
enum AppPaths {
    /// ~/Library/Application Support/Open Island
    static let support: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Open Island", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// Run before anything reads settings or files.
    static func migrateFromIsland() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "migratedFromIsland") else { return }
        defaults.set(true, forKey: "migratedFromIsland")

        // Settings: only the old app's own keys, not the global ones.
        let old = "dev.local.Island" as CFString
        if let keys = CFPreferencesCopyKeyList(old, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String],
           let values = CFPreferencesCopyMultiple(keys as CFArray, old, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any] {
            for (key, value) in values where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }

        // Files: chats, usage and diagnostics.
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let oldFolder = base.appendingPathComponent("Island", isDirectory: true)
        let newFolder = base.appendingPathComponent("Open Island", isDirectory: true)
        guard FileManager.default.fileExists(atPath: oldFolder.path) else { return }
        try? FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: oldFolder.path)) ?? []
        for name in names where !FileManager.default.fileExists(atPath: newFolder.appendingPathComponent(name).path) {
            try? FileManager.default.copyItem(at: oldFolder.appendingPathComponent(name), to: newFolder.appendingPathComponent(name))
        }
    }
}
