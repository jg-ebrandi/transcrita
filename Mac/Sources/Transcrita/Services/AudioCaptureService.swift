import AppKit
@preconcurrency import AVFoundation
import CoreAudio
import CoreGraphics
import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit

struct AudioDeviceOption: Identifiable, Hashable, Sendable {
    let id: String // uniqueID
    let name: String
}

struct CaptureSourceOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

struct AvailableCaptureSources: Sendable {
    let displays: [CaptureSourceOption]
    let apps: [CaptureSourceOption]
    let windows: [CaptureSourceOption]
}

struct AudioChunk: Sendable {
    let source: AudioSourceKind
    let samples: [Float] // 16kHz mono Float32
    let timestamp: TimeInterval
}

enum AudioCaptureError: LocalizedError {
    case noDisplayFound
    case microphonePermissionDenied
    case screenRecordingPermissionDenied(String)
    case converterCreationFailed

    var errorDescription: String? {
        switch self {
        case .noDisplayFound:
            return "Nenhuma tela encontrada para captura de áudio do sistema."
        case .microphonePermissionDenied:
            return "Permissão de microfone negada. Ative em Ajustes do Sistema > Privacidade e Segurança > Microfone."
        case .screenRecordingPermissionDenied(let details):
            return "Permissão de Gravação de Tela e Áudio do Sistema necessária. Ative o Transcrita em Ajustes do Sistema > Privacidade e Segurança > Gravação de Tela e Áudio do Sistema e FECHE E ABRA o app novamente (o macOS só aplica a permissão após reabrir). (\(details))"
        case .converterCreationFailed:
            return "Falha ao inicializar conversor de áudio."
        }
    }
}

// MARK: - Voice Activity Segmenter

/// Splits a continuous 16kHz mono stream into speech utterances.
/// - Adaptive noise floor (works for quiet remote voices and noisy rooms)
/// - High-pass filtered energy (ignores thumps / hum / fan rumble)
/// - Pre-roll so the beginning of words is never clipped
/// - Natural pause ends an utterance (turn-taking, questions, interruptions)
/// - Output is gain-normalized so quiet voices are recognizable
final class VoiceActivitySegmenter: @unchecked Sendable {
    private let lock = NSLock()
    private let sampleRate: Int = 16000
    private let frameSize: Int = 800                  // 50 ms
    private let preRollMaxSamples: Int = 6400         // 0.40 s
    private let minSpeechFrames: Int = 4              // >= 200 ms of voiced frames
    private let silenceHangoverFrames: Int = 11       // ~0.55 s of silence ends an utterance
    private let maxUtteranceSamples: Int = 16000 * 14 // 14 s hard cap
    private let overlapSamples: Int = 6400            // 0.40 s overlap on forced split
    private let minAbsThreshold: Float

    private var prevInput: Float = 0
    private var prevOutput: Float = 0
    private var noiseFloor: Float = 0.002

    private var pendingSamples: [Float] = []
    private var preRollBuffer: [Float] = []
    private var activeUtterance: [Float] = []
    private var utteranceStartTime: TimeInterval = 0
    private var isSpeaking = false
    private var silentFrames = 0
    private var voicedFrames = 0

    init(minAbsThreshold: Float = 0.0025) {
        self.minAbsThreshold = minAbsThreshold
    }

