import AVFoundation
import UIKit

/// Back-camera photo capture for the capture screen. Session work runs on a dedicated serial queue;
/// the JPEG data is delivered back on the main thread.
final class CameraController: NSObject, ObservableObject {
    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "com.archiveprocessor.capture.camera")
    private var configured = false
    private var hasVideoInput = false
    private struct PendingPhoto {
        let completion: (Data?) -> Void
        var data: Data?
    }

    /// Results keyed by AVFoundation's per-request unique ID. Access is confined to `queue`.
    private var pendingPhotos: [Int64: PendingPhoto] = [:]
    /// Whether the controller has been asked to run (tracks start/stop intent across background cycles).
    private var shouldBeRunning = false
    /// Tracks how the phone is physically held; the portrait-only UI cannot (W40.fix-ios-landscape-orientation).
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?

    @Published var authorized = false
    /// True when access is .denied/.restricted — the UI offers a route to Settings (a previously-denied
    /// user is otherwise stuck: the shutter is a silent no-op with no way to re-request).
    @Published var accessDenied = false
    /// Whether the configured session has a back-camera input; nil until it is configured. The preview is
    /// attached only once this is true: setting `AVCaptureVideoPreviewLayer.session` commits the session on
    /// the main thread, inside SwiftUI's layout pass, and waits in a nested run loop for its graph to build.
    /// Without a camera (the simulator) that wait outlasted a whole E2E run: the app froze on its launch
    /// frame while timers, uploads and the E2E driver ran on inside the nested loop (W40.i3-fu-shots).
    @Published var hasCamera: Bool?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @objc private func appDidEnterBackground() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    @objc private func appWillEnterForeground() {
        guard shouldBeRunning else { return }
        queue.async { self.startRunning() }
    }

    func start() {
        shouldBeRunning = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            DispatchQueue.main.async { self.authorized = true; self.accessDenied = false }
            queue.async { self.configureIfNeeded(); self.startRunning() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { self.authorized = granted; self.accessDenied = !granted }
                guard granted else { return }
                self.queue.async { self.configureIfNeeded(); self.startRunning() }
            }
        default:
            DispatchQueue.main.async { self.authorized = false; self.accessDenied = true }
        }
    }

    func stop() {
        shouldBeRunning = false
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func configureIfNeeded() {
        guard !configured else { return }
        session.beginConfiguration()
        session.sessionPreset = .photo
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
            hasVideoInput = true
            rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        }
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            // The capture rule (processing review, stage rule 11 §3): the camera's best still, not the default
            // `.balanced`. A per-shot prioritization above this maximum throws, so the shot reads it back.
            // Size stays the `.photo` preset's full-sensor default (12 MP); the 48 MP opt-in is not taken,
            // since the Mac reads a 2,048 px copy.
            photoOutput.maxPhotoQualityPrioritization = .quality
        }
        session.commitConfiguration()
        configured = true
        let hasCamera = hasVideoInput
        DispatchQueue.main.async { self.hasCamera = hasCamera }
    }

    private func startRunning() { if !session.isRunning { session.startRunning() } }

    /// Capture a full-resolution JPEG; `completion` is called on the main thread (nil on failure).
    func capturePhoto(_ completion: @escaping (Data?) -> Void) {
        queue.async {
            #if DEBUG
            // The E2E's inject seam (Debug/E2EHarness.swift): a waiting file stands in for the shot.
            if let injected = E2EHarness.takeInjected() { DispatchQueue.main.async { completion(injected) }; return }
            #endif
            // Require a live video connection: capturing without one throws NSInvalidArgumentException
            // (a hard crash) rather than failing gracefully, so convert that to completion(nil).
            guard self.configured, self.hasVideoInput,
                  let connection = self.photoOutput.connection(with: .video), connection.isActive else {
                DispatchQueue.main.async { completion(nil) }; return
            }
            // Without an angle the JPEG carries no orientation, so a sideways shot reached the Mac as the sensor's
            // raw landscape, upside down one way round (owner session iphone-1, task 6). Set per shot: the phone
            // may have turned since the last one.
            if let raw = self.rotationCoordinator?.videoRotationAngleForHorizonLevelCapture {
                let angle = CaptureRotation.snapped(raw)
                if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            }
            let settings = CaptureSettings.photoSettings(for: self.photoOutput)
            self.pendingPhotos[settings.uniqueID] = PendingPhoto(completion: completion)
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }
}

/// The capture rule for each shot (W46.capture-companions): JPEG, flash off, quality first, nothing done to the
/// frame on the phone. Each is set rather than inherited: the default flash mode was never read on a device,
/// so it is not relied on.
enum CaptureSettings {
    /// Static guidance shown over the preview. No live warning until W46.capture-warning validates a cut.
    static let guidance = "Hold still · avoid reflections · the whole page, and only that page, in frame"

    static func photoSettings(for output: AVCapturePhotoOutput) -> AVCapturePhotoSettings {
        let settings = output.availablePhotoCodecTypes.contains(.jpeg)
            ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            : AVCapturePhotoSettings()
        if output.supportedFlashModes.contains(.off) { settings.flashMode = .off }
        settings.photoQualityPrioritization = output.maxPhotoQualityPrioritization
        return settings
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        let id = photo.resolvedSettings.uniqueID
        queue.async { self.pendingPhotos[id]?.data = data }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        let id = settings.uniqueID
        // AVFoundation delivers this last, so any processing result is already queued. A capture
        // that ends with an error or without image data still completes and releases the shutter.
        queue.async {
            guard let photo = self.pendingPhotos.removeValue(forKey: id) else { return }
            let data = error == nil ? photo.data : nil
            DispatchQueue.main.async { photo.completion(data) }
        }
    }
}
