import AVFoundation
import SwiftUI

/// Front-camera + microphone recorder writing a QuickTime movie.
final class Recorder: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "speakingcoach.recorder")
    private var configured = false
    private var timer: Timer?
    private var segmentStart: Date?        // start of the current un-paused stretch
    private var accumulated: TimeInterval = 0

    @Published var authorized: Bool?
    @Published var isRecording = false
    @Published var isPaused = false
    @Published var elapsed: TimeInterval = 0
    @Published var errorMessage: String?

    var onFinish: ((URL) -> Void)?

    func prepare() async {
        let video = await AVCaptureDevice.requestAccess(for: .video)
        let audio = await AVCaptureDevice.requestAccess(for: .audio)
        await MainActor.run { self.authorized = video && audio }
        guard video && audio else { return }
        queue.async {
            if !self.configured { self.configure() }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stopPreview() {
        queue.async { if self.session.isRunning && !self.output.isRecording { self.session.stopRunning() } }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .hd1280x720
        if let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
           let input = try? AVCaptureDeviceInput(device: cam), session.canAddInput(input) {
            session.addInput(input)
        }
        if let mic = AVCaptureDevice.default(for: .audio),
           let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) {
            session.addInput(input)
        }
        if session.canAddOutput(output) { session.addOutput(output) }
        output.maxRecordedDuration = CMTime(seconds: 15 * 60, preferredTimescale: 600)
        if let conn = output.connection(with: .video), conn.isVideoRotationAngleSupported(90) {
            conn.videoRotationAngle = 90 // portrait
        }
        session.commitConfiguration()
        configured = true
    }

    func start() {
        guard !isRecording else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        queue.async {
            guard self.session.isRunning else {
                DispatchQueue.main.async { self.errorMessage = "Camera is not running." }
                return
            }
            self.output.startRecording(to: url, recordingDelegate: self)
        }
        segmentStart = .now
        accumulated = 0
        elapsed = 0
        isPaused = false
        isRecording = true
        UIApplication.shared.isIdleTimerDisabled = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, let s = self.segmentStart else { return }
            self.elapsed = self.accumulated + Date.now.timeIntervalSince(s)
        }
    }

    /// Pauses the recording; the paused stretch is left out of the saved video.
    func pause() {
        guard isRecording, !isPaused else { return }
        queue.async { if self.output.isRecording { self.output.pauseRecording() } }
        if let s = segmentStart { accumulated += Date.now.timeIntervalSince(s) }
        segmentStart = nil
        elapsed = accumulated
        isPaused = true
    }

    func resume() {
        guard isRecording, isPaused else { return }
        queue.async { if self.output.isRecordingPaused { self.output.resumeRecording() } }
        segmentStart = .now
        isPaused = false
    }

    func stop() {
        queue.async { if self.output.isRecording { self.output.stopRecording() } }
        timer?.invalidate()
        timer = nil
        isRecording = false
        isPaused = false
        segmentStart = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        var ok = error == nil
        if let err = error as NSError?,
           (err.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true {
            ok = true
        }
        DispatchQueue.main.async {
            self.isRecording = false
            self.isPaused = false
            self.timer?.invalidate()
            if ok { self.onFinish?(url) } else { self.errorMessage = error?.localizedDescription ?? "Recording failed." }
        }
    }
}

/// Live camera preview.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        if let c = v.previewLayer.connection, c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        if let c = uiView.previewLayer.connection, c.isVideoRotationAngleSupported(90), c.videoRotationAngle != 90 {
            c.videoRotationAngle = 90
        }
    }
}
