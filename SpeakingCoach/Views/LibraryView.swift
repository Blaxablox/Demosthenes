import SwiftUI
import SwiftData

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Session.createdAt, order: .reverse) private var sessions: [Session]
    @State private var pendingDelete: Session?

    var body: some View {
        NavigationStack {
            Group {
                if sessions.isEmpty {
                    ContentUnavailableView("No speeches yet", systemImage: "mic",
                                           description: Text("Record your first 3–5 minute talk in the Record tab."))
                } else {
                    List {
                        ForEach(sessions) { s in
                            NavigationLink { SessionDetailView(session: s) } label: { SessionRow(session: s) }
                                .swipeActions {
                                    Button("Delete", role: .destructive) { pendingDelete = s }
                                }
                        }
                    }
                }
            }
            .navigationTitle("Speeches")
            .confirmationDialog("Delete this speech?", isPresented: Binding(get: { pendingDelete != nil },
                                                                            set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete video, audio and analysis", role: .destructive) {
                    if let s = pendingDelete { Processor.delete(s, context: context) }
                    pendingDelete = nil
                }
            } message: { Text("This can't be undone.") }
        }
    }
}

struct SessionRow: View {
    let session: Session

    var body: some View {
        HStack(spacing: 12) {
            ScoreBadge(score: session.analysis?.scores.overall)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.displayTitle)
                    .font(.headline).lineLimit(2)
                if !session.title.isEmpty, !session.topic.isEmpty, session.topic != session.title {
                    Text(session.topic).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 10) {
                    Text(session.createdAt, format: .dateTime.day().month().year())
                    Text(formatTime(session.durationSec))
                    if let m = session.metrics {
                        Text("\(String(format: "%.1f", m.fillersPerMinute)) fillers/min")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                if session.isProcessing {
                    Label(session.statusMessage ?? "Processing…", systemImage: "hourglass")
                        .font(.caption).foregroundStyle(Color.coachAccent)
                } else if session.status == .failed || session.status == .needsKey {
                    Label("Needs attention", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct ScoreBadge: View {
    let score: Int?
    var size: CGFloat = 46

    var body: some View {
        ZStack {
            Circle().fill(color.opacity(0.15))
            Circle().trim(from: 0, to: CGFloat(score ?? 0) / 10)
                .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(score.map(String.init) ?? "–")
                .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
        }
        .frame(width: size, height: size)
        .accessibilityLabel(score.map { "Overall score \($0) of 10" } ?? "Not scored")
    }

    private var color: Color {
        guard let s = score else { return .gray }
        return s >= 8 ? .green : s >= 6 ? .blue : s >= 4 ? .orange : .red
    }
}
