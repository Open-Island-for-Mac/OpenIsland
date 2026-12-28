import AppKit
import Observation

/// Files parked on the island: drop them in, drag them out later, or AirDrop them.
@MainActor
@Observable
final class ShelfStore {
    struct Item: Identifiable, Equatable {
        let id: UUID
        let url: URL
        var name: String { url.lastPathComponent }
    }

    private(set) var items: [Item] = []
    @ObservationIgnored private var iconCache: [URL: NSImage] = [:]
    @ObservationIgnored private let storageKey = "shelfPaths"

    init() {
        let paths = UserDefaults.standard.stringArray(forKey: storageKey) ?? []
        items = paths
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { Item(id: UUID(), url: $0) }
    }

    func add(_ urls: [URL]) {
        for url in urls {
            let file = ((url as NSURL).filePathURL ?? url).standardizedFileURL
            guard file.isFileURL, !items.contains(where: { $0.url == file }) else { continue }
            items.append(Item(id: UUID(), url: file))
        }
        save()
    }

    func remove(_ item: Item) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items.removeAll()
        save()
    }

    func open(_ item: Item) {
        NSWorkspace.shared.open(item.url)
    }

    func reveal(_ item: Item) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func airDrop(_ selection: [Item]? = nil) {
        let urls = (selection ?? items).map(\.url)
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        NSApp.activate()
        service.perform(withItems: urls)
    }

    func icon(for item: Item) -> NSImage {
        if let cached = iconCache[item.url] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: item.url.path)
        iconCache[item.url] = icon
        return icon
    }

    private func save() {
        UserDefaults.standard.set(items.map(\.url.path), forKey: storageKey)
    }
}

#if DEBUG
extension ShelfStore {
    func debugSet(_ urls: [URL]) {
        items = urls.map { Item(id: UUID(), url: $0) }
    }
}
#endif
