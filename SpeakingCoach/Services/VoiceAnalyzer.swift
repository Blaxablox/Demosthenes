import AVFoundation
import Accelerate

/// Measures how the voice is used: pitch variety (monotone vs. lively), loudness variety,
/// sentence endings that fade out, and statements that rise in pitch ("uptalk").
/// Runs on the phone; Claude only receives the resulting numbers.
enum VoiceAnalyzer {
    private struct Frame { var time: Double; var db: Float; var pitch: Float? }

    static func analyze(audioURL: URL, tokens: [WordToken]) async -> VoiceMetrics? {
        await Task.detached(priority: .userInitiated) {
            guard let (samples, rate) = load(audioURL) else { return nil }
            let frames = track(samples, rate: rate)
            return summarize(frames, tokens: tokens)
        }.value
    }

    // MARK: - Audio → mono samples at ~16 kHz

    private static func load(_ url: URL) -> ([Float], Double)? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let factor = max(1, Int((format.sampleRate / 16000).rounded()))
        let chunk: AVAudioFrameCount = 65536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
        var out: [Float] = []
        out.reserveCapacity(Int(file.length) / factor + 1)
        while file.framePosition < file.length {
            do { try file.read(into: buffer, frameCount: chunk) } catch { break }
            let n = Int(buffer.frameLength)
            guard n > 0, let ch = buffer.floatChannelData else { break }
            var i = 0
            while i + factor <= n {          // average channels and decimate
                var sum: Float = 0
                for c in 0..<Int(format.channelCount) {
                    for k in 0..<factor { sum += ch[c][i + k] }
                }
                out.append(sum / Float(factor * Int(format.channelCount)))
                i += factor
            }
        }
        return out.isEmpty ? nil : (out, format.sampleRate / Double(factor))
    }

    // MARK: - Frame-by-frame loudness and pitch (autocorrelation)

    private static func track(_ x: [Float], rate: Double) -> [Frame] {
        let size = Int(rate * 0.04), hop = Int(rate * 0.02)
        let minLag = Int(rate / 400), maxLag = Int(rate / 70)   // 70–400 Hz covers speaking voices
        guard x.count > size + maxLag else { return [] }
        var frames: [Frame] = []
        var start = 0
        x.withUnsafeBufferPointer { p in
            while start + size + maxLag < x.count {
                let base = p.baseAddress! + start
                var energy: Float = 0
                vDSP_dotpr(base, 1, base, 1, &energy, vDSP_Length(size))
                let rms = sqrt(energy / Float(size))
                let db = 20 * log10(max(rms, 1e-7))
                var best: Float = 0, bestLag = 0
                for lag in minLag...maxLag {
                    var r: Float = 0, e2: Float = 0
                    vDSP_dotpr(base, 1, base + lag, 1, &r, vDSP_Length(size))
                    vDSP_dotpr(base + lag, 1, base + lag, 1, &e2, vDSP_Length(size))
                    let norm = r / max(sqrt(energy * e2), 1e-9)
                    if norm > best { best = norm; bestLag = lag }
                }
                let pitch: Float? = best > 0.6 && bestLag > 0 ? Float(rate) / Float(bestLag) : nil
                frames.append(Frame(time: Double(start) / rate, db: db, pitch: pitch))
                start += hop
            }
        }
        // Only count pitch where there is actual speech (not background noise).
        let loudest = frames.map(\.db).sorted().dropLast(frames.count / 100).last ?? 0
        let floor = loudest - 30
        return frames.map { f in var f = f; if f.db < floor { f.pitch = nil }; return f }
    }

    // MARK: - Summary

    private static func semitones(_ hz: Float, ref: Float) -> Double { 12 * log2(Double(hz / ref)) }

    private static func stdDev(_ v: [Double]) -> Double {
        guard v.count > 1 else { return 0 }
        let mean = v.reduce(0, +) / Double(v.count)
        return sqrt(v.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(v.count - 1))
    }

    private static func median(_ v: [Float]) -> Float? {
        guard !v.isEmpty else { return nil }
        return v.sorted()[v.count / 2]
    }

    private static func summarize(_ frames: [Frame], tokens: [WordToken]) -> VoiceMetrics? {
        let voiced = frames.filter { $0.pitch != nil }
        guard voiced.count > 50, let med = median(voiced.compactMap(\.pitch)) else { return nil }
        // Ignore octave jumps (tracking errors) beyond ±12 semitones.
        func st(_ fs: [Frame]) -> [Double] {
            fs.compactMap(\.pitch).map { semitones($0, ref: med) }.filter { abs($0) <= 12 }
        }
        let speechDb = voiced.map { Double($0.db) }
        let meanDb = speechDb.reduce(0, +) / Double(speechDb.count)

        // ~20 s windows so the coach can point at monotone or quiet stretches.
        var segments: [VoiceMetrics.Segment] = []
        let total = frames.last?.time ?? 0
        var t = 0.0
        while t < total {
            let w = voiced.filter { $0.time >= t && $0.time < t + 20 }
            if w.count > 20 {
                let db = w.map { Double($0.db) }.reduce(0, +) / Double(w.count)
                segments.append(.init(start: t, end: min(t + 20, total),
                                      pitchVariationSemitones: stdDev(st(w)),
                                      relativeLoudnessDb: db - meanDb))
            }
            t += 20
        }

        // Sentence endings: fading volume, and rising pitch on statements.
        let words = tokens.filter { $0.kind == .word || $0.kind == .repetition }
        var sentences: [[WordToken]] = []
        var current: [WordToken] = []
        for w in words {
            current.append(w)
            if let last = w.text.trimmingCharacters(in: .whitespaces).last, ".!?".contains(last) {
                sentences.append(current); current = []
            }
        }
        var fading = 0, rising = 0, statements = 0, counted = 0
        for s in sentences where s.count >= 4 {
            guard let first = s.first, let last = s.last else { continue }
            let body = voiced.filter { $0.time >= first.start && $0.time < last.start }
            let end = voiced.filter { $0.time >= last.start && $0.time <= last.end }
            guard body.count > 10, !end.isEmpty else { continue }
            counted += 1
            let bodyDb = body.map(\.db).reduce(0, +) / Float(body.count)
            let endDb = end.map(\.db).reduce(0, +) / Float(end.count)
            if bodyDb - endDb >= 6 { fading += 1 }
            if !last.text.hasSuffix("?"), let bp = median(body.compactMap(\.pitch)),
               let ep = median(end.suffix(max(1, end.count / 2)).compactMap(\.pitch)) {
                statements += 1
                let rise = semitones(ep, ref: bp)
                if rise >= 2, rise <= 12 { rising += 1 }
            }
        }

        return VoiceMetrics(
            medianPitchHz: Double(med),
            pitchVariationSemitones: stdDev(st(voiced)),
            loudnessVariationDb: stdDev(speechDb),
            sentenceCount: counted,
            fadingEndingsRatio: counted == 0 ? 0 : Double(fading) / Double(counted),
            risingEndingsRatio: statements == 0 ? 0 : Double(rising) / Double(statements),
            segments: segments)
    }
}
