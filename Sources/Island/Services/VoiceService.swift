import AppKit
import AVFoundation
import Observation
import Speech

/// Listens for a spoken question with on-device speech recognition. It ends on its own after a
/// short pause, then hands the words to Apple Intelligence.
@MainActor
@Observable
final class VoiceService {
    enum Phase: Equatable {
        case idle
        case listening
        case finished
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var transcript = ""
    /// Smoothed microphone level, 0…1, for the glow and the island's level bars.
    private(set) var level: Double = 0

    @ObservationIgnored var onHeard: ((String) -> Void)?
    /// A follow-up chance passed with nothing said.
    @ObservationIgnored var onNoSpeech: (() -> Void)?
    @ObservationIgnored var onFailed: (() -> Void)?
    /// Bumped by stop(), so a start still waiting on a permission prompt knows it was cancelled.
    @ObservationIgnored private var generation = 0
    /// Listening again after an answer, as Siri does: silence just ends the conversation.
    private(set) var isFollowUp = false

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var silenceTask: Task<Void, Never>?
    @ObservationIgnored private var limitTask: Task<Void, Never>?
    @ObservationIgnored private var waitTask: Task<Void, Never>?

    func start(followUp: Bool = false) async {
        stop()
        let mine = generation
        isFollowUp = followUp
        transcript = ""
        level = 0
        let authorized = await Self.authorize()
        guard mine == generation else { return }   // closed while macOS was asking
        guard authorized else {
            phase = .failed("Allow Open Island to use the microphone and speech recognition in System Settings › Privacy & Security.")
            onFailed?()
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            phase = .failed("Speech recognition isn't available right now.")
            onFailed?()
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            phase = .failed("No microphone is available. Open the lid or connect one, then try again.")
            onFailed?()
            return
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format,
                         block: Self.makeTap(request: request) { [weak self] level in
                             DispatchQueue.main.async { MainActor.assumeIsolated { self?.heardLevel(level) } }
                         })
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            phase = .failed("Couldn't start the microphone: \(error.localizedDescription)")
            onFailed?()
            return
        }

        task = recognizer.recognitionTask(with: request, resultHandler: Self.makeResultHandler { [weak self] text, isFinal, failed in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.recognized(text, isFinal: isFinal, failed: failed) } }
        })
        phase = .listening
        limitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, !Task.isCancelled, self.phase == .listening else { return }
            self.finishListening()
        }
        if followUp {
            NSSound(named: "Tink").map { $0.volume = 0.35; $0.play() }   // the mic is open again
            // Give up on a follow-up if nothing is said for a few seconds.
            waitTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))   // Siri AI's island attention timeout
                guard let self, !Task.isCancelled, self.phase == .listening, self.transcript.isEmpty else { return }
                self.finishListening()
            }
        }
    }

    /// Stop listening now and use what was heard.
    func finishListening() {
        guard phase == .listening else { return }
        stopAudio()
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty, isFollowUp {
            phase = .idle
            onNoSpeech?()
        } else if text.isEmpty {
            phase = .failed("I didn't catch that. Press ⌥⇧Space and try again.")
            onFailed?()
        } else {
            phase = .finished
            onHeard?(text)
        }
    }

    func stop() {
        generation += 1
        stopAudio()
        phase = .idle
        level = 0
    }

    private func stopAudio() {
        silenceTask?.cancel()
        limitTask?.cancel()
        waitTask?.cancel()
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        level = 0
    }

    private func heardLevel(_ value: Double) {
        guard phase == .listening else { return }
        level = level * 0.6 + value * 0.4
    }

    private func recognized(_ text: String?, isFinal: Bool, failed: Bool) {
        guard phase == .listening else { return }
        if let text, !text.isEmpty, text != transcript {
            transcript = text
            // A pause after speaking ends the question.
            silenceTask?.cancel()
            silenceTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.4))
                guard let self, !Task.isCancelled else { return }
                self.finishListening()
            }
        }
        if isFinal || failed { finishListening() }
    }

    // These run on audio and recognition threads, so they're built outside the main actor.

    nonisolated private static func makeTap(request: SFSpeechAudioBufferRecognitionRequest,
                                            level: @escaping @Sendable (Double) -> Void) -> AVAudioNodeTapBlock {
        nonisolated(unsafe) let request = request
        return { buffer, _ in
            request.append(buffer)
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
            let rms = sqrt(sum / Float(buffer.frameLength))
            // Map roughly -50…-10 dBFS onto 0…1.
            let db = 20 * log10(max(rms, 1e-6))
            level(Double(min(max((db + 50) / 40, 0), 1)))
        }
    }

    nonisolated private static func makeResultHandler(
        _ handler: @escaping @Sendable (String?, Bool, Bool) -> Void
    ) -> @Sendable (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            handler(result?.bestTranscription.formattedString, result?.isFinal ?? false, error != nil)
        }
    }

    nonisolated private static func authorize() async -> Bool {
        let speech = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }
}

#if DEBUG
extension VoiceService {
    func debugSet(phase: Phase, transcript: String, level: Double) {
        self.phase = phase
        self.transcript = transcript
        self.level = level
    }
}
#endif
