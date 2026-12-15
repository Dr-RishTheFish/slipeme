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
    var nodProgress: Int = 0
    var isReadyForGesture: Bool = false
    var previewSession: AVCaptureSession?
    var faceMapping: FaceMappingSnapshot?
    var calibrationStep: HeadCalibrationStep = .idle
    var activeCalibration: PersonalHeadCalibration?
    var onGesture: ((HeadGestureEvent) -> Void)?

    private let cameraWorker: CameraCaptureWorker
    private let airPodsWorker: AirPodsMotionWorker
    private let userDefaults: UserDefaults
    private var authorizationTask: Task<Void, Never>?

    private static let cameraCalibrationKey = "com.slipeme.calibration.camera"
    private static let airPodsCalibrationKey = "com.slipeme.calibration.airpods"

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        let savedCameraCalibration = Self.loadCalibration(forKey: Self.cameraCalibrationKey, in: userDefaults)
        let savedAirPodsCalibration = Self.loadCalibration(forKey: Self.airPodsCalibrationKey, in: userDefaults)

        self.cameraWorker = CameraCaptureWorker(
            sensitivity: .balanced,
            customCalibration: savedCameraCalibration
        )
        self.airPodsWorker = AirPodsMotionWorker(
            sensitivity: .balanced,
            customCalibration: savedAirPodsCalibration
        )

        self.activeCalibration = Self.resolveActiveSource(
            mode: sourceMode,
            airPodsConnected: isAirPodsConnected,
            airPodsAvailable: airPodsWorker.isDeviceMotionAvailable
        ) == .airPods ? savedAirPodsCalibration : savedCameraCalibration

        self.cameraWorker.setCallbacks(
            onOutput: { [weak self] output, mapping in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleCameraOutput(output, mapping: mapping)
                    }
                }
            },
            onSessionChanged: { [weak self] sessionBox in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.previewSession = sessionBox.session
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
        refreshActiveCalibration()
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused

        guard isEnabled else { return }
        cameraWorker.setPaused(paused)
        airPodsWorker.setPaused(paused)

        if paused {
            liveTilt = .zero
            nodProgress = 0
            isReadyForGesture = false
            faceMapping = nil
            switch calibrationStep {
            case .neutral, .nod, .shake:
                calibrationStep = .neutral(progress: 0)
            case .idle, .completed:
                break
            }
            if status != .permissionDenied && status != .cameraUnavailable {
                status = .inactive
            }
        } else {
            switch calibrationStep {
            case .neutral, .nod, .shake:
                calibrationStep = .neutral(progress: 0)
            case .idle, .completed:
                break
            }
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
        nodProgress = 0
        isReadyForGesture = false
        previewSession = nil
        faceMapping = nil
        calibrationStep = .idle
        cameraWorker.cancelGuidedCalibration()
        airPodsWorker.cancelGuidedCalibration()
        cameraWorker.stop()
        airPodsWorker.stopAll()
        refreshActiveCalibration()
    }

    /// Starts the 3-step guided personal calibration on the active tracking pipeline.
    func startGuidedCalibration() {
        if !isEnabled {
            setEnabled(true)
        }
        guard isEnabled else { return }

        calibrationStep = .neutral(progress: 0)
        nodProgress = 0
        isReadyForGesture = false

        switch activeSource {
        case .airPods:
            cameraWorker.cancelGuidedCalibration()
            airPodsWorker.startGuidedCalibration()
        case .camera:
            airPodsWorker.cancelGuidedCalibration()
            cameraWorker.startGuidedCalibration()
        case .none:
            break
        }
    }

    /// Cancels any active guided calibration or dismisses the completed summary without altering saved calibration.
    func cancelGuidedCalibration() {
        calibrationStep = .idle
        cameraWorker.cancelGuidedCalibration()
        airPodsWorker.cancelGuidedCalibration()
    }

    /// Clears the saved personal calibration for the active/resolved tracking source.
    func resetCalibration() {
        let source = effectiveCalibrationSource
        if let key = Self.calibrationKey(for: source) {
            userDefaults.removeObject(forKey: key)
        }
        switch source {
        case .camera:
            cameraWorker.resetCalibration()
        case .airPods:
            airPodsWorker.resetCalibration()
        case .none:
            break
        }
        if case .completed = calibrationStep {
            calibrationStep = .idle
        }
        refreshActiveCalibration()
    }

    /// Recenters the neutral head pose baseline while preserving any saved personal calibration.
    func recenterPose() {
        cameraWorker.recenter()
        airPodsWorker.recenter()
        liveTilt = .zero
        nodProgress = 0
        isReadyForGesture = false
        if isEnabled, !isPaused, status != .permissionDenied, status != .cameraUnavailable {
            status = .calibrating
        }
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
        refreshActiveCalibration()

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
            if case .neutral = calibrationStep {
                airPodsWorker.startGuidedCalibration()
            }
        } else {
            // Waiting for AirPods connection in .airPodsOnly mode.
            status = .noFace
            airPodsWorker.startMotionUpdates()
            if case .neutral = calibrationStep {
                airPodsWorker.startGuidedCalibration()
            }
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
        if !isPaused, case .neutral = calibrationStep {
            cameraWorker.startGuidedCalibration()
        }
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

    private func handleCameraOutput(_ output: HeadGestureClassifierOutput, mapping: FaceMappingSnapshot?) {
        guard isEnabled, !isPaused, activeSource == .camera else { return }
        if status == .permissionDenied || status == .cameraUnavailable {
            return
        }
        faceMapping = mapping
        applyClassifierOutput(output)
    }

    private func applyClassifierOutput(_ output: HeadGestureClassifierOutput) {
        status = output.status
        nodProgress = output.nodProgress

        if output.calibrationStep != .idle {
            calibrationStep = output.calibrationStep
            if case .completed(let calibration) = output.calibrationStep {
                saveCalibration(calibration, for: activeSource)
            }
        }

        switch output.status {
        case .tracking(let dx, let dy):
            isReadyForGesture = (calibrationStep == .idle) && !output.isCooldown
            let normalizationScale = 0.28
            liveTilt = CGPoint(
                x: max(-1.0, min(1.0, dx / normalizationScale)),
                y: max(-1.0, min(1.0, dy / normalizationScale))
            )
        default:
            isReadyForGesture = false
            liveTilt = .zero
        }

        if calibrationStep == .idle, let event = output.event {
            nodProgress = 0
            isReadyForGesture = false
            onGesture?(event)
        }
    }

    private var effectiveCalibrationSource: ActiveTrackingSource {
        if activeSource != .none {
            return activeSource
        }
        return Self.resolveActiveSource(
            mode: sourceMode,
            airPodsConnected: isAirPodsConnected,
            airPodsAvailable: airPodsWorker.isDeviceMotionAvailable
        )
    }

    private func refreshActiveCalibration() {
        if let key = Self.calibrationKey(for: effectiveCalibrationSource) {
            activeCalibration = Self.loadCalibration(forKey: key, in: userDefaults)
        } else {
            activeCalibration = nil
        }
    }

    private func saveCalibration(_ calibration: PersonalHeadCalibration, for source: ActiveTrackingSource) {
        if let key = Self.calibrationKey(for: source),
           let data = try? JSONEncoder().encode(calibration) {
            userDefaults.set(data, forKey: key)
        }
        switch source {
        case .camera:
            cameraWorker.setCustomCalibration(calibration)
        case .airPods:
            airPodsWorker.setCustomCalibration(calibration)
        case .none:
            break
        }
        refreshActiveCalibration()
    }

    private static func calibrationKey(for source: ActiveTrackingSource) -> String? {
        switch source {
        case .camera:
            return cameraCalibrationKey
        case .airPods:
            return airPodsCalibrationKey
        case .none:
            return nil
        }
    }

    private static func loadCalibration(forKey key: String, in userDefaults: UserDefaults) -> PersonalHeadCalibration? {
        guard let data = userDefaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(PersonalHeadCalibration.self, from: data)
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

    init(sensitivity: HeadGestureSensitivity, customCalibration: PersonalHeadCalibration? = nil) {
        self.classifier = HeadGestureClassifier(
            sensitivity: sensitivity,
            customCalibration: customCalibration
        )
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

    func setCustomCalibration(_ calibration: PersonalHeadCalibration?) {
        stateLock.withLock {
            classifier.customCalibration = calibration
        }
    }

    func startGuidedCalibration() {
        stateLock.withLock {
            startingPose = nil
            classifier.startGuidedCalibration()
        }
    }

    func cancelGuidedCalibration() {
        stateLock.withLock {
            classifier.cancelGuidedCalibration()
        }
    }

    func resetCalibration() {
        stateLock.withLock {
            classifier.resetCalibration()
        }
    }

    func recenter() {
        stateLock.withLock {
            startingPose = nil
            classifier.recenter()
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
            // CoreMotion +X is right ear: chin-down is negative for both pitch and rotationRate.x.
            let pitchLead = max(-0.05, min(0.05, motion.rotationRate.x * 0.025))
            let assistedPitch = angles.pitch + pitchLead
            let sample = HeadPoseSample(
                timestamp: motion.timestamp,
                yaw: angles.yaw,
                pitch: assistedPitch,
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

private struct UncheckedSessionBox: @unchecked Sendable {
    let session: AVCaptureSession?
}

private final class CameraCaptureWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let sessionQueue = DispatchQueue(label: "com.slipeme.headpose.session", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.slipeme.headpose.video", qos: .userInitiated)
    private let stateLock = NSLock()

    private var captureSession: AVCaptureSession?
    private var classifier: HeadGestureClassifier
    private var isActive = false
    private var isPaused = false

    private var onOutput: (@Sendable (HeadGestureClassifierOutput, FaceMappingSnapshot?) -> Void)?
    private var onSessionChanged: (@Sendable (UncheckedSessionBox) -> Void)?
    private var onUnavailable: (@Sendable () -> Void)?

    init(sensitivity: HeadGestureSensitivity, customCalibration: PersonalHeadCalibration? = nil) {
        self.classifier = HeadGestureClassifier(
            sensitivity: sensitivity,
            customCalibration: customCalibration
        )
        super.init()
    }

    func setCallbacks(
        onOutput: @escaping @Sendable (HeadGestureClassifierOutput, FaceMappingSnapshot?) -> Void,
        onSessionChanged: @escaping @Sendable (UncheckedSessionBox) -> Void,
        onUnavailable: @escaping @Sendable () -> Void
    ) {
        stateLock.withLock {
            self.onOutput = onOutput
            self.onSessionChanged = onSessionChanged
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
            let sessionCallback = self.stateLock.withLock { self.onSessionChanged }
            sessionCallback?(UncheckedSessionBox(session: nil))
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

    func setCustomCalibration(_ calibration: PersonalHeadCalibration?) {
        stateLock.withLock {
            classifier.customCalibration = calibration
        }
    }

    func startGuidedCalibration() {
        stateLock.withLock {
            classifier.startGuidedCalibration()
        }
    }

    func cancelGuidedCalibration() {
        stateLock.withLock {
            classifier.cancelGuidedCalibration()
        }
    }

    func resetCalibration() {
        stateLock.withLock {
            classifier.resetCalibration()
        }
    }

    func recenter() {
        stateLock.withLock {
            classifier.recenter()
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

        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .upMirrored, options: [:])

        do {
            try handler.perform([request])
        } catch {
            return
        }

        var primaryOverlay: (box: CGRect, leftEye: CGPoint, rightEye: CGPoint, noseTip: CGPoint)?
        var primaryArea: Double = -1

        let samples: [HeadPoseSample] = (request.results ?? []).compactMap { face in
            guard let parsed = Self.cameraFaceAnalysis(for: face) else {
                return nil
            }
            let area = Double(face.boundingBox.width * face.boundingBox.height)
            if area > primaryArea, let geometry = parsed.geometry {
                primaryArea = area
                primaryOverlay = geometry
            }
            return HeadPoseSample(
                timestamp: timestamp,
                yaw: parsed.yaw,
                pitch: parsed.pitch,
                confidence: face.confidence,
                boundingArea: area
            )
        }

        let result: (output: HeadGestureClassifierOutput, overlay: FaceMappingSnapshot?, handler: (@Sendable (HeadGestureClassifierOutput, FaceMappingSnapshot?) -> Void)?)? = stateLock.withLock {
            guard isActive, !isPaused else { return nil }
            let output = classifier.process(samples: samples, at: timestamp)
            let snapshot: FaceMappingSnapshot?
            if let primaryOverlay {
                snapshot = FaceMappingSnapshot(
                    faceBox: primaryOverlay.box,
                    leftEye: primaryOverlay.leftEye,
                    rightEye: primaryOverlay.rightEye,
                    noseTip: primaryOverlay.noseTip,
                    dyaw: output.dyaw,
                    dpitch: output.dpitch,
                    nodProgress: output.nodProgress
                )
            } else {
                snapshot = nil
            }
            return (output, snapshot, onOutput)
        }

        if let result {
            result.handler?(result.output, result.overlay)
        }
    }

    // MARK: - Session Configuration

    private func configureAndStartSessionOnSessionQueue() {
        if let existing = captureSession {
            if !existing.isRunning {
                existing.startRunning()
            }
            let sessionCallback = stateLock.withLock { onSessionChanged }
            sessionCallback?(UncheckedSessionBox(session: existing))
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
        let sessionCallback = stateLock.withLock { onSessionChanged }
        sessionCallback?(UncheckedSessionBox(session: session))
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

    /// Computes continuous landmark-based `(yaw, pitch)` plus normalized SwiftUI top-left overlay points (`0...1`).
    /// Horizontal yaw uses `(noseX - eyeMidX) / ipd` so head shakes stay smooth and never falsely trip look-away;
    /// vertical pitch fuses landmark nose/eye anchor height with `-face.pitch` so chin-down moves negative.
    private static func cameraFaceAnalysis(
        for face: VNFaceObservation
    ) -> (yaw: Double, pitch: Double, geometry: (box: CGRect, leftEye: CGPoint, rightEye: CGPoint, noseTip: CGPoint)?)? {
        let visionYaw = face.yaw?.doubleValue
        let visionPitch = face.pitch?.doubleValue

        let box = face.boundingBox
        let swiftUIBox = CGRect(
            x: Double(box.minX),
            y: 1.0 - Double(box.maxY),
            width: Double(box.width),
            height: Double(box.height)
        )

        guard let landmarks = face.landmarks,
              let leftEye = landmarks.leftEye,
              let rightEye = landmarks.rightEye,
              let nose = landmarks.nose ?? landmarks.noseCrest else {
            guard let visionYaw, let visionPitch else { return nil }
            return (visionYaw, -visionPitch, nil)
        }

        let leftPoints = leftEye.normalizedPoints
        let rightPoints = rightEye.normalizedPoints
        let nosePoints = nose.normalizedPoints
        guard !leftPoints.isEmpty, !rightPoints.isEmpty, !nosePoints.isEmpty else {
            guard let visionYaw, let visionPitch else { return nil }
            return (visionYaw, -visionPitch, nil)
        }

        func visionImagePoint(of points: [CGPoint]) -> CGPoint {
            let avgX = points.reduce(0.0) { $0 + Double($1.x) } / Double(points.count)
            let avgY = points.reduce(0.0) { $0 + Double($1.y) } / Double(points.count)
            return CGPoint(
                x: Double(box.minX) + avgX * Double(box.width),
                y: Double(box.minY) + avgY * Double(box.height)
            )
        }

        let leftEyeVision = visionImagePoint(of: leftPoints)
        let rightEyeVision = visionImagePoint(of: rightPoints)
        let noseVision = visionImagePoint(of: nosePoints)

        let ipd = max(0.03, hypot(rightEyeVision.x - leftEyeVision.x, rightEyeVision.y - leftEyeVision.y))
        let eyeMidX = (leftEyeVision.x + rightEyeVision.x) * 0.5
        let eyeMidY = (leftEyeVision.y + rightEyeVision.y) * 0.5

        // Continuous landmark yaw: smooth horizontal nose-to-eye displacement without quantized Vision yaw step-jumps.
        let landmarkYaw = ((noseVision.x - eyeMidX) / ipd) * 1.40

        // Continuous landmark pitch: chin-down drops nose & eye anchor in Vision image Y -> negative pitch.
        let anchorY = (noseVision.y * 0.65) + (eyeMidY * 0.35)
        let imageSpacePitch = (anchorY / ipd) * 0.65
        let fusedPitch: Double
        if let visionPitch {
            fusedPitch = (imageSpacePitch * 0.75) + (-visionPitch * 0.25)
        } else {
            fusedPitch = imageSpacePitch
        }

        let swiftUILeftEye = CGPoint(x: leftEyeVision.x, y: 1.0 - leftEyeVision.y)
        let swiftUIRightEye = CGPoint(x: rightEyeVision.x, y: 1.0 - rightEyeVision.y)
        let swiftUINose = CGPoint(x: noseVision.x, y: 1.0 - noseVision.y)

        return (
            yaw: landmarkYaw,
            pitch: fusedPitch,
            geometry: (swiftUIBox, swiftUILeftEye, swiftUIRightEye, swiftUINose)
        )
    }
}
