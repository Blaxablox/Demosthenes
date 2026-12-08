# Speaking Coach (iPhone)

A daily speaking-practice app: record a 3–5 minute talk, review it, and get a Toastmasters-style evaluation.

| Need | How the app does it |
|---|---|
| 1. Record video + audio | Front camera + mic, with Toastmasters timing lights (green / yellow / red), a topic picker, and pause / resume |
| Title | Give each speech a title when recording or later; if you don't, Claude suggests one |
| 2. Save | Video (`video.mov`) and audio (`audio.m4a`) stored on the iPhone; also visible in Files › On My iPhone › Speaking Coach; share menu per speech |
| 3. Video without audio | **Video** tab plays muted, to focus on body language |
| Video with audio | **Both** tab plays the full recording with sound |
| 4. Audio without video | **Audio** tab: play/pause, ±15 s, 1×/1.25×/1.5× |
| 5. Transcript with fillers | On-device Whisper (WhisperKit), prompted to keep "um/uh"; fillers, filler phrases, repeats, sounds and pauses colour-coded |
| 6. AI analysis | Claude (claude-opus-5-5) reads the annotated transcript, the metrics, voice measurements and 6 video stills. Special focus on **clarity** (does the point come across), **engagement** (is the storyline engaging) and **confidence** (wording, voice, presence), plus scores, storyline, commend/recommend, filler hot spots, redundancy with rewrites, grammarian, body language, tomorrow's exercise |
| 7. Previous recordings | **Speeches** tab: every recording with its video, audio, transcript and analysis |
| 8. Metrics over time | **Progress** tab: streak, charts of fillers/min, words/min, pauses, vocabulary, pitch variety, the AI scores (incl. clarity, engagement, confidence), duration, with target bands |

## Build and install

1. Install **Xcode** from the Mac App Store, open it once, and add the iOS platform when asked.
2. Generate the project with [XcodeGen](https://github.com/yonaskolb/XcodeGen). The project spec (`project.yml`) and the generated `SpeakingCoach.xcodeproj` are kept private and are not in this repository. To build from a fresh clone, create an iOS 18+ app target from the `SpeakingCoach/` sources, add the [WhisperKit](https://github.com/argmaxinc/WhisperKit) Swift package, and use `SpeakingCoach/Info.plist`, which holds the camera and microphone permission texts.
   ```bash
   brew install xcodegen && xcodegen
   ```
3. Open `SpeakingCoach.xcodeproj`. Under *Signing & Capabilities*, pick your Apple ID as the Team. If Xcode says the bundle ID is taken, change it to something unique.
4. Plug in your iPhone, turn on **Developer Mode** (Settings › Privacy & Security), select it as the run target and press Run.
5. On the iPhone, trust the developer profile: Settings › General › VPN & Device Management.
6. In the app's **Settings** tab, paste an Anthropic API key (console.anthropic.com › API keys).

With a free Apple ID the app must be re-installed from Xcode every 7 days; the paid Apple Developer Program ($99/yr) removes that.

## Notes

- The iOS Simulator has no camera, and Whisper returns empty transcripts there (Core ML runs differently on the Simulator). Test recording and transcription on the iPhone itself. For checking screens in the Simulator, Debug builds accept the launch arguments `-seedDemo`, `-startTab <0-3>`, `-demoDetail <video|audio|transcript|analysis>` and `-importVideo <path>`.

- The first transcription downloads the Whisper model (small ≈ 250 MB). Keep the app open while it processes; a 5-minute talk takes about 1–3 minutes on a recent iPhone.
- Voice measurements (pitch variety, loudness variety, fading and rising sentence endings) are computed on the phone from the audio; Claude gets only the numbers, not the sound.
- Whisper still drops some fillers; treat the counts as a trend, not an exact tally.
- The Claude request uses server-side refusal fallbacks (`fallbacks: "default"`), so a rare policy decline is retried on another model automatically.
- Each evaluation sends the transcript and 6 small video stills to the Claude API; the video and audio themselves stay on the phone.
