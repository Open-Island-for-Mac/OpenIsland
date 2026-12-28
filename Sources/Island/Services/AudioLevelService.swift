import Accelerate
import CoreAudio
import Observation
import os

/// Follows the music. A Core Audio process tap hears what the Mac is playing (macOS asks once
/// for permission to record system audio); each frame is split into six bands, bass to treble,
/// one per waveform bar, so the bars, waves and glow move with the song. Nothing is recorded or stored.
@MainActor
@Observable
final class AudioLevelService {
    /// 0…1 per band, bass to treble (`SpectrumAnalyzer.bandCount` of them).
    private(set) var bands: [Float] = SpectrumAnalyzer.silence
    /// 0…1 overall loudness.
    private(set) var loudness: Float = 0
    /// True while real levels are arriving; otherwise views use their own animation.
    private(set) var isLive = false
    /// What the listener is doing, for Settings (and written to diagnostics.txt).
    private(set) var status = "Off" { didSet { if status != oldValue { Self.writeDiagnostics(status) } } }

    @ObservationIgnored private var tap: AudioHardwareTap?
    @ObservationIgnored private var aggregate: AudioHardwareAggregateDevice?
    @ObservationIgnored private var procID: AudioDeviceIOProcID?
    @ObservationIgnored private var analyzer: SpectrumAnalyzer?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private let queue = DispatchQueue(label: "io.github.open-island-for-mac.openisland.audio-levels", qos: .userInteractive)

    /// The start of the UID of Open Island's own listening device (a private aggregate holding the
    /// tap), so lists of outputs can leave it out.
    nonisolated static let listeningDeviceUIDPrefix = "io.github.open-island-for-mac.openisland.levels."

    func setActive(_ active: Bool) {
        if active { start() } else { stop() }
    }

    /// The output device changed (AirPods connected): listen again through the new one.
    func restart() {
        guard tap != nil else { return }
        stop()
        start()
    }

    private func start() {
        guard tap == nil else { return }
        let system = AudioHardwareSystem.shared
        do {
            // Everything the Mac plays except Open Island itself, mixed to mono, without changing what you hear.
            let me = (try? system.process(for: getpid()))?.id
            let description = CATapDescription(monoGlobalTapButExcludeProcesses: me.map { [$0] } ?? [])
            description.isPrivate = true
            description.muteBehavior = .unmuted
            guard let tap = try system.makeProcessTap(description: description) else { status = "Couldn't create the tap"; return }
            self.tap = tap
            var composition: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Open Island Music Levels",
                kAudioAggregateDeviceUIDKey: Self.listeningDeviceUIDPrefix + UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: try tap.uid, kAudioSubTapDriftCompensationKey: true]],
            ]
            if let output = try system.defaultOutputDevice {
                let uid = try output.uid
                composition[kAudioAggregateDeviceMainSubDeviceKey] = uid
                composition[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: uid]]
            }
            guard let aggregate = try system.makeAggregateDevice(description: composition) else {
                stop()
                status = "Couldn't create the listening device"
                return
            }
            self.aggregate = aggregate

            let analyzer = SpectrumAnalyzer(sampleRate: (try? tap.format.mSampleRate) ?? 48_000)
            self.analyzer = analyzer
            guard let procID = Self.makeIOProc(device: aggregate.id, queue: queue, analyzer: analyzer) else {
                stop()
                status = "Couldn't start listening"
                return
            }
            self.procID = procID
            try aggregate.start(IOProcID: procID)
            status = "Listening, waiting for sound"
        } catch {
            stop()
            status = "Failed: \(error.localizedDescription)"
            return
        }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self, let analyzer = self.analyzer else { return }
                let frame = analyzer.latest()
                self.isLive = frame.isFresh
                // Silence while music plays usually means macOS hasn't allowed Island to hear it.
                self.status = frame.isFresh ? "Following the music" : "Listening, but hearing silence"
                self.bands = frame.bands
                self.loudness = frame.loudness
            }
        }
    }

    /// Built outside the main actor, so the callback isn't tied to it: it runs on the audio queue.
    nonisolated private static func makeIOProc(device: AudioObjectID, queue: DispatchQueue,
                                               analyzer: SpectrumAnalyzer) -> AudioDeviceIOProcID? {
        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, device, queue) { _, input, _, _, _ in
            analyzer.process(input)
        }
        return status == noErr ? procID : nil
    }

    private func stop() {
        pollTask?.cancel()
        pollTask = nil
        if let aggregate {
            if let procID {
                try? aggregate.stop(IOProcID: procID)
                AudioDeviceDestroyIOProcID(aggregate.id, procID)
            }
            try? AudioHardwareSystem.shared.destroyAggregateDevice(aggregate)
        }
        if let tap { try? AudioHardwareSystem.shared.destroyProcessTap(tap) }
        procID = nil
        aggregate = nil
        tap = nil
        analyzer = nil
        isLive = false
        bands = SpectrumAnalyzer.silence
        loudness = 0
        status = "Off"
    }

    private static func writeDiagnostics(_ status: String) {
        let folder = AppPaths.support
        let line = "\(Date().formatted(date: .omitted, time: .standard)) music levels: \(status)\n"
        let url = folder.appendingPathComponent("diagnostics.txt")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}