    func process(_ newSamples: [Float], currentElapsed: TimeInterval) -> [(samples: [Float], startTime: TimeInterval)] {
        lock.lock()
        defer { lock.unlock() }

        pendingSamples.append(contentsOf: newSamples)
        var ready: [(samples: [Float], startTime: TimeInterval)] = []
        var consumed = 0

        while pendingSamples.count - consumed >= frameSize {
            let frame = Array(pendingSamples[consumed..<(consumed + frameSize)])
            consumed += frameSize

            // Time at the START of this frame (accounting for samples still waiting in the queue)
            let remaining = pendingSamples.count - consumed
            let frameEnd = currentElapsed - TimeInterval(remaining) / TimeInterval(sampleRate)
            let frameStart = max(0, frameEnd - TimeInterval(frameSize) / TimeInterval(sampleRate))

            let energy = voiceBandRMS(frame)

            if !isSpeaking {
                updateNoiseFloor(energy)
                preRollBuffer.append(contentsOf: frame)
                if preRollBuffer.count > preRollMaxSamples {
                    preRollBuffer.removeFirst(preRollBuffer.count - preRollMaxSamples)
                }

                let startThreshold = max(minAbsThreshold, noiseFloor * 3.5)
                if energy >= startThreshold {
                    isSpeaking = true
                    silentFrames = 0
                    voicedFrames = 1
                    let preRollSeconds = TimeInterval(preRollBuffer.count - frameSize) / TimeInterval(sampleRate)
                    utteranceStartTime = max(0, frameStart - max(0, preRollSeconds))
                    activeUtterance = preRollBuffer
                    preRollBuffer.removeAll(keepingCapacity: true)
                }
            } else {
                activeUtterance.append(contentsOf: frame)

                let keepThreshold = max(minAbsThreshold * 0.8, noiseFloor * 2.2)
                if energy >= keepThreshold {
                    silentFrames = 0
                    voicedFrames += 1
                } else {
                    silentFrames += 1
                }

                if silentFrames >= silenceHangoverFrames {
                    if voicedFrames >= minSpeechFrames {
                        ready.append((normalize(trimTrailingSilence(activeUtterance)), utteranceStartTime))
                    }
                    resetUtterance()
                } else if activeUtterance.count >= maxUtteranceSamples {
                    ready.append((normalize(activeUtterance), utteranceStartTime))
                    let tail = Array(activeUtterance.suffix(overlapSamples))
                    let advanced = TimeInterval(activeUtterance.count - tail.count) / TimeInterval(sampleRate)
                    utteranceStartTime += advanced
                    activeUtterance = tail
                    silentFrames = 0
                    voicedFrames = 1
                }
            }
        }

        if consumed > 0 {
            pendingSamples.removeFirst(consumed)
        }
        return ready
    }

    func flush() -> (samples: [Float], startTime: TimeInterval)? {
        lock.lock()
        defer { lock.unlock() }
        defer {
            resetUtterance()
            pendingSamples.removeAll(keepingCapacity: false)
        }
        guard isSpeaking, voicedFrames >= minSpeechFrames else { return nil }
        return (normalize(trimTrailingSilence(activeUtterance)), utteranceStartTime)
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        resetUtterance()
        pendingSamples.removeAll(keepingCapacity: false)
        preRollBuffer.removeAll(keepingCapacity: false)
        noiseFloor = 0.002
        prevInput = 0
        prevOutput = 0
    }

    // MARK: Private

    private func resetUtterance() {
        isSpeaking = false
        silentFrames = 0
        voicedFrames = 0
        activeUtterance.removeAll(keepingCapacity: true)
    }

    private func updateNoiseFloor(_ energy: Float) {
        if energy < noiseFloor {
            noiseFloor = noiseFloor * 0.8 + energy * 0.2
        } else {
            noiseFloor = noiseFloor * 0.995 + energy * 0.005
        }
        noiseFloor = min(0.02, max(0.0003, noiseFloor))
    }

    /// First-order high-pass (~150 Hz at 16 kHz) then RMS.
    private func voiceBandRMS(_ frame: [Float]) -> Float {
        let alpha: Float = 0.94
        var sumSq: Float = 0
        for x in frame {
            let y = alpha * (prevOutput + x - prevInput)
            prevInput = x
            prevOutput = y
            sumSq += y * y
        }
        return sqrt(sumSq / Float(frame.count))
    }

    private func trimTrailingSilence(_ samples: [Float]) -> [Float] {
        // Keep ~0.25s of the trailing silence, drop the rest
        let keep = 4000
        let trailing = silentFrames * frameSize
        let drop = max(0, trailing - keep)
        guard drop > 0, drop < samples.count else { return samples }
        return Array(samples.dropLast(drop))
    }

    /// Brings quiet speech up to a level the recognizer handles well.
    private func normalize(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty else { return samples }
        var sumSq: Float = 0
        for s in samples { sumSq += s * s }
        let rms = sqrt(sumSq / Float(samples.count))
        guard rms > 0.00001 else { return samples }
        let gain = min(max(0.07 / rms, 1.0), 25.0)
        guard gain > 1.05 else { return samples }
        return samples.map { max(-0.99, min(0.99, $0 * gain)) }
    }
}

// MARK: - Thread-safe helpers

