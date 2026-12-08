import SwiftUI
import SwiftData
import Charts

enum TrackedMetric: String, CaseIterable, Identifiable {
    case overall = "Overall score"
    case fillers = "Fillers per minute"
    case pace = "Words per minute"
    case pauses = "Pauses per minute"
    case vocabulary = "Vocabulary richness"
    case structure = "Structure score"
    case clarity = "Clarity score"
    case engagement = "Engagement score"
    case confidence = "Confidence score"
    case pitchVariety = "Pitch variety (semitones)"
    case conciseness = "Conciseness score"
    case delivery = "Delivery score"
    case duration = "Duration (minutes)"

    var id: String { rawValue }

    var lowerIsBetter: Bool { self == .fillers }

    /// Healthy range shaded on the chart.
    var target: ClosedRange<Double>? {
        switch self {
        case .fillers: return 0...2
        case .pace: return 130...160
        case .duration: return 3...5
        case .overall, .structure, .clarity, .engagement, .confidence, .conciseness, .delivery: return 8...10
        case .pitchVariety: return 3...5
        default: return nil
        }
    }

    func value(_ s: Session) -> Double? {
        let m = s.metrics, a = s.analysis
        switch self {
        case .overall: return a.map { Double($0.scores.overall) }
        case .fillers: return m?.fillersPerMinute
        case .pace: return m?.wordsPerMinute
        case .pauses: return m?.pausesPerMinute
        case .vocabulary: return m?.lexicalDiversity
        case .structure: return a.map { Double($0.scores.structure) }
        case .clarity: return a.map { Double($0.scores.clarity) }
        case .engagement: return a?.scores.engagement.map(Double.init)
        case .confidence: return a?.scores.confidence.map(Double.init)
        case .pitchVariety: return m?.voice?.pitchVariationSemitones
        case .conciseness: return a.map { Double($0.scores.conciseness) }
        case .delivery: return a.map { Double($0.scores.delivery) }
        case .duration: return s.durationSec / 60
        }
    }

    func format(_ v: Double) -> String {
        switch self {
        case .vocabulary: return String(format: "%.2f", v)
        case .fillers, .pauses, .duration, .pitchVariety: return String(format: "%.1f", v)
        default: return String(format: "%.0f", v)
        }
    }
}

struct ProgressDashboardView: View {
    @Query(sort: \Session.createdAt) private var sessions: [Session]
    @State private var metric: TrackedMetric = .fillers

    private var points: [(date: Date, value: Double)] {
        sessions.compactMap { s in metric.value(s).map { (s.createdAt, $0) } }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if sessions.isEmpty {
                    ContentUnavailableView("Your progress shows here", systemImage: "chart.xyaxis.line",
                                           description: Text("Record a speech each day and watch the trends."))
                        .padding(.top, 80)
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        summaryRow
                        Picker("Metric", selection: $metric) {
                            ForEach(TrackedMetric.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.menu)
                        chart
                        trendText
                        recentTable
                    }
                    .padding()
                }
            }
            .navigationTitle("Progress")
        }
    }

    private var streak: Int {
        let cal = Calendar.current
        let days = Set(sessions.map { cal.startOfDay(for: $0.createdAt) })
        var day = cal.startOfDay(for: .now)
        if !days.contains(day) { day = cal.date(byAdding: .day, value: -1, to: day)! }
        var count = 0
        while days.contains(day) {
            count += 1
            day = cal.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }

    private var summaryRow: some View {
        HStack(spacing: 10) {
            stat("\(streak)", streak == 1 ? "day streak" : "days streak", "flame.fill", .orange)
            stat("\(sessions.count)", "speeches", "mic.fill", .coachAccent)
            stat(formatTime(sessions.map(\.durationSec).reduce(0, +)), "spoken", "clock.fill", .blue)
        }
    }

    private func stat(_ value: String, _ label: String, _ icon: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).foregroundStyle(color)
            Text(value).font(.title2.weight(.bold).monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var chart: some View {
        Chart {
            if let t = metric.target {
                RectangleMark(yStart: .value("Low", t.lowerBound), yEnd: .value("High", t.upperBound))
                    .foregroundStyle(Color.green.opacity(0.10))
            }
            ForEach(points, id: \.date) { p in
                LineMark(x: .value("Date", p.date), y: .value(metric.rawValue, p.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Color.coachAccent)
                PointMark(x: .value("Date", p.date), y: .value(metric.rawValue, p.value))
                    .foregroundStyle(Color.coachAccent)
            }
        }
        .chartYAxisLabel(metric.rawValue)
        .frame(height: 260)
        .overlay {
            if points.isEmpty {
                Text("No data yet for this metric").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var trendText: some View {
        let values = points.map(\.value)
        if values.count >= 2 {
            let recent = Array(values.suffix(5))
            let earlier = Array(values.dropLast(recent.count).suffix(5))
            let base = earlier.isEmpty ? values.first! : earlier.reduce(0, +) / Double(earlier.count)
            let now = recent.reduce(0, +) / Double(recent.count)
            let better = metric.lowerIsBetter ? now < base : now > base
            Label {
                Text("Average of your last \(recent.count): \(metric.format(now)) vs \(metric.format(base)) before.")
            } icon: {
                Image(systemName: better ? "arrow.up.right.circle.fill" : "arrow.down.right.circle.fill")
                    .foregroundStyle(better ? .green : .orange)
            }
            .font(.subheadline)
        }
        if let t = metric.target {
            Text("Shaded band: target \(metric.format(t.lowerBound))–\(metric.format(t.upperBound)).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var recentTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent speeches").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Date"); Text("Score"); Text("Fillers/min"); Text("WPM")
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(sessions.suffix(7).reversed()) { s in
                    GridRow {
                        Text(s.createdAt, format: .dateTime.day().month(.abbreviated))
                        Text(s.analysis.map { "\($0.scores.overall)" } ?? "–")
                        Text(s.metrics.map { String(format: "%.1f", $0.fillersPerMinute) } ?? "–")
                        Text(s.metrics.map { "\(Int($0.wordsPerMinute))" } ?? "–")
                    }
                    .font(.subheadline.monospacedDigit())
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
