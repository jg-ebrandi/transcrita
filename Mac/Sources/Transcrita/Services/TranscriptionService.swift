@preconcurrency import AVFoundation
import Foundation
@preconcurrency import SoundAnalysis
@preconcurrency import Speech

enum TranscriptionError: LocalizedError {
    case speechPermissionDenied
    case recognizerUnavailable
    case whisperNotConfigured
    case whisperFailed(String)

    var errorDescription: String? {
        switch self {
        case .speechPermissionDenied:
            return "Permissão de Reconhecimento de Fala negada. Ative em Ajustes do Sistema > Privacidade e Segurança > Reconhecimento de Fala."
        case .recognizerUnavailable:
            return "Reconhecedor de fala indisponível para o idioma selecionado."
        case .whisperNotConfigured:
            return "Whisper local não está configurado. Instale o whisper-cli e o modelo nas Configurações ou use o Apple Speech."
        case .whisperFailed(let msg):
            return "Erro no Whisper local: \(msg)"
        }
    }
}

/// Simple file logger to help diagnose audio/transcription problems.
enum DebugLog {
    private static let lock = NSLock()
    static let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Transcrita", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("debug.log")
    }()

    static func write(_ message: String) {
        lock.lock(); defer { lock.unlock() }
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: fileURL)
        }
    }
}

/// Uses Apple's on-device sound classifier to tell human speech apart from music, alerts, typing, etc.
private final class SpeechClassificationCollector: NSObject, SNResultsObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var speechScores: [Double] = []
    private var musicScores: [Double] = []

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        let speech = result.classification(forIdentifier: "speech")?.confidence ?? 0
        let music = result.classification(forIdentifier: "music")?.confidence ?? 0
        lock.lock()
        speechScores.append(speech)
        musicScores.append(music)
        lock.unlock()
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {}
    func requestDidComplete(_ request: SNRequest) {}

    var summary: (maxSpeech: Double, maxMusic: Double)? {
        lock.lock(); defer { lock.unlock() }
        guard let s = speechScores.max() else { return nil }
        return (s, musicScores.max() ?? 0)
    }
}

private final class RecognitionState: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    private(set) var latestText = ""

    init(_ continuation: CheckedContinuation<String, Error>) {
        self.continuation = continuation
    }

    func updateText(_ text: String) {
        lock.lock(); latestText = text; lock.unlock()
    }

    func finish(_ result: Result<String, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return latestText
    }
}

final class TranscriptionService: @unchecked Sendable {
    private let whisperQueue = DispatchQueue(label: "com.transcrita.whisper", qos: .userInitiated)
    private let analysisQueue = DispatchQueue(label: "com.transcrita.soundanalysis", qos: .userInitiated)