final class CaptureClock: @unchecked Sendable {
    private let lock = NSLock()
    private var startDate: Date?
    private var accumulatedPaused: TimeInterval = 0
    private var pauseStart: Date?

    func start() {
        lock.lock(); defer { lock.unlock() }
        startDate = Date()
        accumulatedPaused = 0
        pauseStart = nil
    }

    func pause() {
        lock.lock(); defer { lock.unlock() }
        if pauseStart == nil { pauseStart = Date() }
    }

    func resume() {
        lock.lock(); defer { lock.unlock() }
        if let p = pauseStart {
            accumulatedPaused += Date().timeIntervalSince(p)
        }
        pauseStart = nil
    }

    var isPaused: Bool {
        lock.lock(); defer { lock.unlock() }
        return pauseStart != nil
    }

    var elapsed: TimeInterval {
        lock.lock(); defer { lock.unlock() }
        guard let start = startDate else { return 0 }
        let pausedNow = pauseStart.map { Date().timeIntervalSince($0) } ?? 0
        return max(0, Date().timeIntervalSince(start) - accumulatedPaused - pausedNow)
    }
}

final class LevelThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast

    func shouldFire(interval: TimeInterval = 0.1) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        if now.timeIntervalSince(last) >= interval {
            last = now
            return true
        }
        return false
    }
}

/// Receives raw 16kHz mono samples from any thread, updates level meters and emits speech chunks.
final class AudioPipeline: @unchecked Sendable {
    let source: AudioSourceKind
    private let segmenter = VoiceActivitySegmenter()
    let envelope = EnvelopeHistory()
    private let clock: CaptureClock
    private let throttle = LevelThrottle()
    private let onLevel: @Sendable (Float) -> Void
    private let onChunk: @Sendable (AudioChunk) -> Void

    init(
        source: AudioSourceKind,
        clock: CaptureClock,
        onLevel: @escaping @Sendable (Float) -> Void,
        onChunk: @escaping @Sendable (AudioChunk) -> Void
    ) {
        self.source = source
        self.clock = clock
        self.onLevel = onLevel
        self.onChunk = onChunk
    }

    func reset() {
        segmenter.clear()
        envelope.reset()
    }

    func ingest(_ samples: [Float]) {
        guard !samples.isEmpty, !clock.isPaused else { return }

        if throttle.shouldFire() {
            onLevel(min(1.0, AudioCaptureService.computeRMS(samples) * 10.0))
        }

        let elapsed = clock.elapsed
        envelope.record(samples, endTime: elapsed)
        for item in segmenter.process(samples, currentElapsed: elapsed) {
            onChunk(AudioChunk(source: source, samples: item.samples, timestamp: item.startTime))
        }
    }

    func flush() {
        if let item = segmenter.flush() {
            onChunk(AudioChunk(source: source, samples: item.samples, timestamp: item.startTime))
        }
    }
}

/// Downmixes any microphone buffer to mono and resamples to 16 kHz.
final class MicResampler: @unchecked Sendable {
    private let inputSampleRate: Double
    private let monoInputFormat: AVAudioFormat
    private let targetFormat: AVAudioFormat
    private let converter: AVAudioConverter?

    init?(inputSampleRate: Double) {
        self.inputSampleRate = inputSampleRate
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inputSampleRate, channels: 1, interleaved: false),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false) else {
            return nil
        }
        self.monoInputFormat = mono
        self.targetFormat = target
        if abs(inputSampleRate - 16000) < 1 {
            self.converter = nil
        } else {
            guard let conv = AVAudioConverter(from: mono, to: target) else { return nil }
            self.converter = conv
        }
    }

    func process(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let frames = Int(buffer.frameLength)
        guard frames > 0, let channels = buffer.floatChannelData else { return [] }
        let channelCount = max(1, Int(buffer.format.channelCount))

        var mono = [Float](repeating: 0, count: frames)
        if channelCount == 1 {
            mono = Array(UnsafeBufferPointer(start: channels[0], count: frames))
        } else {
            for c in 0..<channelCount {
                let ptr = channels[c]
                for i in 0..<frames { mono[i] += ptr[i] }
            }
            let inv = 1.0 / Float(channelCount)
            for i in 0..<frames { mono[i] *= inv }
        }

        guard let converter else { return mono }

        guard let inBuf = AVAudioPCMBuffer(pcmFormat: monoInputFormat, frameCapacity: AVAudioFrameCount(frames)) else { return [] }
        inBuf.frameLength = AVAudioFrameCount(frames)
        mono.withUnsafeBufferPointer { src in
            inBuf.floatChannelData![0].update(from: src.baseAddress!, count: frames)
        }

        let ratio = 16000.0 / inputSampleRate
        let outCapacity = AVAudioFrameCount(Double(frames) * ratio) + 64
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else { return [] }

        var error: NSError?
        var consumed = false
        converter.convert(to: outBuf, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return inBuf
        }
        guard error == nil, let out = outBuf.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: out, count: Int(outBuf.frameLength)))
    }
}

