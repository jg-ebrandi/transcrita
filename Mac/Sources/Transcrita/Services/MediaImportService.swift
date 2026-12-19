@preconcurrency import AVFoundation
import Foundation

enum MediaImportError: LocalizedError {
    case noAudioTrack
    case readerCreationFailed(String)
    case emptyInput

    var errorDescription: String? {
        switch self {
        case .noAudioTrack:
            return "O arquivo selecionado não possui faixa de áudio."
        case .readerCreationFailed(let detail):
            return "Não foi possível ler o áudio do arquivo: \(detail)"
        case .emptyInput:
            return "Nenhum conteúdo de vídeo ou transcrição foi fornecido."
        }
    }
}

final class MediaImportService: @unchecked Sendable {
    private let transcriptionService = TranscriptionService()

    func transcribeMediaFile(
        url: URL,
        engine: TranscriptionEngineKind,
        language: MeetingLanguage,
        whisperBinaryPath: String,
        whisperModelPath: String,
        identifySpeakers: Bool = false,
        speakerProfiles: [SpeakerProfile] = [],
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> (segments: [TranscriptSegment], duration: TimeInterval) {
        onProgress(0.04, "Preparando motor de transcrição...")
        await transcriptionService.prewarm(language: language)

        onProgress(0.06, "Extraindo áudio e detectando falas...")
        let (chunks, duration) = try await extractSpeechChunksStreaming(from: url) { extractFraction in
            let progress = 0.06 + 0.19 * extractFraction
            onProgress(progress, "Lendo áudio do vídeo (\(Int(extractFraction * 100))%)...")
        }

        guard !chunks.isEmpty else {
            onProgress(1.0, "Nenhuma fala detectada no áudio do vídeo.")
            return ([], duration)
        }

        var segments: [TranscriptSegment] = []
        var failedChunks = 0
        let tracker = SpeakerTracker(profiles: speakerProfiles)

        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let progress = 0.25 + 0.72 * (Double(index) / Double(chunks.count))
            onProgress(progress, "Transcrevendo trecho \(index + 1) de \(chunks.count)...")

            let audioChunk = AudioChunk(source: .video, samples: chunk.samples, timestamp: chunk.startTime)
            do {
                let text = try await transcriptionService.transcribe(
                    chunk: audioChunk,
                    engine: engine,
                    language: language,
                    whisperBinaryPath: whisperBinaryPath,
                    whisperModelPath: whisperModelPath
                )

                if !text.isEmpty {
                    var speaker: String?
                    var voiceprint: [Float]?
                    if identifySpeakers, let emb = VoiceFeatures.embedding(from: chunk.samples) {
                        voiceprint = emb
                        speaker = tracker.assign(emb, sourceKey: "Vídeo")
                    }
                    segments.append(
                        TranscriptSegment(
                            timestamp: chunk.startTime,
                            source: .video,
                            text: text,
                            speaker: speaker,
                            voiceprint: voiceprint
                        )
                    )
                }
            } catch {
                failedChunks += 1
                DebugLog.write("MediaImportService chunk \(index + 1)/\(chunks.count) falhou: \(error.localizedDescription)")
            }
        }

        if failedChunks > 0 {
            DebugLog.write("MediaImportService: \(failedChunks) de \(chunks.count) trechos falharam durante a transcrição.")
        }

        onProgress(1.0, "Transcrição do vídeo concluída.")
        return (segments, duration)
    }

