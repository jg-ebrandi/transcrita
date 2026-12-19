@preconcurrency import AVFoundation
import Foundation

/// Headless pipeline check: `Transcrita --selftest <audio file> [gain]`
/// Feeds a recording through the SAME segmenter / voice filter / recognizer used during meetings.
enum SelfTest {
    static func run(path: String, gain: Float) async {
        func out(_ s: String) { print(s); fflush(stdout) }

        do {
            let samples = try loadMono16k(path: path, gain: gain)
            out("Áudio carregado: \(String(format: "%.1f", Double(samples.count) / 16000))s, ganho \(gain)")

            let segmenter = VoiceActivitySegmenter()
            var chunks: [(samples: [Float], startTime: TimeInterval)] = []
            let batch = 2048
            var fed = 0
            var padded = samples
            padded.append(contentsOf: [Float](repeating: 0, count: 16000 * 2))

            while fed < padded.count {
                let end = min(padded.count, fed + batch)
                let elapsed = Double(end) / 16000.0
                chunks.append(contentsOf: segmenter.process(Array(padded[fed..<end]), currentElapsed: elapsed))
                fed = end
            }
            if let last = segmenter.flush() { chunks.append(last) }
            out("Segmentos de voz detectados pelo VAD: \(chunks.count)")

            let service = TranscriptionService()
            for (i, chunk) in chunks.enumerated() {
                let audio = AudioChunk(source: .system, samples: chunk.samples, timestamp: chunk.startTime)
                do {
                    let text = try await service.transcribe(
                        chunk: audio,
                        engine: .appleSpeech,
                        language: .portuguese,
                        whisperBinaryPath: "",
                        whisperModelPath: ""
                    )
                    out(String(format: "  #%d @%.1fs (%.1fs) => \"%@\"", i + 1, chunk.startTime, Double(chunk.samples.count) / 16000, text))
                } catch {
                    out("  #\(i + 1) ERRO: \(error.localizedDescription)")
                }
            }
            out("FIM")
        } catch {
            out("Falha no autoteste: \(error.localizedDescription)")
        }
    }

    /// `--echotest <system audio> <echo | other audio file>`
    static func runEcho(systemPath: String, micMode: String) async {
        func out(_ s: String) { print(s); fflush(stdout) }
        do {
            let system = try loadMono16k(path: systemPath, gain: 1.0)
            var mic: [Float]
            if micMode == "echo" {
                // Speakers leaking into the mic: delayed 120 ms, quieter (30%), plus room noise.
                let delay = Int(0.12 * 16000)
                mic = [Float](repeating: 0, count: system.count)
                for i in delay..<system.count { mic[i] = system[i - delay] * 0.3 }
                for i in 0..<mic.count { mic[i] += Float.random(in: -0.003...0.003) }
            } else {
                mic = try loadMono16k(path: micMode, gain: 1.0)
            }

            let micHistory = EnvelopeHistory()
            let sysHistory = EnvelopeHistory()
            let length = min(system.count, mic.count)
            var fed = 0
            while fed < length {
                let end = min(length, fed + 2048)
                let t = Double(end) / 16000.0
                sysHistory.record(Array(system[fed..<end]), endTime: t)
                micHistory.record(Array(mic[fed..<end]), endTime: t)
                fed = end
            }

            let duration = Double(length) / 16000.0 - 1.0
            let verdict = EchoDetector.evaluate(mic: micHistory, system: sysHistory, start: 0.5, duration: duration)
            out(String(format: "modo=%@ => eco=%@ correlação=%.2f sistemaAtivo=%.2f",
                       micMode == "echo" ? "eco simulado" : "outra pessoa falando",
                       verdict.isEcho ? "SIM (descartado)" : "NÃO (mantido)",
                       verdict.correlation, verdict.systemActive))
        } catch {
            out("Falha: \(error.localizedDescription)")
        }
    }

    private static func loadMono16k(path: String, gain: Float) throws -> [Float] {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let inFormat = file.processingFormat
        let frames = AVAudioFrameCount(file.length)
        guard let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: frames) else { return [] }
        try file.read(into: inBuffer)

        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: target) else { return [] }

        let outCapacity = AVAudioFrameCount(Double(frames) * 16000.0 / inFormat.sampleRate) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outCapacity) else { return [] }

        var consumed = false
        var error: NSError?
        converter.convert(to: outBuffer, error: &error) { _, status in
            if consumed { status.pointee = .endOfStream; return nil }
            consumed = true
            status.pointee = .haveData
            return inBuffer
        }
        if let error { throw error }

        guard let ptr = outBuffer.floatChannelData?[0] else { return [] }
        return (0..<Int(outBuffer.frameLength)).map { ptr[$0] * gain }
    }
}
