import SwiftUI
import SwiftData
import AVFoundation

@main
struct SpeakingCoachApp: App {
    init() {
        // Audio-only playback should be audible even with the silent switch on.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: Session.self)
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Query private var sessions: [Session]
    @State private var tab = 0
    @State private var demoDetail: Session?

    var body: some View {
        TabView(selection: $tab) {
            RecordView()
                .tabItem { Label("Record", systemImage: "record.circle") }.tag(0)
            LibraryView()
                .tabItem { Label("Speeches", systemImage: "film.stack") }.tag(1)
            ProgressDashboardView()
                .tabItem { Label("Progress", systemImage: "chart.xyaxis.line") }.tag(2)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }.tag(3)
        }
        .tint(.coachAccent)
        .sheet(item: $demoDetail) { s in
            NavigationStack { SessionDetailView(session: s, initialTab: Self.demoInitialTab) }
        }
        .onAppear {
            #if DEBUG
            DemoData.applyLaunchArguments(context: context, existing: sessions, tab: &tab)
            if let t = DemoData.detailTab {
                _ = t
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    demoDetail = try? context.fetch(FetchDescriptor<Session>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])).first
                }
            }
            #endif
            // Sessions interrupted when the app was closed mid-processing.
            for s in sessions where s.isProcessing {
                s.status = .failed
                s.statusMessage = "Processing was interrupted. Tap Retry."
            }
            try? context.save()
        }
    }
}

extension RootView {
    static var demoInitialTab: SessionDetailView.Tab {
        #if DEBUG
        return DemoData.detailTab ?? .analysis
        #else
        return .analysis
        #endif
    }
}

extension Color {
    static let coachAccent = Color(red: 0.80, green: 0.22, blue: 0.20)   // podium red
    static let filler = Color(red: 0.93, green: 0.33, blue: 0.10)     // um/uh: orange-red
    static let softFiller = Color(red: 0.70, green: 0.55, blue: 0.00) // filler words: mustard
    static let repetition = Color.purple
    static let pause = Color.teal
}
