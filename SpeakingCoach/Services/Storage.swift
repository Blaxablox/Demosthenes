import Foundation
import AVFoundation
import UIKit
import Security

enum Storage {
    static var root: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Sessions", isDirectory: true)
    }

    static func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    @discardableResult
    static func ensureFolder(for id: UUID) throws -> URL {
        let url = folder(for: id)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func deleteFolder(for id: UUID) {
        try? FileManager.default.removeItem(at: folder(for: id))
    }
}

enum MediaTools {
    static func duration(of url: URL) async -> Double {
        let asset = AVURLAsset(url: url)
        let d = (try? await asset.load(.duration)) ?? .zero
        return d.seconds.isFinite ? d.seconds : 0
    }

    /// Writes the audio track of `video` to an .m4a file (for audio-only playback and transcription).
    static func extractAudio(from video: URL, to output: URL) async throws {
        try? FileManager.default.removeItem(at: output)
        let asset = AVURLAsset(url: video)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw AppError("Could not create audio exporter.")
        }
        exporter.outputURL = output
        exporter.outputFileType = .m4a
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            exporter.exportAsynchronously {
                switch exporter.status {
                case .completed: cont.resume()
                default: cont.resume(throwing: exporter.error ?? AppError("Audio export failed."))
                }
            }
        }
    }

    /// Evenly spaced still frames (JPEG) for the AI to judge posture, eye contact and expression.
    static func frames(from video: URL, count: Int, maxSide: CGFloat = 768) async -> [(time: Double, jpeg: Data)] {
        let asset = AVURLAsset(url: video)
        let total = await duration(of: video)
        guard total > 1 else { return [] }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxSide, height: maxSide)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        var result: [(Double, Data)] = []
        for i in 0..<count {
            let t = total * (Double(i) + 0.5) / Double(count)
            if let cg = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image,
               let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.7) {
                result.append((t, data))
            }
        }
        return result
    }
}

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let s = Int(seconds.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
}

// MARK: - Keychain (stores the Anthropic API key on the device only)

enum Keychain {
    private static let service = "SpeakingCoach"

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ key: String, _ value: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

enum Settings {
    static let apiKeyName = "anthropic_api_key"
    static let modelKey = "whisper_model"
    static let languageKey = "speech_language"
    static let minKey = "timing_min"
    static let maxKey = "timing_max"

    static let defaultWhisperModel = "openai_whisper-small"

    static var whisperModel: String { UserDefaults.standard.string(forKey: modelKey) ?? defaultWhisperModel }
    /// nil = auto-detect
    static var language: String? {
        let v = UserDefaults.standard.string(forKey: languageKey) ?? "en"
        return v == "auto" ? nil : v
    }
    static var apiKey: String? { Keychain.get(apiKeyName) }
}
