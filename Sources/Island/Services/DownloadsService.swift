import Foundation
import Observation

/// Live progress for files downloading into ~/Downloads. Browsers publish file progress for the
/// downloads they write (it's what draws Finder's progress pies); Island subscribes to it.
@MainActor
@Observable
final class DownloadsService {
    struct Download: Identifiable, Equatable {
        let id: ObjectIdentifier
        var name: String
        var fraction: Double
        var fileURL: URL?
    }

    private(set) var active: [Download] = []
    /// Average of everything in flight, for the compact ring.
    var overallFraction: Double {
        active.isEmpty ? 0 : active.map(\.fraction).reduce(0, +) / Double(active.count)
    }

    @ObservationIgnored var onFinished: ((URL) -> Void)?

    @ObservationIgnored private var subscriber: Any?
    @ObservationIgnored private var tracked: [ObjectIdentifier: (progress: Progress, observation: NSKeyValueObservation)] = [:]

    func setEnabled(_ on: Bool) {
        if on, subscriber == nil {
            guard let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
            subscriber = Progress.addSubscriber(forFileURL: folder) { [weak self] progress in
                let id = ObjectIdentifier(progress)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.track(progress) }
                }
                return {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.untrack(id) }
                    }
                }
            }
        } else if !on, let subscriber {
            Progress.removeSubscriber(subscriber)
            self.subscriber = nil
            tracked.values.forEach { $0.observation.invalidate() }
            tracked.removeAll()
            active = []
        }
    }

    private func track(_ progress: Progress) {
        let id = ObjectIdentifier(progress)
        guard tracked[id] == nil else { return }
        let observation = progress.observe(\.fractionCompleted, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.update(id) }
            }
        }
        tracked[id] = (progress, observation)
        update(id)
    }

    private func update(_ id: ObjectIdentifier) {
        guard let progress = tracked[id]?.progress else { return }
        let url = progress.userInfo[.fileURLKey] as? URL ?? progress.fileURL
        let item = Download(id: id, name: Self.displayName(url),
                            fraction: min(max(progress.fractionCompleted, 0), 1), fileURL: url)
        if let index = active.firstIndex(where: { $0.id == id }) {
            // Avoid churning the UI on tiny steps.
            if abs(active[index].fraction - item.fraction) >= 0.01 || item.fraction >= 1 { active[index] = item }
        } else {
            active.append(item)
        }
    }

    private func untrack(_ id: ObjectIdentifier) {
        guard let entry = tracked.removeValue(forKey: id) else { return }
        entry.observation.invalidate()
        let finished = entry.progress.fractionCompleted >= 0.99 && !entry.progress.isCancelled
        active.removeAll { $0.id == id }
        let url = entry.progress.userInfo[.fileURLKey] as? URL ?? entry.progress.fileURL
        if finished, let final = Self.finalURL(url) { onFinished?(final) }
    }

    private static let partialExtensions = ["download", "crdownload", "part", "partial"]

    private static func displayName(_ url: URL?) -> String {
        guard let url else { return "Download" }
        return partialExtensions.contains(url.pathExtension.lowercased())
            ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
    }

    /// The finished file: browsers rename "file.zip.download" to "file.zip" when done.
    private static func finalURL(_ url: URL?) -> URL? {
        guard let url else { return nil }
        let final = partialExtensions.contains(url.pathExtension.lowercased()) ? url.deletingPathExtension() : url
        return FileManager.default.fileExists(atPath: final.path) ? final : url
    }
}

#if DEBUG
extension DownloadsService {
    func debugSet(_ items: [(String, Double)]) {
        active = items.enumerated().map { index, item in
            Download(id: ObjectIdentifier(NSNumber(value: index)), name: item.0, fraction: item.1, fileURL: nil)
        }
    }
}
#endif
