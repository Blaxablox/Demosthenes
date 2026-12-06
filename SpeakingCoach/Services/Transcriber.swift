import Foundation
import WhisperKit
import os

/// On-device speech-to-text with Whisper (WhisperKit / Core ML).
/// Whisper tends to "clean up" disfluencies; a prompt full of fillers nudges it to keep them verbatim.
actor Transcriber {
    static let shared = Transcriber()

    private var pipe: WhisperKit?
    private var loadedModel: String?

    private static let fillerPrompt =
        " Umm, let me think, like, hmm... Okay, uh, here's what I'm, like, thinking. So, um, you know, I mean, er, ah,"

    private func load(model: String, progress: @escaping @Sendable (String) -> Void) async throws -> WhisperKit {
        if let pipe, loadedModel == model { return pipe }
        progress("Downloading speech model (first time only)…")
        let folder = try await WhisperKit.download(variant: model, progressCallback: { p in
            progress("Downloading speech model… \(Int(p.fractionCompleted * 100))%")
        })
        progress("Loading speech model…")
        let config = WhisperKitConfig(model: model, modelFolder: folder.path, verbose: false,
                                      prewarm: true, load: true, download: false)
        let p = try await WhisperKit(config)
        pipe = p
        loadedModel = model
        return p
    }

    func transcribe(audioURL: URL, model: String, language: String?,
                    progress: @escaping @Sendable (String) -> Void) async throws -> Transcript {
        let pipe = try await load(model: model, progress: progress)
        progress("Transcribing (this takes a minute or two)…")

        var promptTokens: [Int]? = nil
        if let tok = pipe.tokenizer {
            promptTokens = tok.encode(text: Self.fillerPrompt)
                .filter { $0 < tok.specialTokens.specialTokenBegin }
        }
        func options(prompt: [Int]?, chunking: ChunkingStrategy?) -> DecodingOptions {
            DecodingOptions(
                task: .transcribe,
                language: language,
                temperature: 0,
                usePrefillPrompt: true,
                detectLanguage: language == nil,
                skipSpecialTokens: true,
                withoutTimestamps: false,
                wordTimestamps: true,
                promptTokens: prompt,
                chunkingStrategy: chunking
            )
        }
        // Try the filler-friendly settings first; fall back if Whisper returns nothing.
        let attempts: [(String, DecodingOptions)] = [
            ("filler prompt + VAD", options(prompt: promptTokens, chunking: .vad)),
            ("filler prompt", options(prompt: promptTokens, chunking: nil)),
            ("plain", options(prompt: nil, chunking: nil)),
        ]
        var raw: [(String, Double, Double)] = []
        var results: [TranscriptionResult] = []
        for (name, opts) in attempts {
            results = try await pipe.transcribe(audioPath: audioURL.path, decodeOptions: opts)
            raw = Self.rawWords(results)
            log.info("Whisper attempt '\(name, privacy: .public)': \(results.count) results, \(raw.count) words")
            if raw.contains(where: { !TranscriptBuilder.normalize($0.0).isEmpty }) { break }
        }
        guard !raw.isEmpty else { throw AppError("No speech was recognised in this recording.") }
        let tokens = TranscriptBuilder.build(raw)
        let plain = TranscriptBuilder.plainText(tokens)
        return Transcript(tokens: tokens, plainText: plain, model: model,
                          language: language ?? results.first?.language)
    }

    private static func rawWords(_ results: [TranscriptionResult]) -> [(String, Double, Double)] {
        var raw: [(String, Double, Double)] = []
        for result in results {
            for seg in result.segments {
                if let words = seg.words, !words.isEmpty {
                    for w in words { raw.append((w.word, Double(w.start), Double(w.end))) }
                } else if !seg.text.trimmingCharacters(in: .whitespaces).isEmpty {
                    raw.append((seg.text, Double(seg.start), Double(seg.end)))
                }
            }
        }
        return raw.sorted { $0.1 < $1.1 }
    }
}

private let log = Logger(subsystem: "SpeakingCoach", category: "transcriber")

/// Turns raw word timings into classified tokens (fillers, repetitions, sounds, pauses).
enum TranscriptBuilder {
    static let hardFillers: Set<String> = ["um", "umm", "ummm", "uh", "uhh", "uhm", "er", "erm", "err",
                                           "ah", "ahh", "eh", "hmm", "hm", "mm", "mmm", "mhm"]
    static let softSingle: Set<String> = ["basically", "literally", "actually", "totally", "honestly"]
    static let softPairs: Set<String> = ["you know", "i mean", "kind of", "sort of", "you see"]

