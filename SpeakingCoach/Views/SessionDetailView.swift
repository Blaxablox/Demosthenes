import SwiftUI
import SwiftData
import AVKit

struct SessionDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var session: Session
    @State private var tab: Tab
    @State private var confirmDelete = false

    init(session: Session, initialTab: Tab = .analysis) {
        self.session = session
        _tab = State(initialValue: initialTab)
    }

    enum Tab: String, CaseIterable, Identifiable {
        case video = "Video", audio = "Audio", both = "Both", transcript = "Transcript", analysis = "Analysis"
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                Picker("View", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                switch tab {
                case .video: VideoView(url: session.videoURL, muted: true)
                case .both: VideoView(url: session.videoURL, muted: false)
                case .audio: AudioOnlyView(url: session.audioURL, ready: FileManager.default.fileExists(atPath: session.audioURL.path))
                case .transcript: TranscriptSection(session: session)
                case .analysis: AnalysisSection(session: session)
                }
            }
            .padding()
        }
        .navigationTitle(session.createdAt.formatted(date: .abbreviated, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ShareLink(item: session.videoURL) { Label("Share video", systemImage: "film") }
                    if FileManager.default.fileExists(atPath: session.audioURL.path) {
                        ShareLink(item: session.audioURL) { Label("Share audio", systemImage: "waveform") }
                    }
                    if let t = session.transcript {
                        ShareLink(item: t.plainText) { Label("Share transcript", systemImage: "doc.text") }
                    }
                    Divider()
                    Button("Re-transcribe and analyse", systemImage: "arrow.clockwise") {
                        session.transcriptData = nil
                        Processor.process(session, context: context)
                    }
                    .disabled(session.isProcessing)
                    Button("Delete speech", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .confirmationDialog("Delete this speech?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete video, audio and analysis", role: .destructive) {
                Processor.delete(session, context: context)
                dismiss()
            }
        } message: { Text("This can't be undone.") }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            ScoreBadge(score: session.analysis?.scores.overall, size: 58)
            VStack(alignment: .leading, spacing: 4) {
                TextField(session.analysis?.suggestedTitle ?? "Title", text: $session.title, axis: .vertical)
                    .font(.title3.weight(.semibold))
                if !session.topic.isEmpty {
                    TextField("Topic", text: $session.topic, axis: .vertical)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if session.title.isEmpty, let suggestion = session.analysis?.suggestedTitle {
                    Button("Use suggested title", systemImage: "wand.and.stars") { session.title = suggestion }
                        .font(.caption).buttonStyle(.bordered).controlSize(.small)
                }
                Text("\(formatTime(session.durationSec)) · \(timingVerdict)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var timingVerdict: String {
        let m = session.durationSec / 60
        if m < 3 { return "under time" }
        if m > 5.5 { return "over time" }
        return "within 3–5 min"
    }
}

// MARK: - Players

/// Plays the recording muted (body language only) or with sound (what the audience gets).
struct VideoView: View {
    let url: URL
    let muted: Bool
    @State private var player: AVPlayer?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VideoPlayer(player: player)
                .aspectRatio(9 / 16, contentMode: .fit)
                .frame(maxHeight: 520)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: .infinity)
            Label(muted ? "Sound is off so you can focus on posture, gestures, eye contact and facial expression."
                        : "Video with sound: the full experience your audience gets.",
                  systemImage: muted ? "speaker.slash" : "speaker.wave.2")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .id(muted) // a fresh player when switching between the muted and sound tabs
        .onAppear {
            let p = AVPlayer(url: url)
            p.isMuted = muted
            player = p
        }
        .onDisappear { player?.pause() }
    }
}

final class AudioPlayerModel: ObservableObject {
    let player: AVPlayer
    @Published var current: Double = 0
    @Published var duration: Double = 0
    @Published var isPlaying = false
    @Published var rate: Float = 1
    private var observer: Any?

    init(url: URL) {
        player = AVPlayer(url: url)
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                                                  queue: .main) { [weak self] t in
            guard let self else { return }
            self.current = t.seconds
            if let d = self.player.currentItem?.duration.seconds, d.isFinite { self.duration = d }
            self.isPlaying = self.player.timeControlStatus == .playing
        }
    }
    deinit { if let observer { player.removeTimeObserver(observer) } }

    func toggle() {
        if player.timeControlStatus == .playing { player.pause() }
        else {
            if duration > 0, current >= duration - 0.3 { seek(0) }
            player.playImmediately(atRate: rate)
        }
    }
    func seek(_ s: Double) { player.seek(to: CMTime(seconds: s, preferredTimescale: 600)) }
    func skip(_ d: Double) { seek(max(0, min(duration, current + d))) }
    func setRate(_ r: Float) { rate = r; if player.timeControlStatus == .playing { player.rate = r } }
}

struct AudioOnlyView: View {
    let url: URL
    let ready: Bool

    var body: some View {
        if ready { AudioPlayerControls(model: AudioPlayerModel(url: url)) }
        else {
            ContentUnavailableView("Audio is being prepared", systemImage: "waveform",
                                   description: Text("It appears here once processing starts."))
        }
    }
}

struct AudioPlayerControls: View {
    @StateObject var model: AudioPlayerModel

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "waveform")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(Color.coachAccent)
                .symbolEffect(.variableColor.iterative, isActive: model.isPlaying)
                .frame(height: 110)
            Text("Listen without the picture: notice your pace, tone, pauses and fillers.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Slider(value: Binding(get: { model.current }, set: { model.seek($0) }),
                   in: 0...max(model.duration, 1))
            HStack {
                Text(formatTime(model.current)); Spacer(); Text(formatTime(model.duration))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 36) {
                Button { model.skip(-15) } label: { Image(systemName: "gobackward.15").font(.title) }
                Button { model.toggle() } label: {
                    Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 60))
                }
                Button { model.skip(15) } label: { Image(systemName: "goforward.15").font(.title) }
            }
            Picker("Speed", selection: Binding(get: { model.rate }, set: { model.setRate($0) })) {
                Text("1×").tag(Float(1)); Text("1.25×").tag(Float(1.25)); Text("1.5×").tag(Float(1.5))
            }
            .pickerStyle(.segmented).frame(maxWidth: 240)
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .onDisappear { model.player.pause() }
    }
}
