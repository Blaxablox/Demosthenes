import SwiftUI
import SwiftData

struct RecordView: View {
    @Environment(\.modelContext) private var context
    @StateObject private var recorder = Recorder()
    @State private var title = ""
    @State private var topic = ""
    @State private var savedSession: Session?
    @State private var saveError: String?
    @State private var confirmStopEarly = false
    @AppStorage(Settings.minKey) private var minMinutes = 3.0
    @AppStorage(Settings.maxKey) private var maxMinutes = 5.0

    /// Toastmasters timing lights: green at the minimum, yellow halfway, red at the maximum.
    private var light: Color? {
        let m = recorder.elapsed / 60
        if m >= maxMinutes { return .red }
        if m >= (minMinutes + maxMinutes) / 2 { return .yellow }
        if m >= minMinutes { return .green }
        return nil
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if recorder.authorized == true {
                CameraPreview(session: recorder.session).ignoresSafeArea()
            } else if recorder.authorized == false {
                ContentUnavailableView("Camera and microphone needed",
                                       systemImage: "video.slash",
                                       description: Text("Allow access in Settings › Speaking Coach."))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 12) {
                topBar
                Spacer()
                if let light {
                    Circle().fill(light).frame(width: 18, height: 18)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .accessibilityLabel("Timing light")
                }
                Text(formatTime(recorder.elapsed))
                    .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(radius: 4)
                Text(statusLine)
                    .font(.subheadline).foregroundStyle(.white.opacity(0.85)).shadow(radius: 3)
                controls.padding(.bottom, 24)
            }
            .padding(.horizontal)
        }
        .environment(\.colorScheme, .dark)
        .toolbarBackground(.visible, for: .tabBar)
        .toolbarColorScheme(.dark, for: .tabBar)
        // A thin coloured frame shows the timing light even from a distance.
        .overlay(RoundedRectangle(cornerRadius: 0).stroke(light ?? .clear, lineWidth: 10).ignoresSafeArea())
        .task { await recorder.prepare() }
        .onDisappear { if !recorder.isRecording { recorder.stopPreview() } }
        .onAppear {
            recorder.onFinish = { url in
                let t = topic, ti = title
                Task {
                    do {
                        savedSession = try await Processor.saveRecording(tempURL: url, title: ti, topic: t, context: context)
                        topic = ""
                        title = ""
                    } catch { saveError = error.localizedDescription }
                }
            }
        }
        .sheet(item: $savedSession) { s in
            NavigationStack { SessionDetailView(session: s) }
        }
        .alert("Couldn't save", isPresented: Binding(get: { saveError != nil || recorder.errorMessage != nil },
                                                     set: { if !$0 { saveError = nil; recorder.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(saveError ?? recorder.errorMessage ?? "") }
        .confirmationDialog("Stop before \(Int(minMinutes)) minutes?", isPresented: $confirmStopEarly, titleVisibility: .visible) {
            Button("Stop and save") { recorder.stop() }
            Button("Keep going", role: .cancel) {}
        }
    }

    private var statusLine: String {
        if recorder.isPaused { return "Paused: tap ▶ to continue, ■ to finish" }
        if recorder.isRecording { return "Aim for \(Int(minMinutes))–\(Int(maxMinutes)) minutes" }
        return "Tap to start your daily speech"
    }

    private var topBar: some View {
        VStack(spacing: 8) {
            TextField("Title of your speech", text: $title)
                .font(.headline)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            topicRow
        }
        .padding(.top, 8)
    }

    private var topicRow: some View {
        HStack(spacing: 8) {
            TextField("Today's topic", text: $topic, axis: .vertical)
                .lineLimit(1...2)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .disabled(recorder.isRecording)
            Button {
                topic = Topics.random(excluding: topic)
            } label: {
                Image(systemName: "dice").font(.title3)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            .disabled(recorder.isRecording)
            .accessibilityLabel("Suggest a topic")
        }
    }

    private var controls: some View {
        HStack(spacing: 36) {
            pauseButton.opacity(recorder.isRecording ? 1 : 0)
            recordButton
            Color.clear.frame(width: 56, height: 56) // keeps the record button centred
        }
    }

    private var pauseButton: some View {
        Button {
            recorder.isPaused ? recorder.resume() : recorder.pause()
        } label: {
            Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill")
                .font(.title2).foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(.ultraThinMaterial, in: Circle())
        }
        .disabled(!recorder.isRecording)
        .accessibilityLabel(recorder.isPaused ? "Resume recording" : "Pause recording")
    }

    private var recordButton: some View {
        Button {
            if recorder.isRecording {
                if recorder.elapsed < minMinutes * 60 { confirmStopEarly = true } else { recorder.stop() }
            } else {
                recorder.start()
            }
        } label: {
            ZStack {
                Circle().stroke(.white, lineWidth: 5).frame(width: 82, height: 82)
                RoundedRectangle(cornerRadius: recorder.isRecording ? 8 : 34)
                    .fill(Color.coachAccent)
                    .frame(width: recorder.isRecording ? 34 : 68, height: recorder.isRecording ? 34 : 68)
                    .animation(.spring(duration: 0.25), value: recorder.isRecording)
            }
        }
        .disabled(recorder.authorized != true)
        .accessibilityLabel(recorder.isRecording ? "Stop recording" : "Start recording")
    }
}

enum Topics {
    static let all = [
        "A lesson I learned the hard way", "The best advice I ever ignored", "Why I'd (not) want to live forever",
        "A small habit that changed my life", "What my hometown taught me", "The most overrated invention",
        "If I could master one skill overnight", "A book that changed how I think", "Why failure is underrated",
        "The perfect weekend", "A person who shaped who I am", "What I'd tell my 18-year-old self",
        "Technology I'd happily give up", "The art of listening", "Why everyone should learn to cook",
        "A risk I'm glad I took", "What makes a great leader", "Should work weeks be four days?",
        "My favourite place on earth", "The power of saying no", "An unpopular opinion I hold",
        "What I've learned from my mistakes at work", "How to make a good first impression",
        "The role of luck in success", "Why travel changes you", "A tradition worth keeping",
        "The future of cities", "What courage looks like day to day", "A moment I felt truly proud",
        "Why we procrastinate", "The value of boredom", "How to disagree well", "My ideal job in 10 years",
        "What sport teaches about life", "Is social media making us lonelier?", "A goal I'm working on now",
    ]
    static func random(excluding current: String) -> String {
        all.filter { $0 != current }.randomElement() ?? all[0]
    }
}
