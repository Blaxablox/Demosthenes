import Foundation
import SwiftData
import UIKit

/// Runs the pipeline for a session: audio extraction → transcription → metrics → Claude analysis.
@MainActor
enum Processor {
    private static var running: Set<UUID> = []

    /// Saves a freshly recorded movie as a new session and starts processing.
    static func saveRecording(tempURL: URL, title: String = "", topic: String, context: ModelContext) async throws -> Session {
        let id = UUID()
        let folder = try Storage.ensureFolder(for: id)
        let video = folder.appendingPathComponent("video.mov")
        try FileManager.default.moveItem(at: tempURL, to: video)
        let duration = await MediaTools.duration(of: video)
        let session = Session(id: id, title: title, topic: topic, durationSec: duration)
        context.insert(session)
        try? context.save()
        process(session, context: context)
        return session
    }

    static func process(_ session: Session, context: ModelContext, onlyAnalysis: Bool = false) {
        guard !running.contains(session.id) else { return }
        running.insert(session.id)
        let bg = UIApplication.shared.beginBackgroundTask(withName: "process-speech")
        let id = session.id
        let progress: @Sendable (String) -> Void = { msg in
            Task { @MainActor in session.statusMessage = msg }
        }

        Task { @MainActor in
            defer {
                running.remove(id)
                UIApplication.shared.endBackgroundTask(bg)
                try? context.save()
            }
            do {
                // 1. Audio + transcript + metrics
                if !onlyAnalysis || session.transcript == nil {
                    session.status = .transcribing
                    session.statusMessage = "Extracting audio…"
                    if !FileManager.default.fileExists(atPath: session.audioURL.path) {
                        try await MediaTools.extractAudio(from: session.videoURL, to: session.audioURL)
                    }
                    let transcript = try await Transcriber.shared.transcribe(
                        audioURL: session.audioURL, model: Settings.whisperModel,
                        language: Settings.language, progress: progress)
                    session.transcript = transcript
                    session.metrics = MetricsCalculator.compute(transcript: transcript, duration: session.durationSec)
                    try? context.save()
                }
                // Voice measurements (pitch and loudness); also fills them in for older speeches on retry.
                if var m = session.metrics, m.voice == nil, let t = session.transcript {
                    session.statusMessage = "Measuring your voice…"
                    m.voice = await VoiceAnalyzer.analyze(audioURL: session.audioURL, tokens: t.tokens)
                    session.metrics = m
                    try? context.save()
                }

                // 2. AI analysis
                guard let key = Settings.apiKey, !key.isEmpty else {
                    session.status = .needsKey
                    session.statusMessage = "Add your Anthropic API key in Settings to get the AI evaluation."
                    return
                }
                guard let transcript = session.transcript, let metrics = session.metrics else { return }
                if metrics.wordCount < 10 {
                    session.status = .failed
                    session.statusMessage = "Too little speech was detected to evaluate."
                    return
                }
                session.status = .analyzing
                session.statusMessage = "Claude is evaluating your speech…"
                let frames = await MediaTools.frames(from: session.videoURL, count: 6)
                let analysis = try await ClaudeClient.analyze(title: session.title, topic: session.topic, transcript: transcript,
                                                              metrics: metrics, frames: frames, apiKey: key)
                session.analysis = analysis
                session.status = .done
                session.statusMessage = nil
            } catch {
                session.status = .failed
                session.statusMessage = error.localizedDescription
            }
        }
    }

    static func delete(_ session: Session, context: ModelContext) {
        Storage.deleteFolder(for: session.id)
        context.delete(session)
        try? context.save()
    }
}
