import Foundation

/// Loudness envelope (one value per 50 ms) of an audio stream, indexed by time.
final class EnvelopeHistory: @unchecked Sendable {
    static let frameSize = 800            // 50 ms @ 16 kHz
    static let frameDuration = 0.05

    private let lock = NSLock()
    private var frames: [Int: Float] = [:]
    private var pending: [Float] = []

    /// `endTime` is the stream time (seconds) at the END of `samples`.
    func record(_ samples: [Float], endTime: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        pending.append(contentsOf: samples)

        let total = pending.count
        var consumed = 0
        var maxIndex = Int.min

        while total - consumed >= Self.frameSize {
            var sum: Float = 0
            for i in consumed..<(consumed + Self.frameSize) { sum += pending[i] * pending[i] }
            consumed += Self.frameSize

            let remaining = total - consumed
            let frameEnd = endTime - TimeInterval(remaining) / 16000.0
            let index = Int((frameEnd / Self.frameDuration).rounded())
            frames[index] = sqrt(sum / Float(Self.frameSize))
            maxIndex = max(maxIndex, index)
        }

        if consumed > 0 { pending.removeFirst(consumed) }
        if frames.count > 6000, maxIndex != Int.min {
            let cutoff = maxIndex - 4000
            frames = frames.filter { $0.key >= cutoff }
        }
    }

    func slice(from start: Int, count: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return (0..<count).map { frames[start + $0] ?? 0 }
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        frames.removeAll()
        pending.removeAll()
    }
}

/// Decides whether a microphone utterance is just the computer's own speakers leaking into the mic.
/// Echo has the same loudness "shape" over time as the system audio (just delayed and quieter),
/// while a person really talking has an independent shape.
enum EchoDetector {
    struct Verdict {
        let isEcho: Bool
        let correlation: Float
        let systemActive: Float
    }

    static func evaluate(
        mic: EnvelopeHistory,
        system: EnvelopeHistory,
        start: TimeInterval,
        duration: TimeInterval
    ) -> Verdict {
        let first = Int((start / EnvelopeHistory.frameDuration).rounded())
        let count = Int((duration / EnvelopeHistory.frameDuration).rounded())
        guard count >= 8 else { return Verdict(isEcho: false, correlation: 0, systemActive: 0) }

        let micEnv = mic.slice(from: first, count: count)

        var bestCorrelation: Float = -1
        var bestActive: Float = 0

        // Allow up to ±0.5 s of timing difference between the two capture paths.
        for lag in -10...10 {
            let sysEnv = system.slice(from: first + lag, count: count)
            let active = Float(sysEnv.filter { $0 > 0.004 }.count) / Float(count)
            let corr = pearson(micEnv, sysEnv)
            if corr > bestCorrelation {
                bestCorrelation = corr
                bestActive = active
            }
        }

        let isEcho = bestActive >= 0.5 && bestCorrelation >= 0.5
        return Verdict(isEcho: isEcho, correlation: bestCorrelation, systemActive: bestActive)
    }

    private static func pearson(_ a: [Float], _ b: [Float]) -> Float {
        let n = Float(a.count)
        guard n > 1 else { return 0 }
        let meanA = a.reduce(0, +) / n
        let meanB = b.reduce(0, +) / n
        var cov: Float = 0, varA: Float = 0, varB: Float = 0
        for i in 0..<a.count {
            let da = a[i] - meanA
            let db = b[i] - meanB
            cov += da * db
            varA += da * da
            varB += db * db
        }
        guard varA > 1e-10, varB > 1e-10 else { return 0 }
        return cov / sqrt(varA * varB)
    }
}