    func requestSpeechPermissionIfNeeded() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        default:
            return false
        }
    }

    /// Returns "" when the chunk is not human speech or nothing intelligible was said.
    func transcribe(
        chunk: AudioChunk,
        engine: TranscriptionEngineKind,
        language: MeetingLanguage,
        whisperBinaryPath: String,
        whisperModelPath: String
    ) async throws -> String {
        let wavURL = try Self.writeTempWav(samples: chunk.samples, sampleRate: 16000)
        defer { try? FileManager.default.removeItem(at: wavURL) }

        let duration = Double(chunk.samples.count) / 16000.0

        // 1) Only keep human voice (rejects music, notification sounds, typing, etc.)
        let verdict = await classifySpeech(wavURL: wavURL)
        if !verdict.isSpeech {
            DebugLog.write("DESCARTADO (não é voz) [\(chunk.source.rawValue)] \(String(format: "%.1f", duration))s \(verdict.detail)")
            return ""
        }

        // 2) Transcribe
        let rawText: String
        switch engine {
        case .whisperCpp:
            rawText = try await transcribeWithWhisper(
                wavURL: wavURL,
                language: language,
                binaryPath: whisperBinaryPath,
                modelPath: whisperModelPath
            )
        case .appleSpeech:
            rawText = try await transcribeWithAppleSpeech(wavURL: wavURL, language: language)
        }

        let text = Self.cleanTranscript(rawText)
        DebugLog.write("[\(chunk.source.rawValue)] \(String(format: "%.1f", duration))s \(verdict.detail) => \"\(text)\"")
        return text
    }

    // MARK: Speech / non-speech gate

    private func classifySpeech(wavURL: URL) async -> (isSpeech: Bool, detail: String) {
        await withCheckedContinuation { continuation in
            analysisQueue.async {
                do {
                    let analyzer = try SNAudioFileAnalyzer(url: wavURL)
                    let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
                    let collector = SpeechClassificationCollector()
                    try analyzer.add(request, withObserver: collector)
                    analyzer.analyze()

                    guard let summary = collector.summary else {
                        // Too short for the classifier window: let it through.
                        continuation.resume(returning: (true, "speech=n/a"))
                        return
                    }
                    let detail = String(format: "speech=%.2f music=%.2f", summary.maxSpeech, summary.maxMusic)
                    // Lenient: only reject when it clearly does not sound like voice.
                    let isSpeech = summary.maxSpeech >= 0.30
                    continuation.resume(returning: (isSpeech, detail))
                } catch {
                    continuation.resume(returning: (true, "speech=err"))
                }
            }
        }
    }

    // MARK: Whisper

    private func transcribeWithWhisper(
        wavURL: URL,
        language: MeetingLanguage,
        binaryPath: String,
        modelPath: String
    ) async throws -> String {
        guard FileManager.default.isExecutableFile(atPath: binaryPath),
              FileManager.default.fileExists(atPath: modelPath) else {
            throw TranscriptionError.whisperNotConfigured
        }

        return try await withCheckedThrowingContinuation { continuation in
            whisperQueue.async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: binaryPath)
                process.arguments = ["-m", modelPath, "-f", wavURL.path, "-l", language.whisperCode, "-nt", "-np"]

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                    let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()

                    if process.terminationStatus != 0 {
                        let errStr = String(data: errData, encoding: .utf8) ?? "Código \(process.terminationStatus)"
                        continuation.resume(throwing: TranscriptionError.whisperFailed(errStr))
                    } else {
                        continuation.resume(returning: String(data: outData, encoding: .utf8) ?? "")
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: Apple Speech

    private func transcribeWithAppleSpeech(wavURL: URL, language: MeetingLanguage) async throws -> String {
        // Preferred: the modern SpeechAnalyzer (macOS 26+). Far more accurate on long, pause-heavy speech.
        if #available(macOS 26.0, *) {
            do {
                if let text = try await transcribeWithSpeechAnalyzer(wavURL: wavURL, language: language) {
                    return text
                }
            } catch {
                DebugLog.write("SpeechAnalyzer falhou, usando reconhecedor clássico: \(error.localizedDescription)")
            }
        }
        return try await transcribeWithClassicSpeech(wavURL: wavURL, language: language)
    }

    @available(macOS 26.0, *)
    private func transcribeWithSpeechAnalyzer(wavURL: URL, language: MeetingLanguage) async throws -> String? {
        let localeID = language == .english ? "en-US" : "pt-BR"
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeID)) else {
            return nil
        }

        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            DebugLog.write("Baixando modelo de fala (\(localeID))...")
            try await request.downloadAndInstall()
        }

        let file = try AVAudioFile(forReading: wavURL)
        let collector = Task { () -> String in
            var parts: [String] = []
            for try await result in transcriber.results {
                let piece = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty { parts.append(piece) }
            }
            return parts.joined(separator: " ")
        }

        let analyzer: SpeechAnalyzer
        do {
            analyzer = try await SpeechAnalyzer(inputAudioFile: file, modules: [transcriber], finishAfterFile: true)
        } catch {
            collector.cancel()
            throw error
        }
        let text = try await collector.value
        withExtendedLifetime(analyzer) {}
        return text
    }

    /// Downloads the on-device speech model ahead of time so the first utterance isn't delayed.
    func prewarm(language: MeetingLanguage) async {
        guard #available(macOS 26.0, *) else { return }
        let localeID = language == .english ? "en-US" : "pt-BR"
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeID)) else {
            return
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                DebugLog.write("Pré-carregando modelo de fala (\(localeID))...")
                try await request.downloadAndInstall()
            }
            DebugLog.write("Modelo de fala pronto (\(localeID))")
        } catch {
            DebugLog.write("Falha ao preparar modelo de fala: \(error.localizedDescription)")
        }
    }

    private func transcribeWithClassicSpeech(wavURL: URL, language: MeetingLanguage) async throws -> String {
        guard await requestSpeechPermissionIfNeeded() else {
            throw TranscriptionError.speechPermissionDenied
        }

        let localeID = language == .english ? "en-US" : "pt-BR"
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)), recognizer.isAvailable else {
            throw TranscriptionError.recognizerUnavailable
        }

        let request = SFSpeechURLRecognitionRequest(url: wavURL)
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        return try await withCheckedThrowingContinuation { continuation in
            let state = RecognitionState(continuation)

            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result {
                    let first = result.bestTranscription.segments.first?.timestamp ?? -1
                    DebugLog.write("APPLE parcial final=\(result.isFinal) t0=\(first) \"\(result.bestTranscription.formattedString)\"")
                    state.updateText(result.bestTranscription.formattedString)
                    if result.isFinal {
                        state.finish(.success(result.bestTranscription.formattedString))
                        return
                    }
                }
                if let error {
                    let nsError = error as NSError
                    let message = nsError.localizedDescription.lowercased()
                    if !state.text.isEmpty {
                        state.finish(.success(state.text))
                    } else if nsError.code == 1110 || message.contains("no speech") {
                        state.finish(.success(""))
                    } else {
                        state.finish(.failure(error))
                    }
                }
            }

            // Safety net so a stuck recognizer can never block the meeting.
            DispatchQueue.global().asyncAfter(deadline: .now() + 40) {
                task.cancel()
                state.finish(.success(state.text))
                _ = recognizer // keep the recognizer alive until here
            }
        }
    }

    // MARK: Helpers

    static func writeTempWav(samples: [Float], sampleRate: Int) throws -> URL {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcrita_\(UUID().uuidString).wav")

        func le32(_ v: UInt32) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }
        func le16(_ v: UInt16) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }

        let dataSize = UInt32(samples.count * 2)
        var data = Data()
        data.append(contentsOf: Array("RIFF".utf8))
        data.append(contentsOf: le32(36 + dataSize))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        data.append(contentsOf: le32(16))
        data.append(contentsOf: le16(1))
        data.append(contentsOf: le16(1))
        data.append(contentsOf: le32(UInt32(sampleRate)))
        data.append(contentsOf: le32(UInt32(sampleRate) * 2))
        data.append(contentsOf: le16(2))
        data.append(contentsOf: le16(16))
        data.append(contentsOf: Array("data".utf8))
        data.append(contentsOf: le32(dataSize))

        var pcm = [UInt8]()
        pcm.reserveCapacity(samples.count * 2)
        for sample in samples {
            let clamped = max(-1.0, min(1.0, sample))
            let value = Int16(clamped * Float(Int16.max))
            pcm.append(UInt8(truncatingIfNeeded: value))
            pcm.append(UInt8(truncatingIfNeeded: value >> 8))
        }
        data.append(contentsOf: pcm)

        try data.write(to: tempURL, options: .atomic)
        return tempURL
    }

    static func cleanTranscript(_ text: String) -> String {
        var cleaned = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let noiseMarkers = [
            "[BLANK_AUDIO]", "[Música]", "[MÚSICA]", "(música)", "[Silence]", "[SILENCE]",
            "[inaudível]", "[Inaudível]", "[aplausos]", "[risos]", "♪", "♫"
        ]
        for marker in noiseMarkers {
            cleaned = cleaned.replacingOccurrences(of: marker, with: "")
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        if (cleaned.hasPrefix("[") && cleaned.hasSuffix("]")) || (cleaned.hasPrefix("(") && cleaned.hasSuffix(")")) {
            return ""
        }

        // Typical Whisper hallucinations on non-speech audio
        let hallucinations = [
            "legendas pela comunidade amara.org", "legendado por", "obrigado por assistir",
            "inscreva-se no canal", "thanks for watching", "subtitles by"
        ]
        let lower = cleaned.lowercased()
        if hallucinations.contains(where: { lower.contains($0) }) {
            return ""
        }

        cleaned = cleaned.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: "\\s+([,.;:!?])", with: "$1", options: .regularExpression)
        guard cleaned.count >= 2 else { return "" }

        // Acabamento local: inicial maiúscula e pontuação final
        if let first = cleaned.first, first.isLowercase {
            cleaned = first.uppercased() + cleaned.dropFirst()
        }
        if let last = cleaned.last, !".!?…".contains(last) {
            cleaned += "."
        }
        return cleaned
    }
}
