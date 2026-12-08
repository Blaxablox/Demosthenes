import SwiftUI
import SwiftData

// MARK: - Status / retry banner

struct StatusBanner: View {
    @Environment(\.modelContext) private var context
    let session: Session

    var body: some View {
        switch session.status {
        case .transcribing, .analyzing, .saved:
            HStack(spacing: 12) {
                ProgressView()
                Text(session.statusMessage ?? "Processing…").font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding().background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        case .needsKey, .failed:
            VStack(alignment: .leading, spacing: 10) {
                Label(session.statusMessage ?? "Something went wrong.", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                Button("Retry") {
                    Processor.process(session, context: context, onlyAnalysis: session.transcript != nil)
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding().background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        case .done:
            EmptyView()
        }
    }
}

// MARK: - Transcript

struct TranscriptSection: View {
    let session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let t = session.transcript, let m = session.metrics {
                MetricsGrid(metrics: m)
                legend
                Text(attributed(t.tokens))
                    .font(.body)
                    .lineSpacing(5)
                    .textSelection(.enabled)
                if !m.fillerBreakdown.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Ah-Counter").font(.headline)
                        ForEach(m.fillerBreakdown.sorted { $0.value > $1.value }, id: \.key) { k, v in
                            HStack { Text("“\(k)”"); Spacer(); Text("\(v)×").monospacedDigit() }
                                .font(.subheadline)
                        }
                    }
                    .padding().background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                }
                Text("Transcribed on your iPhone with Whisper (\(t.model)). Automatic transcripts can miss or mishear some fillers.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                StatusBanner(session: session)
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            LegendDot(color: .filler, label: "um/uh")
            LegendDot(color: .softFiller, label: "filler words")
            LegendDot(color: .repetition, label: "repeat")
            LegendDot(color: .pause, label: "pause")
        }
        .font(.caption)
    }

    private func attributed(_ tokens: [WordToken]) -> AttributedString {
        var out = AttributedString()
        for t in tokens {
            var piece: AttributedString
            switch t.kind {
            case .pause:
                piece = AttributedString(" ⏸ \(String(format: "%.1f", t.duration))s ")
                piece.foregroundColor = .pause
                piece.font = .caption.weight(.semibold)
            case .filler:
                piece = AttributedString(t.text + " ")
                piece.foregroundColor = .filler
                piece.font = .body.weight(.bold)
            case .softFiller:
                piece = AttributedString(t.text + " ")
                piece.foregroundColor = .softFiller
                piece.font = .body.weight(.semibold)
            case .repetition:
                piece = AttributedString(t.text + " ")
                piece.foregroundColor = .repetition
                piece.underlineStyle = .single
            case .sound:
                piece = AttributedString(t.text + " ")
                piece.foregroundColor = .secondary
                piece.font = .body.italic()
            case .word:
                piece = AttributedString(t.text + " ")
            }
            out += piece
        }
        return out
    }
}

struct LegendDot: View {
    let color: Color
    let label: String
    var body: some View {
        HStack(spacing: 4) { Circle().fill(color).frame(width: 8, height: 8); Text(label).foregroundStyle(.secondary) }
    }
}

struct MetricsGrid: View {
    let metrics: SpeechMetrics

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
            tile("\(Int(metrics.wordsPerMinute))", "words / min", hint: "130–160 is conversational")
            tile(String(format: "%.1f", metrics.fillersPerMinute), "fillers / min", hint: "\(metrics.fillerCount) in total")
            tile("\(metrics.pauseCount)", "pauses ≥1.5s", hint: "longest \(String(format: "%.1f", metrics.longestPauseSec))s")
            tile("\(metrics.repetitionCount)", "repeats", hint: "e.g. “I I”")
            tile(String(format: "%.2f", metrics.lexicalDiversity), "vocabulary", hint: "variety, 0–1")
            tile(String(format: "%.0f", metrics.avgSentenceLength), "words / sentence", hint: "\(metrics.wordCount) words")
            if let v = metrics.voice {
                tile(String(format: "%.1f", v.pitchVariationSemitones), "pitch variety", hint: "semitones; <2 monotone")
                tile("\(Int((v.fadingEndingsRatio * 100).rounded()))%", "fading endings", hint: "last word drops")
                tile("\(Int((v.risingEndingsRatio * 100).rounded()))%", "rising endings", hint: "statements that uptalk")
            }
        }
    }

    private func tile(_ value: String, _ label: String, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.bold).monospacedDigit())
            Text(label).font(.caption.weight(.semibold))
            Text(hint).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Analysis