// MARK: - Capture service

@MainActor
final class AudioCaptureService: NSObject, ObservableObject {
    @Published var micLevel: Float = 0
    @Published var systemLevel: Float = 0
    @Published var isCapturing: Bool = false

    private var audioEngine: AVAudioEngine?
    private var scStream: SCStream?
    private var scStreamHandler: StreamOutputHandler?

    private let clock = CaptureClock()
    private var micPipeline: AudioPipeline?
    private var systemPipeline: AudioPipeline?

    var onChunkReady: ((AudioChunk) -> Void)?
    var onStreamError: ((String) -> Void)?

    var currentElapsedTime: TimeInterval { clock.elapsed }

    /// True when a microphone utterance is just the speakers' sound leaking into the mic.
    func evaluateMicEcho(_ chunk: AudioChunk) -> EchoDetector.Verdict? {
        guard chunk.source == .microphone, let mic = micPipeline, let system = systemPipeline else { return nil }
        return EchoDetector.evaluate(
            mic: mic.envelope,
            system: system.envelope,
            start: chunk.timestamp,
            duration: Double(chunk.samples.count) / 16000.0
        )
    }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    static func availableMicrophones() -> [AudioDeviceOption] {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        return session.devices.map { AudioDeviceOption(id: $0.uniqueID, name: $0.localizedName) }
    }

