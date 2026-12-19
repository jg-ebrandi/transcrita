import Accelerate
import Foundation

/// Voz cadastrada (impressão vocal média) para reconhecer uma pessoa entre reuniões.
struct SpeakerProfile: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String
    var centroid: [Float]
    var count: Int
}

/// Extrai uma "impressão vocal" leve (MFCC + tom de voz) totalmente local, sem modelos externos.
enum VoiceFeatures {
    static let dimension = 25          // 12 médias MFCC + 12 desvios MFCC + 1 tom (log2 f0)
    private static let frameLen = 400  // 25 ms @ 16 kHz
    private static let hop = 160       // 10 ms
    private static let nfft = 512
    private static let bins = 256
    private static let nMel = 26
    private static let nCep = 12

    private static let window: [Float] = (0..<400).map { 0.5 - 0.5 * cos(2 * Float.pi * Float($0) / 399) }

    private static let melBank: [[Float]] = {
        func hzToMel(_ f: Float) -> Float { 2595 * log10(1 + f / 700) }
        func melToHz(_ m: Float) -> Float { 700 * (pow(10, m / 2595) - 1) }
        let lowMel = hzToMel(80), highMel = hzToMel(7600)
        let points = (0..<(nMel + 2)).map { i -> Float in
            let mel = lowMel + (highMel - lowMel) * Float(i) / Float(nMel + 1)
            return melToHz(mel) * Float(nfft) / 16000  // posição em "bins"
        }
        var bank: [[Float]] = []
        for m in 0..<nMel {
            let l = points[m], c = points[m + 1], r = points[m + 2]
            var row = [Float](repeating: 0, count: bins)
            for k in 0..<bins {
                let x = Float(k)
                if x > l && x < c { row[k] = (x - l) / (c - l) }
                else if x >= c && x < r { row[k] = (r - x) / (r - c) }
            }
            bank.append(row)
        }
        return bank
    }()

    private static let dct: [[Float]] = (1...nCep).map { k in
        (0..<nMel).map { m in cos(Float.pi * Float(k) * (Float(m) + 0.5) / Float(nMel)) }
    }

    /// Retorna nil quando há pouca voz para uma impressão confiável (< ~0,4 s de fala útil).
    static func embedding(from samples: [Float]) -> [Float]? {
        guard samples.count >= frameLen + hop * 40 else { return nil }
        let frameCount = (samples.count - frameLen) / hop + 1

        // Energia por quadro para ignorar silêncio entre palavras
        var rms = [Float](repeating: 0, count: frameCount)
        samples.withUnsafeBufferPointer { sp in
            for f in 0..<frameCount {
                vDSP_rmsqv(sp.baseAddress! + f * hop, 1, &rms[f], vDSP_Length(frameLen))
            }
        }
        let meanRMS = rms.reduce(0, +) / Float(frameCount)
        let threshold = max(0.003, 0.6 * meanRMS)
        let kept = (0..<frameCount).filter { rms[$0] >= threshold }
        guard kept.count >= 40 else { return nil }

        // Pré-ênfase para MFCC
        var emph = samples
        for i in stride(from: emph.count - 1, to: 0, by: -1) { emph[i] -= 0.97 * emph[i - 1] }

        let log2n = vDSP_Length(9)
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }

        var real = [Float](repeating: 0, count: bins)
        var imag = [Float](repeating: 0, count: bins)
        var buffer = [Float](repeating: 0, count: nfft)
        var power = [Float](repeating: 0, count: bins)

        var sum = [Float](repeating: 0, count: nCep)
        var sumSq = [Float](repeating: 0, count: nCep)
        var logMel = [Float](repeating: 0, count: nMel)

