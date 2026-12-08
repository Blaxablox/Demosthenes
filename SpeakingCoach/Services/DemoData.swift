#if DEBUG
import Foundation
import SwiftData

/// Debug-only sample data for checking screens in the Simulator (which has no camera).
/// Launch arguments: -seedDemo   -startTab <0-3>   -demoDetail <video|audio|transcript|analysis>
enum DemoData {
    static var detailTab: SessionDetailView.Tab?

    @MainActor
    static func applyLaunchArguments(context: ModelContext, existing: [Session], tab: inout Int) {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-seedDemo") && existing.isEmpty { seed(context) }
        if let i = args.firstIndex(of: "-startTab"), i + 1 < args.count, let t = Int(args[i + 1]) { tab = t }
        if let i = args.firstIndex(of: "-demoDetail"), i + 1 < args.count {
            detailTab = SessionDetailView.Tab.allCases.first { $0.rawValue.lowercased() == args[i + 1] }
        }
        if let i = args.firstIndex(of: "-importVideo"), i + 1 < args.count {
            let src = URL(fileURLWithPath: args[i + 1])
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            if (try? FileManager.default.copyItem(at: src, to: tmp)) != nil {
                Task { _ = try? await Processor.saveRecording(tempURL: tmp, title: "Imported test speech", topic: "", context: context) }
            }
        }
    }

    private static let sample = "So, um, today I I want to talk, you know, about habits. Uh, basically it's, like, hard to change what we do every day. But when I started running every morning, uh, everything else changed too. My sleep got better, um, my focus got better, and, you know, my mood got better. So the lesson is simple: start with one small habit, and let it pull the others along."

    @MainActor
    private static func seed(_ context: ModelContext) {
        let words = sample.split(separator: " ").map(String.init)
        let topics = ["A small habit that changed my life", "Why failure is underrated", "The art of listening",
                      "My favourite place on earth", "The power of saying no", "A risk I'm glad I took"]
        for day in 0..<6 {
            var raw: [(String, Double, Double)] = []
            var t = 0.0
            let skipFillers = day >= 3
            for (i, w) in words.enumerated() {
                let n = TranscriptBuilder.normalize(w)
                if skipFillers && i % 2 == 0 && TranscriptBuilder.hardFillers.contains(n) { continue }
                if i == 20 { t += 2.2 }
                raw.append((w, t, t + 0.3)); t += 0.4
            }
            let tokens = TranscriptBuilder.build(raw)
            let transcript = Transcript(tokens: tokens, plainText: TranscriptBuilder.plainText(tokens),
                                        model: "openai_whisper-small", language: "en")
            let duration = 190.0 + Double(day) * 14
            let s = Session(createdAt: Calendar.current.date(byAdding: .day, value: day - 5, to: .now)!,
                            topic: topics[day], durationSec: duration)
            s.transcript = transcript
            var m = MetricsCalculator.compute(transcript: transcript, duration: t)
            m.durationSec = duration
            m.fillersPerMinute = 6.5 - Double(day) * 0.8
            m.wordsPerMinute = 118 + Double(day) * 5
            s.metrics = m
            s.analysis = analysis(score: 5 + day / 2)
            s.status = .done
            context.insert(s)
        }
        try? context.save()
    }

    private static func analysis(score: Int) -> SpeechAnalysis {
        .init(
            overallSummary: "A warm, personal talk with a clear takeaway. The opening loses momentum to fillers, but the running story gives the speech a strong spine.",
            scores: .init(structure: score + 1, clarity: score, conciseness: score - 1, language: score,
                          opening: score - 1, closing: score + 1, delivery: score, overall: score),
            storyline: .init(mainMessage: "Start with one small habit and let it pull the others along.",
                             summary: "You introduce habits, tell how morning runs improved sleep, focus and mood, and close with a simple lesson.",
                             assessment: "Clear problem → story → lesson arc. The opening sentence is a weak hook; open with the running story instead."),
            commendations: ["Concrete personal story (morning runs) makes the point believable.",
                            "Effective rule of three: sleep, focus, mood.",
                            "The closing line ties back to the opening topic."],
            recommendations: [
                .init(title: "Open with the story, not the topic", advice: "Your first ten seconds hold the most fillers. Start with a vivid moment instead of announcing the topic.",
                      example: "“Two years ago, at 6 a.m., I laced up my running shoes for the first time…”"),
                .init(title: "Replace fillers with a pause", advice: "When you feel an ‘uh’ coming, close your mouth and breathe. A one-second pause sounds confident.", example: "“…and that changed everything. [pause] My sleep got better.”"),
                .init(title: "Trim the hedges", advice: "‘Basically’ and ‘like’ soften your message without adding meaning.", example: "“It's hard to change what we do every day.”"),
            ],
            fillerPassages: [.init(quote: "So, um, today I I want to talk, you know, about habits.", issue: "Three fillers and a repetition in the opening line.", suggestion: "Pause, then: “Today I want to talk about habits.”")],
            redundancyPassages: [.init(quote: "my sleep got better, um, my focus got better, and, you know, my mood got better", issue: "The repetition works as a rule of three, but the fillers break the rhythm.", suggestion: "“My sleep, my focus, my mood: all better.”")],
            grammarian: .init(goodPhrases: ["let it pull the others along"],
                              improvements: [.init(quote: "it's, like, hard", issue: "‘like’ as a filler", suggestion: "“it's hard”")]),
            bodyLanguage: "Upright posture and good framing. Eye contact drifts below the lens in the middle stills; place a sticker next to the camera as a target.",
            exerciseForTomorrow: "Record a 3-minute talk where you replace every ‘um’ with a silent pause. Aim for under 3 fillers per minute.")
    }
}
#endif