    static func availableCaptureSources() async -> AvailableCaptureSources {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            let displays = content.displays.enumerated().map { idx, d in
                CaptureSourceOption(id: String(d.displayID), name: "Tela \(idx + 1) (\(d.width)×\(d.height))")
            }
            let selfBundle = Bundle.main.bundleIdentifier
            var seenBundles = Set<String>()
            let apps = content.applications
                .filter { !$0.applicationName.isEmpty && $0.bundleIdentifier != selfBundle && seenBundles.insert($0.bundleIdentifier).inserted }
                .sorted { $0.applicationName.localizedCaseInsensitiveCompare($1.applicationName) == .orderedAscending }
                .map { CaptureSourceOption(id: $0.bundleIdentifier, name: $0.applicationName) }

            let windows = content.windows
                .filter { w in
                    guard let title = w.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return false }
                    guard w.owningApplication?.bundleIdentifier != selfBundle else { return false }
                    return w.windowLayer == 0
                }
                .map { w in
                    let appName = w.owningApplication?.applicationName ?? "Janela"
                    let title = (w.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return CaptureSourceOption(id: String(w.windowID), name: "\(appName) — \(String(title.prefix(52)))")
                }
            return AvailableCaptureSources(displays: displays, apps: apps, windows: windows)
        } catch {
            return AvailableCaptureSources(displays: [], apps: [], windows: [])
        }
    }

    func start(
        captureMic: Bool,
        captureSystem: Bool,
        microphoneUID: String = "",
        systemTargetMode: SystemAudioTargetMode = .all,
        displayID: String = "",
        appBundleID: String = "",
        windowID: String = ""
    ) async throws {
        clock.start()
        micPipeline = nil
        systemPipeline = nil

        let chunkHandler: @Sendable (AudioChunk) -> Void = { [weak self] chunk in
            Task { @MainActor in
                self?.onChunkReady?(chunk)
            }
        }

        if captureMic {
            let granted = await requestMicrophonePermission()
            if !granted { throw AudioCaptureError.microphonePermissionDenied }

            let pipeline = AudioPipeline(
                source: .microphone,
                clock: clock,
                onLevel: { [weak self] level in
                    Task { @MainActor in self?.micLevel = level }
                },
                onChunk: chunkHandler
            )
            micPipeline = pipeline
            try startMicrophoneCapture(pipeline: pipeline, microphoneUID: microphoneUID)
        }

        if captureSystem {
            let pipeline = AudioPipeline(
                source: .system,
                clock: clock,
                onLevel: { [weak self] level in
                    Task { @MainActor in self?.systemLevel = level }
                },
                onChunk: chunkHandler
            )
            systemPipeline = pipeline
            do {
                try await startSystemAudioCapture(
                    pipeline: pipeline,
                    targetMode: systemTargetMode,
                    displayID: displayID,
                    appBundleID: appBundleID,
                    windowID: windowID
                )
            } catch {
                // Roll back the microphone so we don't leave a half-started session
                audioEngine?.inputNode.removeTap(onBus: 0)
                audioEngine?.stop()
                audioEngine = nil
                throw error
            }
        }

        isCapturing = true
    }

    func pause() {
        guard isCapturing, !clock.isPaused else { return }
        micPipeline?.flush()
        systemPipeline?.flush()
        clock.pause()
        micLevel = 0
        systemLevel = 0
    }

    func resume() {
        guard isCapturing, clock.isPaused else { return }
        micPipeline?.reset()
        systemPipeline?.reset()
        clock.resume()
    }

    func stop() async {
        micPipeline?.flush()
        systemPipeline?.flush()

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil

        if let stream = scStream {
            try? await stream.stopCapture()
        }
        scStream = nil
        scStreamHandler = nil

        isCapturing = false
        micLevel = 0
        systemLevel = 0
    }

    // MARK: Microphone

    private func requestMicrophonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    private func audioDeviceID(forUID uid: String) -> AudioDeviceID? {
        guard !uid.isEmpty else { return nil }
        var cfUID: CFString = uid as CFString
        var deviceID: AudioDeviceID = kAudioObjectUnknown
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafePointer(to: &cfUID) { uidPtr in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                UInt32(MemoryLayout<CFString>.size),
                uidPtr,
                &size,
                &deviceID
            )
        }
        return (status == noErr && deviceID != kAudioObjectUnknown) ? deviceID : nil
    }

    private func startMicrophoneCapture(pipeline: AudioPipeline, microphoneUID: String) throws {
        // NOTE: Voice-processing I/O is intentionally NOT enabled. It makes macOS "duck"
        // (lower the volume of) all other audio, which made remote voices quiet and unrecognizable.
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode

        if var deviceID = audioDeviceID(forUID: microphoneUID), let audioUnit = inputNode.audioUnit {
            AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &deviceID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }

        let inputFormat = inputNode.outputFormat(forBus: 0)

        guard inputFormat.sampleRate > 0, let resampler = MicResampler(inputSampleRate: inputFormat.sampleRate) else {
            throw AudioCaptureError.converterCreationFailed
        }

        inputNode.installTap(
            onBus: 0,
            bufferSize: 4096,
            format: inputFormat,
            block: Self.makeMicTapBlock(resampler: resampler, pipeline: pipeline)
        )

        engine.prepare()
        try engine.start()
        audioEngine = engine
    }

    /// Built in a nonisolated context so the closure is not bound to the main actor (it runs on the audio thread).
    nonisolated private static func makeMicTapBlock(resampler: MicResampler, pipeline: AudioPipeline) -> AVAudioNodeTapBlock {
        return { buffer, _ in
            let samples = resampler.process(buffer)
            pipeline.ingest(samples)
        }
    }

    // MARK: System audio

    private func startSystemAudioCapture(
        pipeline: AudioPipeline,
        targetMode: SystemAudioTargetMode,
        displayID: String,
        appBundleID: String,
        windowID: String
    ) async throws {
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw AudioCaptureError.screenRecordingPermissionDenied(error.localizedDescription)
        }

        guard let fallbackDisplay = content.displays.first else {
            throw AudioCaptureError.noDisplayFound
        }

        let filter: SCContentFilter
        switch targetMode {
        case .all:
            filter = SCContentFilter(display: fallbackDisplay, excludingWindows: [])
        case .display:
            let chosen = content.displays.first(where: { String($0.displayID) == displayID }) ?? fallbackDisplay
            filter = SCContentFilter(display: chosen, excludingWindows: [])
        case .application:
            if let app = content.applications.first(where: { $0.bundleIdentifier == appBundleID }) {
                filter = SCContentFilter(display: fallbackDisplay, including: [app], exceptingWindows: [])
            } else {
                filter = SCContentFilter(display: fallbackDisplay, excludingWindows: [])
            }
        case .window:
            if let win = content.windows.first(where: { String($0.windowID) == windowID }) {
                filter = SCContentFilter(desktopIndependentWindow: win)
            } else {
                filter = SCContentFilter(display: fallbackDisplay, excludingWindows: [])
            }
        }
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let handler = StreamOutputHandler(
            pipeline: pipeline,
            onStop: { [weak self] message in
                Task { @MainActor in self?.onStreamError?(message) }
            }
        )

        let stream = SCStream(filter: filter, configuration: config, delegate: handler)
        try stream.addStreamOutput(handler, type: .audio, sampleHandlerQueue: DispatchQueue(label: "com.transcrita.systemAudio", qos: .userInteractive))
        try stream.addStreamOutput(handler, type: .screen, sampleHandlerQueue: DispatchQueue(label: "com.transcrita.dummyVideo"))

        do {
            try await stream.startCapture()
        } catch {
            throw AudioCaptureError.screenRecordingPermissionDenied(error.localizedDescription)
        }

        scStream = stream
        scStreamHandler = handler
    }

    nonisolated static func computeRMS(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return sqrt(sum / Float(samples.count))
    }
}

