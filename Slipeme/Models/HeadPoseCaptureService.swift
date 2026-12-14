import AVFoundation
import CoreGraphics
import Foundation
import Observation
import Vision

/// Manages on-device camera capture and Vision face-pose detection for Hands-Free Head Gesture Mode.
@MainActor
@Observable
final class HeadPoseCaptureService {
    var isEnabled: Bool = false
    var isPaused: Bool = false
    var status: HeadPoseStatus = .inactive
    var sensitivity: HeadGestureSensitivity = .balanced {
        didSet {
            worker.setSensitivity(sensitivity)
        }
    }
    var invertMapping: Bool = false
    var liveTilt: CGPoint = .zero
    var onGesture: ((HeadGestureEvent) -> Void)?

    private let worker: CameraCaptureWorker
    private var authorizationTask: Task<Void, Never>?

    init() {
        self.worker = CameraCaptureWorker(sensitivity: .balanced)
        self.worker.setCallbacks(
            onOutput: { [weak self] output in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleClassifierOutput(output)
                    }
                }
            },
            onUnavailable: { [weak self] in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleCameraUnavailable()
                    }
                }
            }
        )
    }

    deinit {
        worker.stop()
    }

    func setEnabled(_ enabled: Bool) {
        if !enabled {
            stop()
            return
        }

        guard !isEnabled || status == .permissionDenied || status == .cameraUnavailable || status == .inactive else {
            return
        }

        isEnabled = true
        authorizationTask?.cancel()

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startCapturePipeline()

        case .notDetermined:
            status = isPaused ? .inactive : .calibrating
            liveTilt = .zero
            authorizationTask = Task { [weak self] in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard let self, !Task.isCancelled, self.isEnabled else { return }
                if granted {
                    self.startCapturePipeline()
                } else {
                    self.status = .permissionDenied
                    self.liveTilt = .zero
                }
            }

        case .denied, .restricted:
            status = .permissionDenied
            liveTilt = .zero

        @unknown default:
            status = .permissionDenied
            liveTilt = .zero
        }
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused

        guard isEnabled else { return }
        worker.setPaused(paused)

        if paused {
            liveTilt = .zero
            if status != .permissionDenied && status != .cameraUnavailable {
                status = .inactive
            }
        } else if status != .permissionDenied && status != .cameraUnavailable {
            status = .calibrating
        }
    }

    func stop() {
        authorizationTask?.cancel()
        authorizationTask = nil
        isEnabled = false
        status = .inactive
        liveTilt = .zero
        worker.stop()
    }

    // MARK: - Private

    private func startCapturePipeline() {
        status = isPaused ? .inactive : .calibrating
        liveTilt = .zero
        worker.setSensitivity(sensitivity)
        worker.setPaused(isPaused)
        worker.start()
    }

    private func handleClassifierOutput(_ output: HeadGestureClassifierOutput) {
        guard isEnabled, !isPaused else { return }
        if status == .permissionDenied || status == .cameraUnavailable {
            return
        }

        status = output.status
        switch output.status {
        case .tracking(let dx, let dy):
            let normalizationScale = 0.35
            liveTilt = CGPoint(
                x: max(-1.0, min(1.0, dx / normalizationScale)),
                y: max(-1.0, min(1.0, dy / normalizationScale))
            )
        default:
            liveTilt = .zero
        }

        if let event = output.event {
            onGesture?(event)
        }
    }

    private func handleCameraUnavailable() {
        guard isEnabled else { return }
        status = .cameraUnavailable
        liveTilt = .zero
    }
}

// MARK: - Off-Main Capture & Vision Worker

