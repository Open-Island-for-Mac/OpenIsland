import AVFoundation
import NaturalLanguage
import os

/// Reads Apple Intelligence answers aloud in the most natural voice this Mac has, sentence by
/// sentence while the answer is still streaming.
///
/// Voice, best first:
/// 1. The system voice from System Settings › Accessibility › Read & Speak, through
///    `prefersAssistiveTechnologySettings`. When that is a Siri voice (it is by default), this is
///    Siri's own neural voice, rendered by the system at 48 kHz. It is the only public way to reach a
///    Siri voice: `AVSpeechSynthesisVoice(identifier:)` returns nil for every Siri identifier.
/// 2. The best installed Premium or Enhanced voice for the user's language.
/// 3. The default voice for the language.
@MainActor
final class AnswerSpeaker: NSObject {
    enum Route: Equatable, Sendable {
        case systemVoice(siri: Bool)
        case voice(id: String, name: String)
    }

    /// Called once the last queued sentence has been spoken (not after `stop()`).
    var onFinished: (() -> Void)?
    private(set) var route: Route?
    private(set) var isSpeaking = false

    private let synth = AVSpeechSynthesizer()
    private let probeSynth = AVSpeechSynthesizer()
    /// "en-US"; Locale's "en_US" resolves to the low-quality compact voice.
    private let language = AVSpeechSynthesisVoice.currentLanguageCode()
    private var fallbackVoice: AVSpeechSynthesisVoice?
    /// The part of the answer already handed to the synthesizer.
    private var queuedText = ""
    private var pending: Set<ObjectIdentifier> = []
    private var finishing = false

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Picks the voice and warms it up. Call when voice mode starts, while the user is still talking:
    /// a cold Siri voice takes about 0.7 s to its first sound, a warm one about 0.1 s.
    func prepare() async {
        if route != nil { return }
        let siriHint = Self.systemVoiceIsSiri(language: language)
        let rate = await probeSystemVoiceSampleRate()
        if siriHint || rate >= 24_000 {
            // Siri's neural voices render at 48 kHz; every other voice at 22.05 kHz.
            route = .systemVoice(siri: true)
        } else if let voice = Self.bestInstalledVoice(for: language) {
            fallbackVoice = voice
            route = .voice(id: voice.identifier, name: voice.name)
        } else {
            route = .systemVoice(siri: false)
        }
    }

    /// Feed each streamed snapshot (the whole answer so far); complete sentences are spoken at once.
    func stream(_ answerSoFar: String) {
        enqueueSentences(from: answerSoFar, final: false)
    }

    /// Feed the finished answer: speaks whatever hasn't been spoken, then calls `onFinished`.
    func finish(_ answer: String) {
        finishing = true
        enqueueSentences(from: answer, final: true)
        if pending.isEmpty { complete() }
    }

