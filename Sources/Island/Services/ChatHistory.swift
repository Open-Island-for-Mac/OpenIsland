import Foundation
import Observation

/// Every question asked through search or voice, with Apple Intelligence's answer, kept on this
/// Mac in ~/Library/Application Support/Open Island/chats.json.
@MainActor
@Observable
final class ChatHistory {
    struct Chat: Codable, Identifiable, Equatable {
        enum Source: String, Codable { case search, voice }
        var id = UUID()
        var date: Date
        var question: String
        var answer: String
        var source: Source
    }

    private(set) var chats: [Chat] = []

    @ObservationIgnored private let url: URL = {
        let folder = AppPaths.support
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("chats.json")
    }()

    init() {
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder.history.decode([Chat].self, from: data) {
            chats = saved
        }
    }

    func add(question: String, answer: String, source: Chat.Source) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !answer.isEmpty else { return }
        chats.insert(Chat(date: Date(), question: question, answer: answer, source: source), at: 0)
        if chats.count > 500 { chats.removeLast(chats.count - 500) }
        save()
    }

    func delete(_ chat: Chat) {
        chats.removeAll { $0.id == chat.id }
        save()
    }

    func clear() {
        chats.removeAll()
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder.history.encode(chats) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

private extension JSONEncoder {
    static var history: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var history: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
