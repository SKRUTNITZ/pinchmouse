// PinchMouse – camera capture + Vision hand pose -> HandFrame.
// No AppKit UI in this file.
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import QuartzCore
import Vision

final class HandTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Called on the main thread for every processed camera frame (also when no hand is seen).
    var onFrame: ((HandFrame) -> Void)?
    /// true = process only every 3rd frame (saves battery).
    var lowPower = false
    private(set) var running = false

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "pinchmouse.camera.session")
    private let videoQueue = DispatchQueue(label: "pinchmouse.camera.video", qos: .userInteractive)
    private let output = AVCaptureVideoDataOutput()
    private var configured = false
    private var frameCounter = 0
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2
        return r
    }()

    /// Vision joint names in J order (Model.swift).
    private static let jointOrder: [VNHumanHandPoseObservation.JointName] = [
        .wrist,
        .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip,
    ]

    // MARK: - Start / stop

    /// Asks for camera access if needed, then starts the session on its own queue.
    /// completion is called on the main thread: (ok, error message in Norwegian).
    func start(completion: @escaping (Bool, String?) -> Void) {
        let finish: (Bool, String?) -> Void = { ok, msg in
            DispatchQueue.main.async { completion(ok, msg) }
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startSession(finish)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                if granted { self.startSession(finish) }
                else { finish(false, "Camera access denied. Turn it on in System Settings > Privacy & Security > Camera.") }
            }
        default:
            finish(false, "Camera access missing. Turn it on in System Settings > Privacy & Security > Camera.")
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.running = false }
        }
    }

    private func startSession(_ finish: @escaping (Bool, String?) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                if let err = self.configure() { finish(false, err); return }
                self.configured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
            let ok = self.session.isRunning
            DispatchQueue.main.async { self.running = ok }
            finish(ok, ok ? nil : "The camera did not start (is another app using it?).")
        }
    }

    /// Built-in FaceTime camera only (never Continuity / iPhone).
    private static func pickCamera() -> AVCaptureDevice? {
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified
        ).devices.filter { !$0.isContinuityCamera }
        return devices.first { $0.localizedName.localizedCaseInsensitiveContains("FaceTime") }
            ?? devices.first
    }

    /// Returns an error message, or nil on success. Runs on sessionQueue.
    private func configure() -> String? {
        guard let device = HandTracker.pickCamera() else {
            return "Could not find the built-in camera."
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        session.sessionPreset = session.canSetSessionPreset(.vga640x480) ? .vga640x480 : .high

        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { return "Could not use the camera." }
            session.addInput(input)
        } catch {
            return "Could not open the camera: \(error.localizedDescription)"
        }

        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(output) else { return "Could not read frames from the camera." }
        session.addOutput(output)

        if let conn = output.connection(with: .video), conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = false          // mirroring is done in code
        }

        // 30 fps if the active format allows it.
        let fps30 = CMTime(value: 1, timescale: 30)
        if (try? device.lockForConfiguration()) != nil {
            let ok = device.activeFormat.videoSupportedFrameRateRanges.contains {
                $0.minFrameRate <= 30 && $0.maxFrameRate >= 30
            }
            if ok {
                device.activeVideoMinFrameDuration = fps30
                device.activeVideoMaxFrameDuration = fps30
            }
            device.unlockForConfiguration()
        }
        return nil
    }

    // MARK: - Frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        frameCounter &+= 1
        if lowPower && frameCounter % 3 != 0 { return }
        guard let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let w = Double(CVPixelBufferGetWidth(pixel))
        let h = Double(CVPixelBufferGetHeight(pixel))
        guard w > 0, h > 0 else { return }
        let aspect = w / h
        let t = CACurrentMediaTime()

        let handler = VNImageRequestHandler(cvPixelBuffer: pixel, orientation: .up, options: [:])
        var hands: [Hand] = []
        do {
            try handler.perform([request])
            for obs in request.results ?? [] {
                guard let pts = try? obs.recognizedPoints(.all) else { continue }
                var p = [CGPoint?](repeating: nil, count: J.allCases.count)
                for (i, name) in HandTracker.jointOrder.enumerated() {
                    guard let rp = pts[name], rp.confidence > 0.3 else { continue }
                    let loc = rp.location   // Vision: normalized, origin bottom-left
                    p[i] = CGPoint(x: (1 - loc.x) * aspect, y: 1 - loc.y)
                }
                hands.append(Hand(p: p, confidence: Double(obs.confidence)))
            }
        } catch {
            // Vision failed on this frame: report it as "no hands".
        }

        let frame = HandFrame(t: t, hands: hands, aspect: aspect)
        DispatchQueue.main.async { [weak self] in self?.onFrame?(frame) }
    }
}