struct AnalysisSection: View {
    let session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if session.status != .done { StatusBanner(session: session) }
            if let a = session.analysis {
                Text(a.overallSummary).font(.body)
                ScoresView(scores: a.scores)

                if let c = a.clarity {
                    card("Clarity: does the point come across?", systemImage: "scope", score: a.scores.clarity) {
                        Text(c.verdict).font(.subheadline)
                        labeled("What a listener takes away", c.takeaway)
                        ForEach(c.unclearPassages, id: \.self) { PassageView(p: $0, tint: .blue) }
                        tips(c.tips)
                    }
                }
                if let e = a.engagement {
                    card("Engagement: does the story hold attention?", systemImage: "sparkles", score: a.scores.engagement) {
                        Text(e.assessment).font(.subheadline)
                        labeled("Opening hook", e.hook)
                        if !e.strongMoments.isEmpty {
                            Text("Strongest moments").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(e.strongMoments, id: \.self) { Label($0, systemImage: "star").font(.subheadline) }
                        }
                        ForEach(e.flatPassages, id: \.self) { PassageView(p: $0, tint: .orange) }
                        tips(e.tips)
                    }
                }
                if let c = a.confidence {
                    card("Confidence: wording, voice and presence", systemImage: "bolt.heart", score: a.scores.confidence) {
                        Text(c.assessment).font(.subheadline)
                        if !c.wording.isEmpty {
                            Text("Wording: say it like you mean it").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(c.wording, id: \.self) { PassageView(p: $0, tint: .green) }
                        }
                        labeled("Voice", c.voice)
                        if let v = session.metrics?.voice { VoiceStrip(voice: v) }
                        tips(c.voiceTips)
                        labeled("Presence", c.presence)
                        tips(c.tips)
                    }
                }

                card("Storyline", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                    labeled("Main message", a.storyline.mainMessage)
                    labeled("What you said", a.storyline.summary)
                    labeled("Structure", a.storyline.assessment)
                }
                card("What went well", systemImage: "hand.thumbsup") {
                    ForEach(a.commendations, id: \.self) { Label($0, systemImage: "checkmark.circle").font(.subheadline) }
                }
                card("To improve", systemImage: "arrow.up.right") {
                    ForEach(Array(a.recommendations.enumerated()), id: \.offset) { i, r in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(i + 1). \(r.title)").font(.subheadline.weight(.semibold))
                            Text(r.advice).font(.subheadline)
                            if !r.example.isEmpty {
                                Text(r.example).font(.subheadline.italic()).foregroundStyle(.secondary)
                                    .padding(.leading, 10)
                                    .overlay(alignment: .leading) { Rectangle().fill(Color.coachAccent).frame(width: 3) }
                            }
                        }
                    }
                }
                if !a.fillerPassages.isEmpty {
                    card("Filler hot spots", systemImage: "waveform.badge.exclamationmark") {
                        ForEach(a.fillerPassages, id: \.self) { PassageView(p: $0, tint: .filler) }
                    }
                }
                if !a.redundancyPassages.isEmpty {
                    card("Redundancy", systemImage: "repeat") {
                        ForEach(a.redundancyPassages, id: \.self) { PassageView(p: $0, tint: .repetition) }
                    }
                }
                card("Grammarian", systemImage: "textformat") {
                    if !a.grammarian.goodPhrases.isEmpty {
                        Text("Strong phrases").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(a.grammarian.goodPhrases, id: \.self) { Text("“\($0)”").font(.subheadline) }
                    }
                    ForEach(a.grammarian.improvements, id: \.self) { PassageView(p: $0, tint: .blue) }
                }
                card("Body language (from video stills)", systemImage: "figure.stand") {
                    Text(a.bodyLanguage).font(.subheadline)
                }
                card("Tomorrow's exercise", systemImage: "target") {
                    Text(a.exerciseForTomorrow).font(.subheadline)
                }
                Text("Evaluation by Claude (\(ClaudeClient.model)).").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func labeled(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).font(.subheadline)
        }
    }

    @ViewBuilder
    private func tips(_ items: [String]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.self) { Label($0, systemImage: "lightbulb").font(.subheadline) }
            }
        }
    }

    private func card<Content: View>(_ title: String, systemImage: String, score: Int? = nil,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: systemImage).font(.headline)
                Spacer()
                if let score {
                    Text("\(score)/10").font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.coachAccent)
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct PassageView: View {
    let p: SpeechAnalysis.Passage
    let tint: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("“\(p.quote)”").font(.subheadline.italic())
            Text(p.issue).font(.footnote).foregroundStyle(.secondary)
            Label(p.suggestion, systemImage: "lightbulb").font(.footnote)
        }
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Rectangle().fill(tint).frame(width: 3) }
    }
}

/// Pitch variety per 20 s window: low bars are monotone stretches.
struct VoiceStrip: View {
    let voice: VoiceMetrics
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Pitch variety over time").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(voice.segments.enumerated()), id: \.offset) { _, s in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(s.pitchVariationSemitones < 2 ? Color.orange : Color.green)
                        .frame(height: max(4, min(s.pitchVariationSemitones, 6) / 6 * 44))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 44, alignment: .bottom)
            HStack {
                Text("0:00"); Spacer()
                Text(formatTime(voice.segments.last?.end ?? 0))
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            Text("Orange = flat (under 2 semitones of variety)").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct ScoresView: View {
    let scores: SpeechAnalysis.Scores

    var body: some View {
        let focus: [(String, Int)] = [("Clarity", scores.clarity)]
            + (scores.engagement.map { [("Engagement", $0)] } ?? [])
            + (scores.confidence.map { [("Confidence", $0)] } ?? [])
        let rows: [(String, Int)] = focus + [("Structure", scores.structure),
                                     ("Conciseness", scores.conciseness), ("Language", scores.language),
                                     ("Opening", scores.opening), ("Closing", scores.closing),
                                     ("Delivery", scores.delivery)]
        VStack(spacing: 8) {
            ForEach(rows, id: \.0) { name, value in
                HStack(spacing: 10) {
                    Text(name).font(.subheadline).frame(width: 96, alignment: .leading)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(.tertiarySystemFill))
                            Capsule().fill(Color.coachAccent)
                                .frame(width: g.size.width * CGFloat(min(max(value, 0), 10)) / 10)
                        }
                    }
                    .frame(height: 10)
                    Text("\(value)").font(.subheadline.monospacedDigit().weight(.semibold)).frame(width: 24, alignment: .trailing)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