// MARK: - ScreenCaptureKit output

private final class StreamOutputHandler: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let pipeline: AudioPipeline
    private let onStop: @Sendable (String) -> Void

    init(pipeline: AudioPipeline, onStop: @escaping @Sendable (String) -> Void) {
        self.pipeline = pipeline
        self.onStop = onStop
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer) else { return }
        guard let samples = Self.extractMono16k(from: sampleBuffer), !samples.isEmpty else { return }
        pipeline.ingest(samples)
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onStop("A captura do áudio do sistema foi interrompida: \(error.localizedDescription)")
    }

    /// Handles planar or interleaved float/int16 audio with any channel count and sample rate.
    private static func extractMono16k(from sampleBuffer: CMSampleBuffer) -> [Float]? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)?.pointee else {
            return nil
        }

        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return nil }

        let channels = max(1, Int(asbd.mChannelsPerFrame))
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let bufferCount = isNonInterleaved ? channels : 1

        let listSize = MemoryLayout<AudioBufferList>.size + (bufferCount - 1) * MemoryLayout<AudioBuffer>.size
        let rawList = UnsafeMutableRawPointer.allocate(byteCount: listSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawList.deallocate() }
        let listPtr = rawList.bindMemory(to: AudioBufferList.self, capacity: 1)

        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: listPtr,
            bufferListSize: listSize,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return nil }

        let buffers = UnsafeMutableAudioBufferListPointer(listPtr)
        var mono = [Float](repeating: 0, count: frames)

        func sample(_ buf: AudioBuffer, index: Int) -> Float {
            guard let data = buf.mData else { return 0 }
            if isFloat {
                return data.assumingMemoryBound(to: Float.self)[index]
            } else {
                return Float(data.assumingMemoryBound(to: Int16.self)[index]) / 32768.0
            }
        }

        if isNonInterleaved {
            for c in 0..<min(channels, buffers.count) {
                let buf = buffers[c]
                for i in 0..<frames { mono[i] += sample(buf, index: i) }
            }
        } else if let buf = buffers.first {
            for i in 0..<frames {
                var s: Float = 0
                for c in 0..<channels { s += sample(buf, index: i * channels + c) }
                mono[i] = s
            }
        }
        let inv = 1.0 / Float(channels)
        for i in 0..<frames { mono[i] *= inv }

        // Resample to 16 kHz with a simple box-average decimation (acts as an anti-alias low-pass).
        let rate = asbd.mSampleRate
        if rate > 16001 {
            let ratio = rate / 16000.0
            let outCount = Int(Double(frames) / ratio)
            guard outCount > 0 else { return nil }
            var out = [Float](repeating: 0, count: outCount)
            for o in 0..<outCount {
                let start = Int(Double(o) * ratio)
                let end = min(frames, max(start + 1, Int(Double(o + 1) * ratio)))
                var acc: Float = 0
                for i in start..<end { acc += mono[i] }
                out[o] = acc / Float(end - start)
            }
            return out
        }
        return mono
    }
}