/// Turns raw samples into band levels. `process` runs on the audio queue; `latest` on the main
/// actor. Only the small result crosses between them, under a lock.
final class SpectrumAnalyzer: @unchecked Sendable {
    struct Frame: Sendable {
        var bands: [Float]
        var loudness: Float
        var isFresh: Bool
    }

    private struct Shared {
        var bands: [Float] = SpectrumAnalyzer.silence
        var loudness: Float = 0
        var lastSound: UInt64 = 0
    }

    /// 2048 samples (about 23 Hz a bin, a 43 ms window), so even the narrow bass bands get bins of
    /// their own; at 1024 the first two shared a single bin. A new frame starts every quarter window
    /// (about 11 ms at 48 kHz), the rate the smoothing and the peak decay below are tuned for.
    private static let size = 2048
    private static let hop = size / 4
    private static let log2n = vDSP_Length(11)
    /// Sub-bass, bass, low mids, mids, presence, treble, in Hz: one per waveform bar.
    private static let ranges: [(Double, Double)] = [(40, 90), (90, 200), (200, 500), (500, 1200), (1200, 3000), (3000, 9000)]
    static let bandCount = ranges.count
    static let silence = [Float](repeating: 0, count: bandCount)

    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    private let setup: FFTSetup
    private let window: [Float]
    private let bins: [Range<Int>]
    // Touched only on the audio queue.
    private var pending: [Float] = []
    private var smoothed: [Float] = SpectrumAnalyzer.silence
    private var peaks = [Float](repeating: -30, count: SpectrumAnalyzer.bandCount)
    private var smoothedLoudness: Float = 0

    init(sampleRate: Double) {
        setup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))!
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: Self.size, isHalfWindow: false)
        let binWidth = sampleRate / Double(Self.size)
        bins = Self.ranges.map { low, high in
            max(1, Int(low / binWidth))..<min(Self.size / 2, max(Int(low / binWidth) + 2, Int(high / binWidth)))
        }
        pending.reserveCapacity(Self.size * 2)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    func process(_ list: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let first = buffers.first, let data = first.mData else { return }
        // One interleaved buffer, or one buffer per channel: either way, follow the first channel.
        let stride = buffers.count == 1 ? max(1, Int(first.mNumberChannels)) : 1
        let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / stride
        let samples = data.assumingMemoryBound(to: Float.self)
        for index in 0..<frames { pending.append(samples[index * stride]) }
        while pending.count >= Self.size {
            analyze(Array(pending.prefix(Self.size)))
            pending.removeFirst(Self.hop)   // frames overlapping by three quarters
        }
    }

    func latest() -> Frame {
        let now = DispatchTime.now().uptimeNanoseconds
        return shared.withLock { state in
            Frame(bands: state.bands, loudness: state.loudness, isFresh: now &- state.lastSound < 600_000_000)
        }
    }

    private func analyze(_ frame: [Float]) {
        let half = Self.size / 2
        let windowed = vDSP.multiply(frame, window)
        let rms = vDSP.rootMeanSquare(windowed)
        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        var power = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                windowed.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
                power.withUnsafeMutableBufferPointer { vDSP_zvmags(&split, 1, $0.baseAddress!, 1, vDSP_Length(half)) }
            }
        }

        for (band, range) in bins.enumerated() {
            let energy = power[range].reduce(0, +) / Float(range.count)
            let db = 10 * log10(energy + 1e-12)
            // Each band finds its own level, so quiet songs still move: the bar spans the
            // 30 dB below the loudest moment of the last few seconds.
            peaks[band] = max(db, peaks[band] - 0.04)
            let target = pow(min(1, max(0, (db - (peaks[band] - 30)) / 30)), 1.4)
            let rate: Float = target > smoothed[band] ? 0.55 : 0.16
            smoothed[band] += (target - smoothed[band]) * rate
        }
        let loud = min(1, max(0, (20 * log10(rms + 1e-9) + 50) / 45))
        smoothedLoudness += (loud - smoothedLoudness) * (loud > smoothedLoudness ? 0.5 : 0.12)

        let bands = smoothed
        let loudness = smoothedLoudness
        let heard = rms > 1e-4
        let now = DispatchTime.now().uptimeNanoseconds
        shared.withLock { state in
            state.bands = bands
            state.loudness = loudness
            if heard { state.lastSound = now }
        }
    }
}