    func parseTranscriptText(_ raw: String) -> [TranscriptSegment] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }

        let lines = normalized.components(separatedBy: "\n")
        var segments: [TranscriptSegment] = []
        var currentTimestamp: TimeInterval = -1
        var currentSpeaker: String? = nil
        var buffer: [String] = []

        func flushBuffer() {
            let joined = buffer.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            buffer.removeAll(keepingCapacity: true)
            guard !joined.isEmpty else {
                currentTimestamp = -1
                currentSpeaker = nil
                return
            }
            segments.append(
                TranscriptSegment(
                    timestamp: currentTimestamp,
                    source: .imported,
                    text: joined,
                    speaker: currentSpeaker
                )
            )
            currentTimestamp = -1
            currentSpeaker = nil
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

            if trimmed == "WEBVTT" || trimmed.hasPrefix("NOTE ") { continue }
            if Int(trimmed) != nil, buffer.isEmpty { continue }

            if trimmed.contains("-->"), let ts = parseCueStartSeconds(trimmed) {
                flushBuffer()
                currentTimestamp = ts
                continue
            }

            // Formato Microsoft Teams / Zoom: "Gabriel Melo   0:03" ou "576072 292608 Nicolas Gonzaga 4:43 texto..."
            if let turn = parseSpeakerTimestampTurn(trimmed) {
                flushBuffer()
                currentTimestamp = turn.timestamp
                currentSpeaker = turn.speaker
                if !turn.remainder.isEmpty {
                    buffer.append(turn.remainder)
                }
                continue
            }

            if trimmed.isEmpty {
                flushBuffer()
            } else {
                var working = trimmed
                let (inlineTs, afterTs) = extractLeadingBracketTimestamp(working)
                if let inlineTs {
                    flushBuffer()
                    currentTimestamp = inlineTs
                    working = afterTs
                }

                // Formato "[Nome]: fala" ou "Nome Sobrenome: fala"
                if let (spk, rest) = extractLeadingSpeakerColon(working) {
                    if inlineTs == nil { flushBuffer() }
                    currentSpeaker = spk
                    working = rest
                }

                if !working.isEmpty {
                    buffer.append(working)
                }
            }
        }
        flushBuffer()
        return segments
    }

    /// Reconhece cabeçalhos de turno como "Gabriel Melo   0:03" ou "576072 292608 Nicolas Gonzaga 4:43 texto".
    private func parseSpeakerTimestampTurn(_ line: String) -> (speaker: String, timestamp: TimeInterval, remainder: String)? {
        let pattern = #"^(?:(?:\d+\s+)+)?([A-Za-zÀ-ÿ][A-Za-zÀ-ÿ\s.\-']{1,60}?)\s+(\d{1,2}:\d{2}(?::\d{2})?)(?:\s+(.*))?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let speakerRange = Range(match.range(at: 1), in: line),
              let tsRange = Range(match.range(at: 2), in: line) else {
            return nil
        }

        let speaker = String(line[speakerRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        // Evita falsos positivos com frases longas ou cabeçalhos de data ("17 de dezembro de 2026, 02:06PM")
        let wordCount = speaker.split(separator: " ").count
        guard !speaker.isEmpty, wordCount <= 6, !speaker.contains(",") else { return nil }
        guard let ts = parseClockString(String(line[tsRange])) else { return nil }

        var remainder = ""
        if match.range(at: 3).location != NSNotFound,
           let remRange = Range(match.range(at: 3), in: line) {
            remainder = String(line[remRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (speaker, ts, remainder)
    }

    /// Reconhece prefixo "[Nome]: texto" ou "Nome Sobrenome: texto" no início da linha.
    private func extractLeadingSpeakerColon(_ line: String) -> (String, String)? {
        if line.hasPrefix("["), let close = line.firstIndex(of: "]") {
            let inside = String(line[line.index(after: line.startIndex)..<close]).trimmingCharacters(in: .whitespaces)
            let after = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            if !inside.isEmpty, !inside.contains(":"), after.hasPrefix(":") {
                let text = String(after.dropFirst()).trimmingCharacters(in: .whitespaces)
                return (inside, text)
            }
        }
        let pattern = #"^([A-ZÀ-Ý][A-Za-zÀ-ÿ\s.\-']{1,40}):\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let nameRange = Range(match.range(at: 1), in: line),
              let textRange = Range(match.range(at: 2), in: line) else {
            return nil
        }
        let name = String(line[nameRange]).trimmingCharacters(in: .whitespaces)
        guard name.split(separator: " ").count <= 5 else { return nil }
        return (name, String(line[textRange]).trimmingCharacters(in: .whitespaces))
    }

    private func extractSpeechChunksStreaming(
        from url: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> ([(samples: [Float], startTime: TimeInterval)], TimeInterval) {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else {
            throw MediaImportError.noAudioTrack
        }

        let cmDuration = try await asset.load(.duration)
        let durationSeconds = max(0, CMTimeGetSeconds(cmDuration))

        // Tier 1: AVAssetReaderAudioMixOutput (melhor suporte a conversão de sample rate / canais em MP4/Teams)
        do {
            return try await runAudioMixReader(
                url: url,
                durationSeconds: durationSeconds,
                onProgress: onProgress
            )
        } catch {
            DebugLog.write("MediaImportService Tier 1 (AudioMixOutput) falhou: \(describeError(error))")
        }

        // Tier 2: AVAssetReaderTrackOutput em PCM nativo + AVAudioConverter para 16kHz mono (tenta todas as faixas)
        for (idx, track) in audioTracks.enumerated() {
            do {
                return try await runNativeTrackReaderWithResampler(
                    url: url,
                    trackIndex: idx,
                    durationSeconds: durationSeconds,
                    onProgress: onProgress
                )
            } catch {
                DebugLog.write("MediaImportService Tier 2 faixa \(idx) (Native+Resampler) falhou: \(describeError(error))")
                _ = track
            }
        }

        // Tier 3: Exportar faixa de áudio via AVAssetExportSession para .m4a temporário e ler com Tier 1
        let tempM4A = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcrita_extract_\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: tempM4A) }

        if let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) {
            exporter.outputURL = tempM4A
            exporter.outputFileType = .m4a
            await exporter.export()
            if exporter.status == .completed, FileManager.default.fileExists(atPath: tempM4A.path) {
                do {
                    return try await runAudioMixReader(
                        url: tempM4A,
                        durationSeconds: durationSeconds,
                        onProgress: onProgress
                    )
                } catch {
                    DebugLog.write("MediaImportService Tier 3 (ExportSession->AudioMix) falhou: \(describeError(error))")
                }
            } else {
                let errDesc = exporter.error.map { describeError($0) } ?? "status=\(exporter.status.rawValue)"
                DebugLog.write("MediaImportService Tier 3 (ExportSession) falhou: \(errDesc)")
            }
        }

        // Tier 4: Fallback via ffmpeg (caso instalado via Homebrew) para codecs não suportados pelo AVFoundation
        if let ffmpegResult = try? await extractWithFFmpegIfAvailable(url: url, durationSeconds: durationSeconds, onProgress: onProgress) {
            return ffmpegResult
        }

        throw MediaImportError.readerCreationFailed(
            "O macOS não conseguiu decodificar o áudio deste vídeo (codec ou contêiner incompatível). Se você já anexou a transcrição em texto/DOCX, desmarque 'Transcrever também o áudio do vídeo'."
        )
    }

    private func describeError(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain) (\(ns.code)): \(ns.localizedDescription) | reason=\(ns.localizedFailureReason ?? "n/a")"
    }

    private func runAudioMixReader(
        url: URL,
        durationSeconds: TimeInterval,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> ([(samples: [Float], startTime: TimeInterval)], TimeInterval) {
        try await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard !audioTracks.isEmpty else {
                throw MediaImportError.noAudioTrack
            }

            let reader: AVAssetReader
            do {
                reader = try AVAssetReader(asset: asset)
            } catch {
                throw MediaImportError.readerCreationFailed(error.localizedDescription)
            }

            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16000.0,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]

            let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: outputSettings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else {
                throw MediaImportError.readerCreationFailed("Não foi possível configurar saída PCM.")
            }
            reader.add(output)

            guard reader.startReading() else {
                let err = reader.error ?? NSError(domain: "MediaImport", code: -1, userInfo: [NSLocalizedDescriptionKey: "Falha ao iniciar leitura."])
                throw err
            }

            let segmenter = VoiceActivitySegmenter(minAbsThreshold: 0.0025)
            var chunks: [(samples: [Float], startTime: TimeInterval)] = []
            var totalSamplesRead: Int64 = 0
            var lastReportedPct = -1

            while reader.status == .reading {
                if Task.isCancelled {
                    reader.cancelReading()
                    throw CancellationError()
                }
                guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
                if let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) {
                    let length = CMBlockBufferGetDataLength(blockBuffer)
                    let floatCount = length / MemoryLayout<Float>.size
                    if floatCount > 0 {
                        var batch = [Float](repeating: 0, count: floatCount)
                        batch.withUnsafeMutableBytes { ptr in
                            if let base = ptr.baseAddress {
                                CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: length, destination: base)
                            }
                        }
                        totalSamplesRead += Int64(floatCount)
                        let elapsed = TimeInterval(totalSamplesRead) / 16000.0
                        chunks.append(contentsOf: segmenter.process(batch, currentElapsed: elapsed))

                        if durationSeconds > 0 {
                            let fraction = min(1.0, elapsed / durationSeconds)
                            let pct = Int(fraction * 100)
                            if pct >= lastReportedPct + 5 {
                                lastReportedPct = pct
                                onProgress(fraction)
                            }
                        }
                    }
                }
                CMSampleBufferInvalidate(sampleBuffer)
            }

            if reader.status == .failed {
                throw reader.error ?? MediaImportError.readerCreationFailed("Erro na leitura do áudio.")
            }

            let trailingSilence = [Float](repeating: 0, count: 16000)
            let finalElapsed = TimeInterval(totalSamplesRead + 16000) / 16000.0
            chunks.append(contentsOf: segmenter.process(trailingSilence, currentElapsed: finalElapsed))
            if let last = segmenter.flush() {
                chunks.append(last)
            }

            onProgress(1.0)
            return (chunks, durationSeconds)
        }.value
    }

    private func extractWithFFmpegIfAvailable(
        url: URL,
        durationSeconds: TimeInterval,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> ([(samples: [Float], startTime: TimeInterval)], TimeInterval)? {
        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
        guard let ffmpegPath = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }

        return try await Task.detached(priority: .userInitiated) { () -> ([(samples: [Float], startTime: TimeInterval)], TimeInterval)? in
            let tempRaw = FileManager.default.temporaryDirectory
                .appendingPathComponent("transcrita_ffmpeg_\(UUID().uuidString).f32")
            defer { try? FileManager.default.removeItem(at: tempRaw) }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: ffmpegPath)
            process.arguments = ["-y", "-i", url.path, "-vn", "-ac", "1", "-ar", "16000", "-f", "f32le", tempRaw.path]
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            try process.run()
            process.waitUntilExit()

            guard process.terminationStatus == 0,
                  let data = try? Data(contentsOf: tempRaw),
                  !data.isEmpty else {
                return nil
            }

            let segmenter = VoiceActivitySegmenter(minAbsThreshold: 0.0025)
            var chunks: [(samples: [Float], startTime: TimeInterval)] = []
            let totalFloats = data.count / MemoryLayout<Float>.size
            let batchSize = 4096
            var offset = 0

            data.withUnsafeBytes { rawPtr in
                let floats = rawPtr.bindMemory(to: Float.self)
                while offset < totalFloats {
                    let end = min(totalFloats, offset + batchSize)
                    let batch = Array(floats[offset..<end])
                    let elapsed = TimeInterval(end) / 16000.0
                    chunks.append(contentsOf: segmenter.process(batch, currentElapsed: elapsed))
                    offset = end
                }
            }

            let trailingSilence = [Float](repeating: 0, count: 16000)
            chunks.append(contentsOf: segmenter.process(trailingSilence, currentElapsed: TimeInterval(totalFloats + 16000) / 16000.0))
            if let last = segmenter.flush() {
                chunks.append(last)
            }
            onProgress(1.0)
            return (chunks, durationSeconds)
        }.value
    }

    private func runNativeTrackReaderWithResampler(
        url: URL,
        trackIndex: Int = 0,
        durationSeconds: TimeInterval,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> ([(samples: [Float], startTime: TimeInterval)], TimeInterval) {
        try await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard trackIndex < audioTracks.count else {
                throw MediaImportError.noAudioTrack
            }
            let track = audioTracks[trackIndex]

            let reader = try AVAssetReader(asset: asset)
            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else {
                throw MediaImportError.readerCreationFailed("Não foi possível configurar saída PCM nativa.")
            }
            reader.add(output)
            guard reader.startReading() else {
                throw reader.error ?? MediaImportError.readerCreationFailed("Falha ao iniciar leitura nativa.")
            }

            let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
            var converter: AVAudioConverter?
            var sourceFormat: AVAudioFormat?

            let segmenter = VoiceActivitySegmenter(minAbsThreshold: 0.0025)
            var chunks: [(samples: [Float], startTime: TimeInterval)] = []
            var totalSamplesOut: Int64 = 0
            var lastReportedPct = -1

            while reader.status == .reading {
                if Task.isCancelled {
                    reader.cancelReading()
                    throw CancellationError()
                }
                guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
                defer { CMSampleBufferInvalidate(sampleBuffer) }

                guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
                      let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
                    continue
                }

                if sourceFormat == nil {
                    sourceFormat = AVAudioFormat(streamDescription: asbd)
                    if let sf = sourceFormat {
                        converter = AVAudioConverter(from: sf, to: targetFormat)
                    }
                }

                guard let sf = sourceFormat, let conv = converter,
                      let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
                    continue
                }

                let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
                guard frameCount > 0, let inBuffer = AVAudioPCMBuffer(pcmFormat: sf, frameCapacity: frameCount) else {
                    continue
                }
                inBuffer.frameLength = frameCount

                let byteLength = CMBlockBufferGetDataLength(blockBuffer)
                if let ptr = inBuffer.audioBufferList.pointee.mBuffers.mData {
                    CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: byteLength, destination: ptr)
                }

                let outCapacity = AVAudioFrameCount(ceil(Double(frameCount) * (16000.0 / sf.sampleRate))) + 16
                guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
                    continue
                }

                var consumed = false
                var convErr: NSError?
                conv.convert(to: outBuffer, error: &convErr) { _, outStatus in
                    if consumed {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    consumed = true
                    outStatus.pointee = .haveData
                    return inBuffer
                }

                if let ch = outBuffer.floatChannelData?[0], outBuffer.frameLength > 0 {
                    let count = Int(outBuffer.frameLength)
                    let batch = Array(UnsafeBufferPointer(start: ch, count: count))
                    totalSamplesOut += Int64(count)
                    let elapsed = TimeInterval(totalSamplesOut) / 16000.0
                    chunks.append(contentsOf: segmenter.process(batch, currentElapsed: elapsed))

                    if durationSeconds > 0 {
                        let fraction = min(1.0, elapsed / durationSeconds)
                        let pct = Int(fraction * 100)
                        if pct >= lastReportedPct + 5 {
                            lastReportedPct = pct
                            onProgress(fraction)
                        }
                    }
                }
            }

            if reader.status == .failed {
                throw reader.error ?? MediaImportError.readerCreationFailed("Erro na leitura nativa do áudio.")
            }

            let trailingSilence = [Float](repeating: 0, count: 16000)
            let finalElapsed = TimeInterval(totalSamplesOut + 16000) / 16000.0
            chunks.append(contentsOf: segmenter.process(trailingSilence, currentElapsed: finalElapsed))
            if let last = segmenter.flush() {
                chunks.append(last)
            }

            onProgress(1.0)
            return (chunks, durationSeconds)
        }.value
    }

    private func parseCueStartSeconds(_ line: String) -> TimeInterval? {
        guard let arrowRange = line.range(of: "-->") else { return nil }
        let startPart = line[..<arrowRange.lowerBound]
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        return parseClockString(startPart)
    }

    private func extractLeadingBracketTimestamp(_ line: String) -> (TimeInterval?, String) {
        guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else {
            return (nil, line)
        }
        let inside = String(line[line.index(after: line.startIndex)..<close])
        if let ts = parseClockString(inside) {
            let rest = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            return (ts, rest)
        }
        return (nil, line)
    }

    private func parseClockString(_ str: String) -> TimeInterval? {
        let parts = str.split(separator: ":").compactMap { Double($0) }
        switch parts.count {
        case 2:
            return parts[0] * 60 + parts[1]
        case 3:
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        default:
            return nil
        }
    }
}