    func stop() {
        finishing = false
        pending.removeAll()
        queuedText = ""
        isSpeaking = false
        if synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at: .immediate) }
    }

    // MARK: Queueing

    private func enqueueSentences(from text: String, final: Bool) {
        // If the model revised text that was already spoken, carry on after what both share.
        if !text.hasPrefix(queuedText) {
            queuedText = String(text.prefix(text.commonPrefix(with: queuedText).count))
        }
        let rest = String(text.dropFirst(queuedText.count))
        guard let chunk = Self.readyChunk(rest, final: final) else { return }
        queuedText += chunk
        let spoken = Self.speakable(chunk)
        guard !spoken.isEmpty else { return }
        let utterance = makeUtterance(spoken)
        pending.insert(ObjectIdentifier(utterance))
        synth.speak(utterance)
        isSpeaking = true
    }

    /// The complete sentences at the start of `rest` (all of it when `final`), or nil.
    nonisolated static func readyChunk(_ rest: String, final: Bool) -> String? {
        guard !rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if final { return rest }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = rest
        let sentences = tokenizer.tokens(for: rest.startIndex..<rest.endIndex)
        // The last sentence may still be growing; it is spoken once the next one starts.
        guard sentences.count > 1 else { return nil }
        return String(rest[rest.startIndex..<sentences[sentences.count - 2].upperBound])
    }

    private func makeUtterance(_ text: String) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        // The default rate is Siri's own pace (about 187 words a minute); the curve is steep, so leave it.
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.postUtteranceDelay = 0.04   // a breath between streamed sentences
        switch route {
        case .voice?:
            utterance.voice = fallbackVoice
        case .systemVoice?, nil:
            utterance.prefersAssistiveTechnologySettings = true
        }
        return utterance
    }

    private func utteranceEnded(_ id: ObjectIdentifier) {
        guard pending.remove(id) != nil else { return }   // dropped by stop()
        if pending.isEmpty, finishing { complete() }
    }

    private func complete() {
        finishing = false
        isSpeaking = false
        queuedText = ""
        onFinished?()
    }

    // MARK: Choosing the voice

    /// A hint from the Read & Speak setting (a private key, so it is only a hint).
    nonisolated static func systemVoiceIsSiri(language: String) -> Bool {
        guard let list = UserDefaults(suiteName: "com.apple.Accessibility")?
            .array(forKey: "SpokenContentDefaultVoiceSelectionsByLanguage") else { return false }
        let base = language.split(separator: "-").first.map(String.init) ?? language
        for case let selection as [String: Any] in list {
            let bound = selection["boundLanguage"] as? String ?? ""
            guard bound == base || bound == language else { continue }
            return (selection["voiceId"] as? String)?.hasPrefix("com.apple.siri") == true
        }
        return false
    }

    nonisolated static func bestInstalledVoice(for language: String) -> AVSpeechSynthesisVoice? {
        let base = language.split(separator: "-").first.map(String.init) ?? language
        let usable = AVSpeechSynthesisVoice.speechVoices().filter { voice in
            !voice.voiceTraits.contains(.isNoveltyVoice)
                && !voice.voiceTraits.contains(.isPersonalVoice)
                && !voice.identifier.hasPrefix("com.apple.eloquence")
                && !voice.identifier.hasPrefix("com.apple.speech.synthesis.voice")
                && voice.quality != .default
        }
        func best(_ voices: [AVSpeechSynthesisVoice]) -> AVSpeechSynthesisVoice? {
            voices.max { $0.quality.rawValue < $1.quality.rawValue }
        }
        return best(usable.filter { $0.language == language })
            ?? best(usable.filter { $0.language.hasPrefix(base + "-") })
            ?? AVSpeechSynthesisVoice(language: language)
    }

    /// Renders one word with the system voice into memory (never to the speakers) and returns its
    /// sample rate, or 0. It also loads the voice, so the real answer starts quickly.
    private func probeSystemVoiceSampleRate() async -> Double {
        let probe = AVSpeechUtterance(string: "Okay.")
        probe.prefersAssistiveTechnologySettings = true
        let once = OSAllocatedUnfairLock<CheckedContinuation<Double, Never>?>(initialState: nil)
        let rate = await withCheckedContinuation { (continuation: CheckedContinuation<Double, Never>) in
            once.withLock { $0 = continuation }
            probeSynth.write(probe) { @Sendable buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return }
                let sampleRate = pcm.format.sampleRate
                once.withLock { $0?.resume(returning: sampleRate); $0 = nil }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                once.withLock { $0?.resume(returning: 0); $0 = nil }
            }
        }
        probeSynth.stopSpeaking(at: .immediate)
        return rate
    }

    /// Strips the Markdown the model sometimes writes, so the voice doesn't read out symbols.
    nonisolated static func speakable(_ text: String) -> String {
        var s = text
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?m)^\s{0,3}(#{1,6}|[-*•]|\d+\.)\s+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(\*\*|__|`|~~|\*)"#, with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension AnswerSpeaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.utteranceEnded(id) }
    }
}
