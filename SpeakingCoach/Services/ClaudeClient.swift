import Foundation

/// Calls the Claude Messages API over HTTPS (there is no official Swift SDK).
/// The API key is entered in Settings and kept in the iPhone's Keychain.
enum ClaudeClient {
    static let model = "claude-opus-5-5"
    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    static func analyze(topic: String, transcript: Transcript, metrics: SpeechMetrics,
                        frames: [(time: Double, jpeg: Data)], apiKey: String) async throws -> SpeechAnalysis {
        var content: [[String: Any]] = []
        for f in frames {
            content.append(["type": "text", "text": "Video still at \(formatTime(f.time)):"])
            content.append(["type": "image",
                            "source": ["type": "base64", "media_type": "image/jpeg",
                                       "data": f.jpeg.base64EncodedString()]])
        }
        content.append(["type": "text", "text": userPrompt(topic: topic, transcript: transcript, metrics: metrics,
                                                           hasFrames: !frames.isEmpty)])

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "system": systemPrompt,
            "output_config": [
                "effort": "high",
                "format": ["type": "json_schema", "schema": schema],
            ],
            // If the main model declines, the API retries on a fallback model inside the same call.
            "fallbacks": "default",
            "messages": [["role": "user", "content": content]],
        ]

        var req = URLRequest(url: endpoint, timeoutInterval: 600)
        req.httpMethod = "POST"
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

        guard status == 200 else {
            let msg = ((json["error"] as? [String: Any])?["message"] as? String) ?? "HTTP \(status)"
            switch status {
            case 401: throw AppError("Your Anthropic API key was rejected. Check it in Settings.")
            case 429: throw AppError("Rate limited by the Claude API. Try again in a minute.")
            case 529, 500...599: throw AppError("Claude is busy right now (\(status)). Try again shortly.")
            default: throw AppError("Claude API error: \(msg)")
            }
        }
        if (json["stop_reason"] as? String) == "refusal" {
            throw AppError("Claude declined to analyse this recording.")
        }
        if (json["stop_reason"] as? String) == "max_tokens" {
            throw AppError("The analysis was cut off. Try again.")
        }
        let blocks = json["content"] as? [[String: Any]] ?? []
        guard let text = blocks.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String,
              let textData = text.data(using: .utf8) else {
            throw AppError("Claude returned no analysis.")
        }
        return try JSONDecoder().decode(SpeechAnalysis.self, from: textData)
    }

    // MARK: - Prompts

    private static let systemPrompt = """
    You are an experienced Toastmasters evaluator and speech coach. The speaker records a 3–5 minute \
    impromptu-style talk every day to improve their eloquence. You give an honest, specific, encouraging \
    evaluation in the Toastmasters spirit (commend – recommend – commend), and you also cover the Ah-Counter \
    and Grammarian roles.

    Rules:
    - Quote passages verbatim from the transcript (short quotes, max ~25 words) so the speaker can find them.
    - Fillers are marked ⟨like this⟩ and silences as (pause N s). Deliberate pauses are a strength; only flag \
      pauses that break the flow.
    - Redundancy: repeated ideas, restating the same point, needless qualifiers, padding. Offer a tighter rewrite.
    - Storyline: is there a clear main message, an opening hook, a logical body, transitions, and a memorable close \
      that ties back to the opening?
    - Body language (from the video stills only): posture, eye contact with the camera, facial expression, framing, \
      gestures visible in frame. Be clear it is judged from stills. If no stills are provided, say so.
    - Scores are integers 1–10 (5 = typical club speaker, 8 = very polished, 10 = exceptional). Be calibrated, \
      not generous: they are tracked over time.
    - 3–5 commendations, 3 recommendations (the most impactful first), each recommendation with a concrete \
      example rewritten from their own words.
    - exerciseForTomorrow: one focused drill for the next daily recording.
    - Write in the language the speaker used.
    """

    private static func userPrompt(topic: String, transcript: Transcript, metrics: SpeechMetrics, hasFrames: Bool) -> String {
        let breakdown = metrics.fillerBreakdown.sorted { $0.value > $1.value }
            .map { "\($0.key): \($0.value)" }.joined(separator: ", ")
        return """
        Topic chosen by the speaker: \(topic.isEmpty ? "(not given)" : topic)
        Target length: 3–5 minutes.

        Measured on the device:
        - Duration: \(formatTime(metrics.durationSec))
        - Words: \(metrics.wordCount), pace \(Int(metrics.wordsPerMinute)) words/min (conversational 130–160)
        - Fillers: \(metrics.fillerCount) total (\(String(format: "%.1f", metrics.fillersPerMinute))/min) — \(breakdown.isEmpty ? "none detected" : breakdown)
        - Pauses ≥ \(SpeechMetrics.pauseThreshold)s: \(metrics.pauseCount), longest \(String(format: "%.1f", metrics.longestPauseSec))s
        - Immediate word repetitions: \(metrics.repetitionCount)
        - Vocabulary richness (MATTR): \(String(format: "%.2f", metrics.lexicalDiversity))
        - Average sentence length: \(String(format: "%.1f", metrics.avgSentenceLength)) words
        \(hasFrames ? "The images above are stills from the video, in order." : "No video stills are available.")

        Transcript (automatic, may contain recognition errors):
        \(TranscriptBuilder.annotated(transcript.tokens))
        """
    }

    // MARK: - Output schema (matches SpeechAnalysis)

    private static func obj(_ props: [String: Any]) -> [String: Any] {
        ["type": "object", "properties": props, "required": Array(props.keys), "additionalProperties": false]
    }
    private static let str: [String: Any] = ["type": "string"]
    private static let int: [String: Any] = ["type": "integer"]
    private static func arr(_ items: [String: Any]) -> [String: Any] { ["type": "array", "items": items] }

    private static var schema: [String: Any] {
        let passage = obj(["quote": str, "issue": str, "suggestion": str])
        return obj([
            "overallSummary": str,
            "scores": obj(["structure": int, "clarity": int, "conciseness": int, "language": int,
                           "opening": int, "closing": int, "delivery": int, "overall": int]),
            "storyline": obj(["mainMessage": str, "summary": str, "assessment": str]),
            "commendations": arr(str),
            "recommendations": arr(obj(["title": str, "advice": str, "example": str])),
            "fillerPassages": arr(passage),
            "redundancyPassages": arr(passage),
            "grammarian": obj(["goodPhrases": arr(str), "improvements": arr(passage)]),
            "bodyLanguage": str,
            "exerciseForTomorrow": str,
        ])
    }
}