private final class CameraCaptureWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let sessionQueue = DispatchQueue(label: "com.slipeme.headpose.session", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.slipeme.headpose.video", qos: .userInitiated)
    private let stateLock = NSLock()

    private var captureSession: AVCaptureSession?
    private var classifier: HeadGestureClassifier
    private var isActive = false
    private var isPaused = false

    private var onOutput: (@Sendable (HeadGestureClassifierOutput) -> Void)?
    private var onUnavailable: (@Sendable () -> Void)?

    init(sensitivity: HeadGestureSensitivity) {
        self.classifier = HeadGestureClassifier(sensitivity: sensitivity)
        super.init()
    }

    func setCallbacks(
        onOutput: @escaping @Sendable (HeadGestureClassifierOutput) -> Void,
        onUnavailable: @escaping @Sendable () -> Void
    ) {
        stateLock.withLock {
            self.onOutput = onOutput
            self.onUnavailable = onUnavailable
        }
    }

    func start() {
        stateLock.withLock {
            isActive = true
            classifier.reset()
        }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            let stillActive = self.stateLock.withLock { self.isActive }
            guard stillActive else { return }
            self.configureAndStartSessionOnSessionQueue()
        }
    }

    func stop() {
        stateLock.withLock {
            isActive = false
            classifier.reset()
        }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let session = self.captureSession else { return }
            if session.isRunning {
                session.stopRunning()
            }
            for input in session.inputs {
                session.removeInput(input)
            }
            for output in session.outputs {
                session.removeOutput(output)
            }
            self.captureSession = nil
        }
    }

    func setPaused(_ paused: Bool) {
        stateLock.withLock {
            isPaused = paused
            classifier.reset()
        }
    }

    func setSensitivity(_ sensitivity: HeadGestureSensitivity) {
        stateLock.withLock {
            classifier.sensitivity = sensitivity
        }
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let shouldProcess = stateLock.withLock { isActive && !isPaused }
        guard shouldProcess else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        let timestamp = (pts.isFinite && pts >= 0) ? pts : ProcessInfo.processInfo.systemUptime

        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .upMirrored, options: [:])

        do {
            try handler.perform([request])
        } catch {
            return
        }

        let samples: [HeadPoseSample] = (request.results ?? []).compactMap { face in
            guard let yaw = face.yaw?.doubleValue,
                  let pitch = face.pitch?.doubleValue else {
                return nil
            }
            let area = Double(face.boundingBox.width * face.boundingBox.height)
            return HeadPoseSample(
                timestamp: timestamp,
                yaw: yaw,
                pitch: pitch,
                confidence: face.confidence,
                boundingArea: area
            )
        }

        let result: (output: HeadGestureClassifierOutput, handler: (@Sendable (HeadGestureClassifierOutput) -> Void)?)? = stateLock.withLock {
            guard isActive, !isPaused else { return nil }
            return (classifier.process(samples: samples, at: timestamp), onOutput)
        }

        if let result {
            result.handler?(result.output)
        }
    }

    // MARK: - Session Configuration

    private func configureAndStartSessionOnSessionQueue() {
        if let existing = captureSession {
            if !existing.isRunning {
                existing.startRunning()
            }
            return
        }

        guard let camera = selectVideoCaptureDevice() else {
            notifyUnavailable()
            return
        }

        let session = AVCaptureSession()
        session.beginConfiguration()

        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        } else if session.canSetSessionPreset(.medium) {
            session.sessionPreset = .medium
        }

        do {
            let input = try AVCaptureDeviceInput(device: camera)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                notifyUnavailable()
                return
            }
            session.addInput(input)
        } catch {
            session.commitConfiguration()
            notifyUnavailable()
            return
        }

        let videoOutput = AVCaptureVideoDataOutput()
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)

        guard session.canAddOutput(videoOutput) else {
            session.commitConfiguration()
            notifyUnavailable()
            return
        }
        session.addOutput(videoOutput)
        session.commitConfiguration()

        let stillActive = stateLock.withLock { isActive }
        guard stillActive else { return }

        captureSession = session
        session.startRunning()
    }

    private func notifyUnavailable() {
        let handler = stateLock.withLock { () -> (@Sendable () -> Void)? in
            isActive = false
            return onUnavailable
        }
        handler?()
    }

    private func selectVideoCaptureDevice() -> AVCaptureDevice? {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        if let builtIn = discovery.devices.first(where: { $0.deviceType == .builtInWideAngleCamera }) {
            return builtIn
        }
        return discovery.devices.first ?? AVCaptureDevice.default(for: .video)
    }
}
