import SwiftUI
import WhisperKit

struct SettingsView: View {
    @State private var apiKey = Keychain.get(Settings.apiKeyName) ?? ""
    @State private var keySaved = false
    @AppStorage(Settings.modelKey) private var whisperModel = Settings.defaultWhisperModel
    @AppStorage(Settings.languageKey) private var language = "en"
    @AppStorage(Settings.minKey) private var minMinutes = 3.0
    @AppStorage(Settings.maxKey) private var maxMinutes = 5.0
    @State private var availableModels: [String] = []

    private let languages: [(String, String)] = [("auto", "Detect automatically"), ("en", "English"),
                                                 ("nl", "Dutch"), ("fr", "French"), ("de", "German"),
                                                 ("es", "Spanish"), ("it", "Italian"), ("pt", "Portuguese")]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("sk-ant-…", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(keySaved ? "Saved" : "Save key") {
                        Keychain.set(Settings.apiKeyName, apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
                        keySaved = true
                    }
                    .disabled(apiKey.isEmpty)
                } header: {
                    Text("Claude API key")
                } footer: {
                    Text("Needed for the AI evaluation. Create a key at console.anthropic.com › API keys. It is stored only in this iPhone's Keychain. Each evaluation costs a few cents.")
                }
                .onChange(of: apiKey) { keySaved = false }

                Section {
                    Picker("Language", selection: $language) {
                        ForEach(languages, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    Picker("Speech model", selection: $whisperModel) {
                        ForEach(modelChoices, id: \.self) { Text(label(for: $0)).tag($0) }
                    }
                } header: {
                    Text("Transcription (on device)")
                } footer: {
                    Text("Whisper runs on your iPhone; audio never leaves the device for transcription. The model downloads once (small ≈ 250 MB, large turbo ≈ 600 MB). Larger models catch more filler words but are slower; large models need an iPhone 15 Pro or newer.")
                }

                Section {
                    Stepper("Green light at \(Int(minMinutes)) min", value: $minMinutes, in: 1...10, step: 1)
                    Stepper("Red light at \(Int(maxMinutes)) min", value: $maxMinutes, in: (minMinutes + 1)...15, step: 1)
                } header: {
                    Text("Timing lights")
                } footer: {
                    Text("Like a Toastmasters timer: green at the minimum, yellow halfway, red at the maximum.")
                }

                Section("Your recordings") {
                    Text("Videos and audio are saved on this iPhone and also appear in the Files app under On My iPhone › Speaking Coach.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .task {
                if let models = try? await WhisperKit.fetchAvailableModels() { availableModels = models }
            }
        }
    }

    private var modelChoices: [String] {
        let preferred = ["openai_whisper-base", "openai_whisper-small", "openai_whisper-large-v3-v20240930_turbo_632MB"]
        var list = availableModels.isEmpty ? preferred : availableModels.filter { m in
            !m.contains("distil") && (m.contains("base") || m.contains("small") || m.contains("large-v3"))
        }
        if !list.contains(whisperModel) { list.insert(whisperModel, at: 0) }
        return list
    }

    private func label(for model: String) -> String {
        model.replacingOccurrences(of: "openai_whisper-", with: "")
            + (model == Settings.defaultWhisperModel ? " (recommended)" : "")
    }
}