        for f in kept {
            let start = f * hop
            for i in 0..<nfft { buffer[i] = i < frameLen ? emph[start + i] * window[i] : 0 }
            buffer.withUnsafeBufferPointer { bp in
                real.withUnsafeMutableBufferPointer { rp in
                    imag.withUnsafeMutableBufferPointer { ip in
                        var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                        bp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: bins) { cp in
                            vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(bins))
                        }
                        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
                        vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(bins))
                    }
                }
            }
            power[0] = 0
            for m in 0..<nMel {
                var e: Float = 0
                vDSP_dotpr(melBank[m], 1, power, 1, &e, vDSP_Length(bins))
                logMel[m] = log(max(e, 1e-10))
            }
            for k in 0..<nCep {
                var c: Float = 0
                vDSP_dotpr(dct[k], 1, logMel, 1, &c, vDSP_Length(nMel))
                sum[k] += c
                sumSq[k] += c * c
            }
        }

        let n = Float(kept.count)
        var vector = [Float](repeating: 0, count: dimension)
        for k in 0..<nCep {
            let mean = sum[k] / n
            vector[k] = mean
            vector[nCep + k] = sqrt(max(0, sumSq[k] / n - mean * mean))
        }
        vector[24] = medianLog2Pitch(samples: samples, frames: kept, frameCount: frameCount) ?? 0
        return vector
    }

    /// Tom fundamental por autocorrelação normalizada (70–400 Hz), mediana em log2.
    private static func medianLog2Pitch(samples: [Float], frames: [Int], frameCount: Int) -> Float? {
        let minLag = 40, maxLag = 228
        var pitches: [Float] = []
        samples.withUnsafeBufferPointer { sp in
            let base = sp.baseAddress!
            for (idx, f) in frames.enumerated() where idx % 3 == 0 {
                let start = f * hop
                guard start + maxLag + frameLen <= samples.count else { continue }
                var e0: Float = 0
                vDSP_dotpr(base + start, 1, base + start, 1, &e0, vDSP_Length(frameLen))
                guard e0 > 1e-4 else { continue }

                var corr = [Float](repeating: 0, count: maxLag + 1)
                for lag in minLag...maxLag {
                    var r: Float = 0, el: Float = 0
                    vDSP_dotpr(base + start, 1, base + start + lag, 1, &r, vDSP_Length(frameLen))
                    vDSP_dotpr(base + start + lag, 1, base + start + lag, 1, &el, vDSP_Length(frameLen))
                    corr[lag] = el > 1e-9 ? r / sqrt(e0 * el) : 0
                }
                var bestLag = minLag
                for lag in minLag...maxLag where corr[lag] > corr[bestLag] { bestLag = lag }
                guard corr[bestLag] >= 0.5 else { continue }
                // Evita erro de oitava (escolhe o submúltiplo se for quase tão forte)
                let half = bestLag / 2
                if half >= minLag, corr[half] >= 0.9 * corr[bestLag] { bestLag = half }
                pitches.append(log2(16000 / Float(bestLag)))
            }
        }
        guard pitches.count >= 5 else { return nil }
        pitches.sort()
        return pitches[pitches.count / 2]
    }

    /// Distância entre impressões (≈ 1,0 ou menos → provavelmente a mesma pessoa).
    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == dimension, b.count == dimension else { return .infinity }
        var sum: Float = 0, weight: Float = 0
        for i in 0..<12 {
            let d = (a[i] - b[i]) / meanScale
            sum += d * d
            weight += 1
        }
        for i in 12..<24 {
            let d = (a[i] - b[i]) / stdScale
            sum += 0.5 * d * d
            weight += 0.5
        }
        if a[24] > 0, b[24] > 0 {
            let d = (a[24] - b[24]) / pitchScale
            sum += pitchWeight * d * d
            weight += pitchWeight
        }
        return sqrt(sum / weight)
    }

    static let meanScale: Float = 4.0
    static let stdScale: Float = 3.0
    static let pitchScale: Float = 0.12
    static let pitchWeight: Float = 3.0
}

/// Resumo dos falantes de uma reunião (para tela de renomear).
struct SpeakerSummary: Identifiable, Equatable {
    var id: String { label }
    let label: String
    let count: Int
    let sample: String
    let hasVoice: Bool
}

/// Agrupa trechos por voz durante uma reunião e associa a vozes cadastradas.
final class SpeakerTracker {
    struct Cluster {
        var label: String
        var centroid: [Float]
        var count: Int
        var enrolled: Bool
        var sourceKey: String?
    }

    private(set) var clusters: [Cluster] = []
    var threshold: Float
    var crossSourcePenalty: Float = 0.25
    private var participantCounter = 0

    init(profiles: [SpeakerProfile], threshold: Float = 0.9) {
        self.threshold = threshold
        for p in profiles where p.centroid.count == VoiceFeatures.dimension {
            clusters.append(Cluster(label: p.name, centroid: p.centroid, count: min(max(p.count, 1), 8), enrolled: true, sourceKey: nil))
        }
    }

    /// `sourceKey` diferencia canais (ex.: "Você" = microfone, "Sistema").
    func assign(_ embedding: [Float], sourceKey: String, microphoneLabel: String = "Você") -> String {
        var bestIndex: Int?
        var bestDistance = Float.infinity
        for (i, c) in clusters.enumerated() {
            var d = VoiceFeatures.distance(embedding, c.centroid)
            if !c.enrolled, let s = c.sourceKey, s != sourceKey { d += crossSourcePenalty }
            if d < bestDistance { bestDistance = d; bestIndex = i }
        }

        if let i = bestIndex, bestDistance <= threshold {
            let n = Float(min(clusters[i].count, 25))
            for k in 0..<VoiceFeatures.dimension {
                clusters[i].centroid[k] = (clusters[i].centroid[k] * n + embedding[k]) / (n + 1)
            }
            clusters[i].count += 1
            return clusters[i].label
        }

        let label: String
        if sourceKey == microphoneLabel, !clusters.contains(where: { $0.label == microphoneLabel }) {
            label = microphoneLabel
        } else {
            participantCounter += 1
            label = "Participante \(participantCounter)"
        }
        clusters.append(Cluster(label: label, centroid: embedding, count: 1, enrolled: false, sourceKey: sourceKey))
        return label
    }
}