    static func normalize(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: .punctuationCharacters)
    }

    static func build(_ raw: [(String, Double, Double)]) -> [WordToken] {
        // 1. merge bracketed sound fragments like "[", "laughs", "]" and drop whisper markers
        var merged: [(String, Double, Double)] = []
        var buffer: (String, Double, Double)?
        for (text, s, e) in raw {
            let t = text.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if var b = buffer {
                b.0 += t; b.2 = e
                if t.contains("]") || t.contains(")") { merged.append(b); buffer = nil } else { buffer = b }
                continue
            }
            if (t.hasPrefix("[") && !t.contains("]")) || (t.hasPrefix("(") && !t.contains(")")) {
                buffer = (t, s, e); continue
            }
            merged.append((t, s, e))
        }
        if let b = buffer { merged.append(b) }
        merged.removeAll { item in
            let u = item.0.uppercased()
            return u.contains("BLANK_AUDIO") || u.contains("[MUSIC]") || u.hasPrefix("<|")
        }

        // 2. classify
        var out: [WordToken] = []
        var prevEnd: Double?
        var prevWord: String?
        var i = 0
        while i < merged.count {
            let (text, s, e) = merged[i]
            if let pe = prevEnd, s - pe >= SpeechMetrics.pauseThreshold {
                out.append(WordToken(id: out.count, text: "", start: pe, end: s, kind: .pause))
            }
            let n = normalize(text)
            var kind: WordToken.Kind = .word
            var tokenText = text
            var end = e
            var consumed = 1

            if text.hasPrefix("[") || text.hasPrefix("(") || text.hasPrefix("*") {
                kind = .sound
            } else if hardFillers.contains(n) {
                kind = .filler
            } else if i + 1 < merged.count, softPairs.contains(n + " " + normalize(merged[i + 1].0)) {
                kind = .softFiller
                tokenText = text + " " + merged[i + 1].0
                end = merged[i + 1].2
                consumed = 2
            } else if softSingle.contains(n) {
                kind = .softFiller
            } else if ["like", "so", "well", "right", "okay"].contains(n), text.hasSuffix(",") {
                kind = .softFiller // "So, ..." / "..., like, ..." (comma-delimited discourse markers)
            } else if let p = prevWord, p == n, !n.isEmpty {
                kind = .repetition
            }

            out.append(WordToken(id: out.count, text: tokenText, start: s, end: end, kind: kind))
            if kind == .word || kind == .repetition { prevWord = n } else if kind != .sound { prevWord = nil }
            prevEnd = end
            i += consumed
        }
        return out
    }

    static func plainText(_ tokens: [WordToken]) -> String {
        tokens.filter { $0.kind != .pause }.map(\.text).joined(separator: " ")
    }

    /// Transcript annotated for the AI: [m:ss] every ~20 s, fillers in ⟨⟩, pauses as (pause 2.1s).
    static func annotated(_ tokens: [WordToken]) -> String {
        var s = ""
        var nextStamp = 0.0
        for t in tokens {
            if t.start >= nextStamp {
                s += "\n[\(formatTime(t.start))] "
                nextStamp = t.start + 20
            }
            switch t.kind {
            case .pause: s += "(pause \(String(format: "%.1f", t.duration))s) "
            case .filler, .softFiller: s += "⟨\(t.text)⟩ "
            default: s += t.text + " "
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum MetricsCalculator {
    static func compute(transcript: Transcript, duration: Double) -> SpeechMetrics {
        let tokens = transcript.tokens
        let minutes = max(duration / 60, 0.01)
        let spoken = tokens.filter { $0.kind == .word || $0.kind == .repetition }
        let fillers = tokens.filter { $0.kind == .filler || $0.kind == .softFiller }
        let pauses = tokens.filter { $0.kind == .pause }

        var breakdown: [String: Int] = [:]
        for f in fillers { breakdown[TranscriptBuilder.normalize(f.text), default: 0] += 1 }

        // moving-average type/token ratio (window 50) — length-independent vocabulary richness
        let words = spoken.map { TranscriptBuilder.normalize($0.text) }.filter { !$0.isEmpty }
        var mattr = 0.0
        let w = 50
        if words.count >= w {
            var sum = 0.0
            for i in 0...(words.count - w) { sum += Double(Set(words[i..<(i + w)]).count) / Double(w) }
            mattr = sum / Double(words.count - w + 1)
        } else if !words.isEmpty {
            mattr = Double(Set(words).count) / Double(words.count)
        }

        let sentences = transcript.plainText
            .split(whereSeparator: { ".!?".contains($0) })
            .map { $0.split(separator: " ").count }
            .filter { $0 > 0 }
        let avgSentence = sentences.isEmpty ? 0 : Double(sentences.reduce(0, +)) / Double(sentences.count)

        return SpeechMetrics(
            durationSec: duration,
            wordCount: spoken.count,
            wordsPerMinute: Double(spoken.count) / minutes,
            fillerCount: fillers.count,
            hardFillerCount: tokens.filter { $0.kind == .filler }.count,
            fillersPerMinute: Double(fillers.count) / minutes,
            fillerBreakdown: breakdown,
            pauseCount: pauses.count,
            pausesPerMinute: Double(pauses.count) / minutes,
            longestPauseSec: pauses.map(\.duration).max() ?? 0,
            repetitionCount: tokens.filter { $0.kind == .repetition }.count,
            lexicalDiversity: mattr,
            avgSentenceLength: avgSentence
        )
    }
}
