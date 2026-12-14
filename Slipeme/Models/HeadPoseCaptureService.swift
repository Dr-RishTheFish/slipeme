import AVFoundation
import CoreGraphics
import CoreMotion
import Foundation
import Observation
import Vision

/// Manages on-device AirPods CoreMotion and FaceTime camera Vision head-gesture tracking.
@MainActor
@Observable
final class HeadPoseCaptureService {
    var isEnabled: Bool = false
    var isPaused: Bool = false
    var status: HeadPoseStatus = .inactive
    var sourceMode: HandsFreeSourceMode = .auto
    var activeSource: ActiveTrackingSource = .none
    var isAirPodsConnected: Bool = false
    var sensitivity: HeadGestureSensitivity = .balanced {
        didSet {
            cameraWorker.setSensitivity(sensitivity)
            airPodsWorker.setSensitivity(sensitivity)
        }
    }
    var invertMapping: Bool = false
    var liveTilt: CGPoint = .zero
    var onGesture: ((HeadGestureEvent) -> Void)?

    private let cameraWorker: CameraCaptureWorker
    private let airPodsWorker: AirPodsMotionWorker
    private var authorizationTask: Task<Void, Never>?

    init() {
        self.cameraWorker = CameraCaptureWorker(sensitivity: .balanced)
        self.airPodsWorker = AirPodsMotionWorker(sensitivity: .balanced)

        self.cameraWorker.setCallbacks(
            onOutput: { [weak self] output in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleCameraOutput(output)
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

        self.airPodsWorker.setCallbacks(
            onConnectionChanged: { [weak self] connected in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleAirPodsConnectionChanged(connected)
                    }
                }
            },
            onOutput: { [weak self] output in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleAirPodsOutput(output)
                    }
                }
            },
            onPermissionDenied: { [weak self] in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleAirPodsPermissionDenied()
                    }
                }
            }
        )
    }

    deinit {
        cameraWorker.stop()
        airPodsWorker.stopAll()
    }

    /// Resolves which tracking source should be active given preference and AirPods availability.
    nonisolated static func resolveActiveSource(
        mode: HandsFreeSourceMode,
        airPodsConnected: Bool,
        airPodsAvailable: Bool
    ) -> ActiveTrackingSource {
        switch mode {
        case .auto:
            return (airPodsAvailable && airPodsConnected) ? .airPods : .camera
        case .airPodsOnly:
            return .airPods
        case .cameraOnly:
            return .camera
        }
    }

    /// Computes relative `(yaw, pitch)` in radians from a reference neutral attitude without mutating inputs.
    nonisolated static func relativeAngles(
        current: CMAttitude,
        reference: CMAttitude
    ) -> (yaw: Double, pitch: Double) {
        guard let relative = current.copy() as? CMAttitude else {
            return (current.yaw - reference.yaw, current.pitch - reference.pitch)
        }
        relative.multiply(byInverseOf: reference)
        return (yaw: relative.yaw, pitch: relative.pitch)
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
        authorizationTask = nil

        if sourceMode != .cameraOnly && airPodsWorker.isDeviceMotionAvailable {
            airPodsWorker.startConnectionMonitoring()
        } else {
            airPodsWorker.stopConnectionMonitoring()
            isAirPodsConnected = false
        }

        activateResolvedSource()
    }

    func setSourceMode(_ mode: HandsFreeSourceMode) {
        guard sourceMode != mode else { return }
        sourceMode = mode

        guard isEnabled else { return }

        if mode == .cameraOnly {
            airPodsWorker.stopAll()
            isAirPodsConnected = false
        } else if airPodsWorker.isDeviceMotionAvailable {
            airPodsWorker.startConnectionMonitoring()
        }

        activateResolvedSource()
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused

        guard isEnabled else { return }
        cameraWorker.setPaused(paused)
        airPodsWorker.setPaused(paused)

        if paused {
            liveTilt = .zero
            if status != .permissionDenied && status != .cameraUnavailable {
                status = .inactive
            }
        } else {
            activateResolvedSource()
        }
    }

    func stop() {
        authorizationTask?.cancel()
        authorizationTask = nil
        isEnabled = false
        activeSource = .none
        isAirPodsConnected = false
        status = .inactive
        liveTilt = .zero
        cameraWorker.stop()
        airPodsWorker.stopAll()
    }

    // MARK: - Source Switching & Lifecycle

    private func activateResolvedSource() {
        guard isEnabled else { return }

        let target = Self.resolveActiveSource(
            mode: sourceMode,
            airPodsConnected: isAirPodsConnected,
            airPodsAvailable: airPodsWorker.isDeviceMotionAvailable
        )
        activeSource = target

        switch target {
        case .airPods:
            authorizationTask?.cancel()
            authorizationTask = nil
            cameraWorker.stop()
            startAirPodsPipeline()

        case .camera:
            airPodsWorker.stopMotionUpdates()
            startCameraPipelineWithAuthorization()

        case .none:
            cameraWorker.stop()
            airPodsWorker.stopMotionUpdates()
            status = .inactive
            liveTilt = .zero
        }
    }

    private func startAirPodsPipeline() {
        let motionAuth = CMHeadphoneMotionManager.authorizationStatus()
        if motionAuth == .denied || motionAuth == .restricted {
            airPodsWorker.stopMotionUpdates()
            if sourceMode == .auto {
                activeSource = .camera
                startCameraPipelineWithAuthorization()
            } else {
                status = .permissionDenied
                liveTilt = .zero
            }
            return
        }

        guard airPodsWorker.isDeviceMotionAvailable else {
            airPodsWorker.stopMotionUpdates()
            if sourceMode == .auto {
                activeSource = .camera
                startCameraPipelineWithAuthorization()
            } else {
                status = .cameraUnavailable
                liveTilt = .zero
            }
            return
        }

        airPodsWorker.setSensitivity(sensitivity)
        airPodsWorker.setPaused(isPaused)
        liveTilt = .zero

        if isPaused {
            status = .inactive
        } else if isAirPodsConnected {
            status = .calibrating
            airPodsWorker.startMotionUpdates()
        } else {
            // Waiting for AirPods connection in .airPodsOnly mode.
            status = .noFace
            airPodsWorker.startMotionUpdates()
        }
    }

    private func startCameraPipelineWithAuthorization() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startCameraPipeline()

        case .notDetermined:
            status = isPaused ? .inactive : .calibrating
            liveTilt = .zero
            authorizationTask?.cancel()
            authorizationTask = Task { [weak self] in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard let self, !Task.isCancelled, self.isEnabled, self.activeSource == .camera else { return }
                if granted {
                    self.startCameraPipeline()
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

    private func startCameraPipeline() {
        status = isPaused ? .inactive : .calibrating
        liveTilt = .zero
        cameraWorker.setSensitivity(sensitivity)
        cameraWorker.setPaused(isPaused)
        cameraWorker.start()
    }

    // MARK: - Output Handlers

    private func handleAirPodsConnectionChanged(_ connected: Bool) {
        isAirPodsConnected = connected
        guard isEnabled else { return }
        activateResolvedSource()
    }

    private func handleAirPodsOutput(_ output: HeadGestureClassifierOutput) {
        guard isEnabled, !isPaused, activeSource == .airPods else { return }
        applyClassifierOutput(output)
    }

    private func handleAirPodsPermissionDenied() {
        guard isEnabled, activeSource == .airPods else { return }
        if sourceMode == .auto {
            activateResolvedSource()
        } else {
            status = .permissionDenied
            liveTilt = .zero
        }
    }

    private func handleCameraOutput(_ output: HeadGestureClassifierOutput) {
        guard isEnabled, !isPaused, activeSource == .camera else { return }
        if status == .permissionDenied || status == .cameraUnavailable {
            return
        }
        applyClassifierOutput(output)
    }

    private func applyClassifierOutput(_ output: HeadGestureClassifierOutput) {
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
        guard isEnabled, activeSource == .camera else { return }
        status = .cameraUnavailable
        liveTilt = .zero
    }
}

// MARK: - AirPods CoreMotion Worker

private final class AirPodsMotionWorker: NSObject, CMHeadphoneMotionManagerDelegate, @unchecked Sendable {
    private let manager = CMHeadphoneMotionManager()
    private let motionQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.slipeme.headpose.airpods"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private let stateLock = NSLock()

    private var classifier: HeadGestureClassifier
    private var startingPose: CMAttitude?
    private var isActive = false
    private var isPaused = false
    private var isMonitoringConnection = false

    private var onConnectionChanged: (@Sendable (Bool) -> Void)?
    private var onOutput: (@Sendable (HeadGestureClassifierOutput) -> Void)?
    private var onPermissionDenied: (@Sendable () -> Void)?

    var isDeviceMotionAvailable: Bool {
        manager.isDeviceMotionAvailable
    }

    init(sensitivity: HeadGestureSensitivity) {
        self.classifier = HeadGestureClassifier(sensitivity: sensitivity)
        super.init()
        self.manager.delegate = self
    }

    func setCallbacks(
        onConnectionChanged: @escaping @Sendable (Bool) -> Void,
        onOutput: @escaping @Sendable (HeadGestureClassifierOutput) -> Void,
        onPermissionDenied: @escaping @Sendable () -> Void
    ) {
        stateLock.withLock {
            self.onConnectionChanged = onConnectionChanged
            self.onOutput = onOutput
            self.onPermissionDenied = onPermissionDenied
        }
    }

    func startConnectionMonitoring() {
        guard manager.isDeviceMotionAvailable else { return }
        let shouldStart = stateLock.withLock { () -> Bool in
            guard !isMonitoringConnection else { return false }
            isMonitoringConnection = true
            return true
        }
        if shouldStart {
            manager.startConnectionStatusUpdates()
        }
    }

    func stopConnectionMonitoring() {
        let shouldStop = stateLock.withLock { () -> Bool in
            guard isMonitoringConnection else { return false }
            isMonitoringConnection = false
            return true
        }
        if shouldStop {
            manager.stopConnectionStatusUpdates()
        }
    }

    func startMotionUpdates() {
        guard manager.isDeviceMotionAvailable else { return }
        stateLock.withLock {
            isActive = true
            startingPose = nil
            classifier.reset()
        }
        if !manager.isDeviceMotionActive {
            manager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, error in
                self?.handleMotionSample(motion, error: error)
            }
        }
    }

    func stopMotionUpdates() {
        stateLock.withLock {
            isActive = false
            startingPose = nil
            classifier.reset()
        }
        if manager.isDeviceMotionActive {
            manager.stopDeviceMotionUpdates()
        }
    }

    func stopAll() {
        stopMotionUpdates()
        stopConnectionMonitoring()
    }

    func setPaused(_ paused: Bool) {
        stateLock.withLock {
            isPaused = paused
            startingPose = nil
            classifier.reset()
        }
    }

    func setSensitivity(_ sensitivity: HeadGestureSensitivity) {
        stateLock.withLock {
            classifier.sensitivity = sensitivity
        }
    }

    // MARK: - CMHeadphoneMotionManagerDelegate

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        let handler = stateLock.withLock { () -> (@Sendable (Bool) -> Void)? in
            startingPose = nil
            classifier.reset()
            return onConnectionChanged
        }
        handler?(true)
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        let handler = stateLock.withLock { () -> (@Sendable (Bool) -> Void)? in
            startingPose = nil
            classifier.reset()
            return onConnectionChanged
        }
        handler?(false)
    }

    // MARK: - Motion Processing

    private func handleMotionSample(_ motion: CMDeviceMotion?, error: Error?) {
        if let error {
            let auth = CMHeadphoneMotionManager.authorizationStatus()
            if auth == .denied || auth == .restricted || (error as NSError).code == 109 {
                let handler = stateLock.withLock { () -> (@Sendable () -> Void)? in
                    isActive = false
                    return onPermissionDenied
                }
                handler?()
            }
            return
        }

        guard let motion else { return }

        let result: (output: HeadGestureClassifierOutput, handler: (@Sendable (HeadGestureClassifierOutput) -> Void)?)? = stateLock.withLock {
            guard isActive, !isPaused else { return nil }

            let referencePose: CMAttitude
            if let existing = startingPose {
                referencePose = existing
            } else {
                let copied = (motion.attitude.copy() as? CMAttitude) ?? motion.attitude
                startingPose = copied
                referencePose = copied
            }

            let angles = HeadPoseCaptureService.relativeAngles(
                current: motion.attitude,
                reference: referencePose
            )
            let sample = HeadPoseSample(
                timestamp: motion.timestamp,
                yaw: angles.yaw,
                pitch: angles.pitch,
                confidence: 1.0,
                boundingArea: 1.0
            )
            return (classifier.process(sample), onOutput)
        }

        if let result {
            result.handler?(result.output)
        }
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
