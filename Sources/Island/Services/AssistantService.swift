import Foundation
import FoundationModels
import Observation

/// On-device Apple Intelligence in search and voice, through Apple's Foundation Models framework.
/// Answers stream in as they're generated; nothing leaves the Mac. Like Siri, it can also act:
/// play music, control playback and volume, start timers, open apps, add reminders and run
/// Shortcuts (see AssistantTools.swift).
@MainActor
@Observable
final class AssistantService {
    enum State: Equatable {
        case idle
        case thinking
        case answering
        case done
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var question = ""
    private(set) var answer = ""

    var isActive: Bool { state != .idle }

    /// Nil when the model can be used; otherwise what the user needs to do.
    var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in System Settings to ask questions here."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence is still getting ready on this Mac. Try again in a few minutes."
        case .unavailable(.deviceNotEligible):
            return "This Mac doesn't support Apple Intelligence."
        case .unavailable:
            return "Apple Intelligence isn't available right now."
        }
    }

    var isAvailable: Bool { unavailableReason == nil }

    /// What the model may do on the Mac.
    @ObservationIgnored var actions = AssistantActions()
    /// Settings › Apple Intelligence › Let Apple Intelligence take actions.
    @ObservationIgnored var toolsEnabled = true {
        didSet { if toolsEnabled != oldValue { session = nil } }
    }
    /// Called with the answer so far as it streams, and with the full answer once it is done.
    @ObservationIgnored var onPartial: ((String) -> Void)?
    @ObservationIgnored var onComplete: ((String) -> Void)?
    @ObservationIgnored var onFailed: (() -> Void)?

    @ObservationIgnored private var session: LanguageModelSession?
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Loads the model while the user is still typing, so the first answer starts sooner.
    func prewarm() {
        guard isAvailable else { return }
        currentSession().prewarm()
    }

    func ask(_ text: String) {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        task?.cancel()
        question = prompt
        answer = ""
        guard isAvailable else {
            state = .failed(unavailableReason ?? "Apple Intelligence isn't available.")
            onFailed?()
            return
        }
        state = .thinking
        let session = currentSession()
        task = Task { [weak self] in
            do {
                for try await snapshot in session.streamResponse(to: Self.withNow(prompt)) {
                    guard let self, !Task.isCancelled else { return }
                    self.answer = snapshot.content
                    self.state = .answering
                    self.onPartial?(self.answer)
                }
                guard let self, !Task.isCancelled else { return }
                self.state = .done
                self.onComplete?(self.answer)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.state = .failed(Self.describe(error))
                self.onFailed?()
            }
        }
    }

    /// Back to the search results, keeping the conversation for a follow-up.
    func dismissAnswer() {
        task?.cancel()
        state = .idle
    }

    /// Forget the conversation (when the island closes).
    func reset() {
        task?.cancel()
        session = nil
        state = .idle
        question = ""
        answer = ""
    }

    private func currentSession() -> LanguageModelSession {
        if let session { return session }
        // A general assistant that happens to live in the island: it answers anything and acts when
        // asked. (Telling it that it was "built into Open Island" made the small on-device model refuse
        // ordinary questions as out of scope.)
        let tools = toolsEnabled ? actions.tools : []
        let session = LanguageModelSession(tools: tools, instructions: """
            You are a friendly, knowledgeable assistant on the user's Mac, like Siri. Answer any \
            question the user asks — science, history, maths, writing, advice, everyday facts — \
            as well as you can from what you know. Never say a topic is outside what you can help \
            with; if you're not sure of a detail, say so briefly and give your best answer.
            Reply in two to five short sentences of plain spoken English, because answers may be \
            read aloud. No Markdown, lists, headings or tables.
            You can also act on the Mac with your tools. When the user asks you to play music, \
            pause, resume or skip, change the volume, set a timer, open an app, add a reminder or \
            run one of their shortcuts, call the matching tool, then say what you did in one short \
            sentence. Never claim you can't play music or control the Mac: use the tools.
            Each question starts with the current date, time and time zone in brackets. Use them for \
            anything about the time or date, and never guess or make up a time.
            """)
        self.session = session
        return session
    }

    /// The model has no clock: every question carries the real date and time, so "what time is
    /// it?" is answered from this Mac rather than guessed (and stays right across midnight).
    private static func withNow(_ prompt: String) -> String {
        let now = Date()
        let date = now.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
        let time = now.formatted(date: .omitted, time: .shortened)
        let zone = TimeZone.current.localizedName(for: .generic, locale: .current) ?? TimeZone.current.identifier
        return "[Now: \(date), \(time), \(zone)]\n\(prompt)"
    }

    private static func describe(_ error: Error) -> String {
        if let generation = error as? LanguageModelSession.GenerationError {
            switch generation {
            case .guardrailViolation: return "Apple Intelligence can't help with that request."
            case .exceededContextWindowSize: return "That conversation got too long. Close the island and ask again."
            case .unsupportedLanguageOrLocale: return "Apple Intelligence doesn't support this language yet."
            default: break
            }
        }
        return "Apple Intelligence couldn't answer: \(error.localizedDescription)"
    }
}

#if DEBUG
extension AssistantService {
    func debugSet(question: String, answer: String) {
        self.question = question
        self.answer = answer
        state = .done
    }
}
#endif
