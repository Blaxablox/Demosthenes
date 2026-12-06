import Foundation
import SwiftData

// MARK: - Transcript

struct WordToken: Codable, Hashable, Identifiable {
    enum Kind: String, Codable {
        case word        // normal spoken word
        case filler      // um, uh, er, ah, hmm ...
        case softFiller  // "you know", "basically", "like," ...
        case repetition  // immediately repeated word ("I I")
        case sound       // [laughs], (sighs) ...
        case pause       // silence of >= Metrics.pauseThreshold seconds
    }
    var id: Int
    var text: String
    var start: Double
    var end: Double
    var kind: Kind

    var duration: Double { end - start }
}

struct Transcript: Codable {
    var tokens: [WordToken]
    var plainText: String
    var model: String
    var language: String?
}

// MARK: - Metrics (computed on the phone, deterministic)

struct SpeechMetrics: Codable {
    static let pauseThreshold: Double = 1.5

    var durationSec: Double
    var wordCount: Int
    var wordsPerMinute: Double
    var fillerCount: Int            // hard + soft
    var hardFillerCount: Int        // um/uh/er...
    var fillersPerMinute: Double
    var fillerBreakdown: [String: Int]
    var pauseCount: Int
    var pausesPerMinute: Double
    var longestPauseSec: Double
    var repetitionCount: Int
    var lexicalDiversity: Double    // moving-average type/token ratio, 0...1
    var avgSentenceLength: Double
}

// MARK: - AI analysis (Claude, structured output)

struct SpeechAnalysis: Codable {
    struct Scores: Codable {
        var structure: Int
        var clarity: Int
        var conciseness: Int
        var language: Int
        var opening: Int
        var closing: Int
        var delivery: Int
        var overall: Int
    }
    struct Storyline: Codable {
        var mainMessage: String
        var summary: String
        var assessment: String
    }
    struct Passage: Codable, Hashable {
        var quote: String
        var issue: String
        var suggestion: String
    }
    struct Recommendation: Codable, Hashable {
        var title: String
        var advice: String
        var example: String
    }
    struct Grammarian: Codable {
        var goodPhrases: [String]
        var improvements: [Passage]
    }

    var overallSummary: String
    var scores: Scores
    var storyline: Storyline
    var commendations: [String]
    var recommendations: [Recommendation]
    var fillerPassages: [Passage]
    var redundancyPassages: [Passage]
    var grammarian: Grammarian
    var bodyLanguage: String
    var exerciseForTomorrow: String
}

// MARK: - Session (persisted with SwiftData; media lives in Documents/Sessions/<id>/)

enum SessionStatus: String, Codable {
    case saved, transcribing, analyzing, done, needsKey, failed
}

@Model
final class Session {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var topic: String
    var durationSec: Double
    var statusRaw: String
    var statusMessage: String?
    var transcriptData: Data?
    var metricsData: Data?
    var analysisData: Data?

    init(id: UUID = UUID(), createdAt: Date = .now, topic: String, durationSec: Double) {
        self.id = id
        self.createdAt = createdAt
        self.topic = topic
        self.durationSec = durationSec
        self.statusRaw = SessionStatus.saved.rawValue
    }

    var status: SessionStatus {
        get { SessionStatus(rawValue: statusRaw) ?? .saved }
        set { statusRaw = newValue.rawValue }
    }

    var transcript: Transcript? {
        get { transcriptData.flatMap { try? JSONDecoder().decode(Transcript.self, from: $0) } }
        set { transcriptData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
    var metrics: SpeechMetrics? {
        get { metricsData.flatMap { try? JSONDecoder().decode(SpeechMetrics.self, from: $0) } }
        set { metricsData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
    var analysis: SpeechAnalysis? {
        get { analysisData.flatMap { try? JSONDecoder().decode(SpeechAnalysis.self, from: $0) } }
        set { analysisData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var isProcessing: Bool { status == .transcribing || status == .analyzing }

    var folder: URL { Storage.folder(for: id) }
    var videoURL: URL { folder.appendingPathComponent("video.mov") }
    var audioURL: URL { folder.appendingPathComponent("audio.m4a") }
}
