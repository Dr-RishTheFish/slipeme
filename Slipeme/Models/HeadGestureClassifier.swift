import Foundation

/// Single face-pose measurement fed into `HeadGestureClassifier`.
public struct HeadPoseSample: Sendable, Equatable {
    public let timestamp: TimeInterval
    public let yaw: Double
    public let pitch: Double
    public let confidence: Float
    public let boundingArea: Double

    public init(
        timestamp: TimeInterval,
        yaw: Double,
        pitch: Double,
        confidence: Float,
        boundingArea: Double = 0.25
    ) {
        self.timestamp = timestamp
        self.yaw = yaw
        self.pitch = pitch
        self.confidence = confidence
        self.boundingArea = boundingArea
    }
}

/// Recognized intentional head gestures.
public enum HeadGestureEvent: String, Sendable, Equatable {
    case nodYes
    case shakeNo
}

/// User-selectable head-tracking input preference.
public enum HandsFreeSourceMode: String, CaseIterable, Identifiable, Sendable {
    case auto
    case airPodsOnly
    case cameraOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto:
            return "Auto (AirPods → Camera)"
        case .airPodsOnly:
            return "AirPods Only"
        case .cameraOnly:
            return "Camera Only"
        }
    }

    public var shortTitle: String {
        switch self {
        case .auto:
            return "Auto"
        case .airPodsOnly:
            return "AirPods"
        case .cameraOnly:
            return "Camera"
        }
    }

    public var symbolName: String {
        switch self {
        case .auto:
            return "airpodspro"
        case .airPodsOnly:
            return "airpodspro"
        case .cameraOnly:
            return "camera"
        }
    }
}

/// Currently active head-tracking hardware pipeline.
public enum ActiveTrackingSource: String, Sendable, Equatable {
    case none
    case airPods
    case camera

    public var label: String {
        switch self {
        case .none:
            return "Off"
        case .airPods:
            return "AirPods"
        case .camera:
            return "Camera"
        }
    }

    public var symbolName: String {
        switch self {
        case .none:
            return "circle.slash"
        case .airPods:
            return "airpodspro"
        case .camera:
            return "camera"
        }
    }
}

/// Sensitivity presets tuning angle thresholds, sliding windows, and cooldown durations.
public enum HeadGestureSensitivity: String, CaseIterable, Identifiable, Sendable {
    case responsive
    case balanced
    case deliberate

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .responsive:
            return "Responsive"
        case .balanced:
            return "Balanced"
        case .deliberate:
            return "Deliberate"
        }
    }

    public var shakeThreshold: Double {
        switch self {
        case .responsive:
            return 0.14
        case .balanced:
            return 0.18
        case .deliberate:
            return 0.24
        }
    }

    public var nodThreshold: Double {
        switch self {
        case .responsive:
            return 0.070
        case .balanced:
            return 0.095
        case .deliberate:
            return 0.130
        }
    }

    public var window: TimeInterval {
        switch self {
        case .responsive:
            return 0.90
        case .balanced:
            return 0.80
        case .deliberate:
            return 0.75
        }
    }

    public var nodSequenceWindow: TimeInterval {
        switch self {
        case .responsive:
            return 1.45
        case .balanced:
            return 1.30
        case .deliberate:
            return 1.15
        }
    }

    public var cooldown: TimeInterval {
        switch self {
        case .responsive:
            return 1.00
        case .balanced:
            return 1.25
        case .deliberate:
            return 1.45
        }
    }
}

/// Live tracking state emitted by `HeadGestureClassifier` and `HeadPoseCaptureService`.
public enum HeadPoseStatus: Equatable, Sendable {
    case inactive
    case calibrating
    case tracking(dx: Double, dy: Double)
    case noFace
    case pausedLookingAway
    case permissionDenied
    case cameraUnavailable
}

/// Normalized face-mapping overlay geometry in SwiftUI top-left coordinates (`0...1`) for live preview rendering.
public struct FaceMappingSnapshot: Equatable, Sendable {
    public let faceBox: CGRect
    public let leftEye: CGPoint
    public let rightEye: CGPoint
    public let noseTip: CGPoint
    public let dyaw: Double
    public let dpitch: Double
    public let nodProgress: Int

    public init(
        faceBox: CGRect,
        leftEye: CGPoint,
        rightEye: CGPoint,
        noseTip: CGPoint,
        dyaw: Double,
        dpitch: Double,
        nodProgress: Int
    ) {
        self.faceBox = faceBox
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.noseTip = noseTip
        self.dyaw = dyaw
        self.dpitch = dpitch
        self.nodProgress = nodProgress
    }
}

/// Saved per-source personal head-gesture thresholds established by guided calibration.
public struct PersonalHeadCalibration: Codable, Equatable, Sendable {
    public let nodThreshold: Double
    public let shakeThreshold: Double
    public let calibratedAt: Date

    public init(
        nodThreshold: Double,
        shakeThreshold: Double,
        calibratedAt: Date = .now
    ) {
        self.nodThreshold = nodThreshold
        self.shakeThreshold = shakeThreshold
        self.calibratedAt = calibratedAt
    }
}

/// Progress step of the interactive 3-step guided calibration workflow.
public enum HeadCalibrationStep: Equatable, Sendable {
    case idle
    case neutral(progress: Double)
    case nod(progress: Double, peakAmplitude: Double)
    case shake(progress: Double, peakSpan: Double)
    case completed(PersonalHeadCalibration)
}

/// Output produced by processing a sample frame through `HeadGestureClassifier`.
public struct HeadGestureClassifierOutput: Equatable, Sendable {
    public let event: HeadGestureEvent?
    public let status: HeadPoseStatus
    public let dyaw: Double
    public let dpitch: Double
    public let nodProgress: Int
    public let isCooldown: Bool
    public let calibrationStep: HeadCalibrationStep

    public init(
        event: HeadGestureEvent?,
        status: HeadPoseStatus,
        dyaw: Double,
        dpitch: Double,
        nodProgress: Int = 0,
        isCooldown: Bool = false,
        calibrationStep: HeadCalibrationStep = .idle
    ) {
        self.event = event
        self.status = status
        self.dyaw = dyaw
        self.dpitch = dpitch
        self.nodProgress = nodProgress
        self.isCooldown = isCooldown
        self.calibrationStep = calibrationStep
    }
}

/// Pure signal-processing state machine that detects crisp nods (2 quick small dips) and shakes (1 left-right cycle).
public final class HeadGestureClassifier {
    public static let minimumConfidence: Float = 0.70
    public static let noFaceTimeout: TimeInterval = 0.50
    public static let lookAwayYawLimit: Double = 0.92
    public static let lookAwayHoldDuration: TimeInterval = 0.40
    public static let calibrationDuration: TimeInterval = 0.40
    public static let idleAdaptationThreshold: Double = 0.032
    public static let idleBaselineAlpha: Double = 0.02
    public static let emaAlpha: Double = 0.48
    public static let axisIsolationRatio: Double = 0.65
    public static let nodAxisIsolationRatio: Double = 0.82
    public static let maxSingleDipDuration: TimeInterval = 0.75
    public static let guidedNeutralDuration: TimeInterval = 0.80
    public static let guidedDipEntryThreshold: Double = 0.050
    public static let guidedMaxDipHoldDuration: TimeInterval = 0.90
    public static let guidedShakeSideThreshold: Double = 0.08
    public static let guidedShakeMinSpan: Double = 0.18
    public static let guidedShakeSettleDuration: TimeInterval = 0.25
    public static let guidedShakeCenterTolerance: Double = 0.07

    private struct BufferedSample {
        let timestamp: TimeInterval
        let dyaw: Double
        let dpitch: Double
    }

    private enum NodPhase: Equatable {
        case neutral
        case firstDip(sign: Double, peakExcursion: Double, startTime: TimeInterval)
        case awaitingSecondDip(sign: Double, completedAt: TimeInterval, anchorPitch: Double)
        case secondDip(sign: Double, firstCompletedAt: TimeInterval, anchorPitch: Double, peakExcursion: Double, startTime: TimeInterval)
    }

    private enum GuidedCalibrationState {
        case idle
        case neutral(startTime: TimeInterval?, yaws: [Double], pitches: [Double])
        case nod(dipsCompleted: Int, inDip: Bool, currentDipPeak: Double, maxDipPeak: Double, dipStartTime: TimeInterval?)
        case shake(anchorYaw: Double, minYaw: Double, maxYaw: Double, peakSpan: Double, reversalDetectedAt: TimeInterval?)
    }

    public var sensitivity: HeadGestureSensitivity
    public var customCalibration: PersonalHeadCalibration?

    public var effectiveNodThreshold: Double {
        customCalibration?.nodThreshold ?? sensitivity.nodThreshold
    }

    public var effectiveShakeThreshold: Double {
        customCalibration?.shakeThreshold ?? sensitivity.shakeThreshold
    }

    private var lastValidTimestamp: TimeInterval?
    private var firstMissingFaceTimestamp: TimeInterval?
    private var calibrationStartTimestamp: TimeInterval?
    private var calibrationYaws: [Double] = []
    private var calibrationPitches: [Double] = []
    private var baselineYaw: Double?
    private var baselinePitch: Double?
    private var smoothedDyaw: Double = 0
    private var smoothedDpitch: Double = 0
    private var hasSmoothedSample: Bool = false
    private var ringBuffer: [BufferedSample] = []
    private var nodPhase: NodPhase = .neutral
    private var guidedCalibration: GuidedCalibrationState = .idle
    private var pendingGuidedNodPeak: Double = 0
    private var lookAwayStartTimestamp: TimeInterval?
    private var cooldownUntil: TimeInterval?
    private var isPausedLookingAway: Bool = false
    private var inNoFaceState: Bool = false

    public init(
        sensitivity: HeadGestureSensitivity = .balanced,
        customCalibration: PersonalHeadCalibration? = nil
    ) {
        self.sensitivity = sensitivity
        self.customCalibration = customCalibration
    }

    /// Selects the largest foreground face by normalized bounding area.
    public static func selectPrimaryFace(from samples: [HeadPoseSample]) -> HeadPoseSample? {
        samples
            .filter { $0.boundingArea > 0 && $0.yaw.isFinite && $0.pitch.isFinite }
            .max { $0.boundingArea < $1.boundingArea }
    }

    /// Resets calibration, baselines, smoothing, and oscillation buffers while preserving `customCalibration`.
    public func reset() {
        lastValidTimestamp = nil
        firstMissingFaceTimestamp = nil
        calibrationStartTimestamp = nil
        calibrationYaws.removeAll(keepingCapacity: false)
        calibrationPitches.removeAll(keepingCapacity: false)
        baselineYaw = nil
        baselinePitch = nil
        smoothedDyaw = 0
        smoothedDpitch = 0
        hasSmoothedSample = false
        ringBuffer.removeAll(keepingCapacity: false)
        nodPhase = .neutral
        guidedCalibration = .idle
        pendingGuidedNodPeak = 0
        lookAwayStartTimestamp = nil
        cooldownUntil = nil
        isPausedLookingAway = false
        inNoFaceState = false
    }

    /// Recalibrates the neutral pose baseline and clears active buffers while preserving `customCalibration`.
    public func recenter() {
        reset()
    }

    /// Clears saved personal thresholds so sensitivity presets apply again.
    public func resetCalibration() {
        customCalibration = nil
        if case .idle = guidedCalibration {
            return
        }
        guidedCalibration = .idle
    }

    /// Starts the 3-step guided personal calibration (neutral -> nod -> shake), suppressing swipes until done.
    public func startGuidedCalibration() {
        reset()
        pendingGuidedNodPeak = 0
        guidedCalibration = .neutral(startTime: nil, yaws: [], pitches: [])
    }

    /// Cancels an active guided calibration without modifying any existing `customCalibration`.
    public func cancelGuidedCalibration() {
        guidedCalibration = .idle
        pendingGuidedNodPeak = 0
        ringBuffer.removeAll(keepingCapacity: false)
        nodPhase = .neutral
        cooldownUntil = nil
    }

    /// Processes a list of detected face samples at `timestamp`, selecting only the largest foreground face.
    public func process(samples: [HeadPoseSample], at timestamp: TimeInterval) -> HeadGestureClassifierOutput {
        guard let primary = Self.selectPrimaryFace(from: samples) else {
            return processNoFace(at: timestamp)
        }
        return process(primary)
    }

    /// Processes a frame where no valid face observation was available.
    public func processNoFace(at timestamp: TimeInterval) -> HeadGestureClassifierOutput {
        if firstMissingFaceTimestamp == nil {
            firstMissingFaceTimestamp = timestamp
        }

        let referenceTimestamp = lastValidTimestamp ?? firstMissingFaceTimestamp ?? timestamp
        if timestamp - referenceTimestamp > Self.noFaceTimeout {
            let activeGuided = guidedCalibration
            resetForLossOfTracking()
            inNoFaceState = true
            switch activeGuided {
            case .idle:
                break
            case .neutral, .nod, .shake:
                // Pause guided neutral collection until face returns without dropping the calibration flow.
                guidedCalibration = .neutral(startTime: nil, yaws: [], pitches: [])
            }
            return HeadGestureClassifierOutput(
                event: nil,
                status: .noFace,
                dyaw: 0,
                dpitch: 0,
                nodProgress: 0,
                isCooldown: activeGuidedStepIsActive,
                calibrationStep: currentGuidedStepSnapshot(at: timestamp)
            )
        }

        return currentIntermediateOutput(at: timestamp)
    }

    /// Processes a single head-pose sample and returns tracking status, smoothed deltas, and any detected gesture.
    public func process(_ sample: HeadPoseSample) -> HeadGestureClassifierOutput {
        guard sample.confidence >= Self.minimumConfidence,
              sample.boundingArea > 0,
              sample.yaw.isFinite,
              sample.pitch.isFinite else {
            return processNoFace(at: sample.timestamp)
        }

        firstMissingFaceTimestamp = nil
        inNoFaceState = false
        lastValidTimestamp = sample.timestamp

        if case .idle = guidedCalibration {
            // Continue into normal tracking pipeline.
        } else {
            return processGuidedCalibration(sample)
        }

        let exceedsAbsoluteYaw = abs(sample.yaw) > Self.lookAwayYawLimit
        let exceedsRelativeYaw: Bool
        if let baselineYaw {
            exceedsRelativeYaw = abs(sample.yaw - baselineYaw) > Self.lookAwayYawLimit
        } else {
            exceedsRelativeYaw = false
        }

        if exceedsAbsoluteYaw || exceedsRelativeYaw {
            if lookAwayStartTimestamp == nil {
                lookAwayStartTimestamp = sample.timestamp
            }
            if let start = lookAwayStartTimestamp, sample.timestamp - start >= Self.lookAwayHoldDuration {
                resetForLookAway()
                return HeadGestureClassifierOutput(event: nil, status: .pausedLookingAway, dyaw: 0, dpitch: 0)
            }
            // Brief wide turn (e.g. a vigorous head shake): pause oscillation trigger for this frame without wiping state.
            return currentIntermediateOutput()
        }

        lookAwayStartTimestamp = nil
        if isPausedLookingAway {
            isPausedLookingAway = false
        }

        if baselineYaw == nil || baselinePitch == nil {
            if calibrationStartTimestamp == nil {
                calibrationStartTimestamp = sample.timestamp
            }
            calibrationYaws.append(sample.yaw)
            calibrationPitches.append(sample.pitch)

            let start = calibrationStartTimestamp ?? sample.timestamp
            if sample.timestamp - start < Self.calibrationDuration - 1e-6 {
                return HeadGestureClassifierOutput(event: nil, status: .calibrating, dyaw: 0, dpitch: 0)
            }

            baselineYaw = Self.median(calibrationYaws)
            baselinePitch = Self.median(calibrationPitches)
            calibrationStartTimestamp = nil
            calibrationYaws.removeAll(keepingCapacity: false)
            calibrationPitches.removeAll(keepingCapacity: false)
        }

        let currentBaselineYaw = baselineYaw ?? sample.yaw
        let currentBaselinePitch = baselinePitch ?? sample.pitch

        let rawDyaw = sample.yaw - currentBaselineYaw
        let rawDpitch = sample.pitch - currentBaselinePitch

        if !hasSmoothedSample {
            smoothedDyaw = rawDyaw
            smoothedDpitch = rawDpitch
            hasSmoothedSample = true
        } else {
            smoothedDyaw = Self.emaAlpha * rawDyaw + (1.0 - Self.emaAlpha) * smoothedDyaw
            smoothedDpitch = Self.emaAlpha * rawDpitch + (1.0 - Self.emaAlpha) * smoothedDpitch
        }

        // Slowly adapt neutral baselines during idle posture without absorbing deliberate gestures or active nods.
        if nodPhase == .neutral,
           abs(rawDyaw) < Self.idleAdaptationThreshold,
           abs(rawDpitch) < Self.idleAdaptationThreshold,
           abs(smoothedDyaw) < Self.idleAdaptationThreshold,
           abs(smoothedDpitch) < Self.idleAdaptationThreshold {
            baselineYaw = (1.0 - Self.idleBaselineAlpha) * currentBaselineYaw + Self.idleBaselineAlpha * sample.yaw
            baselinePitch = (1.0 - Self.idleBaselineAlpha) * currentBaselinePitch + Self.idleBaselineAlpha * sample.pitch
        }

        let trackingStatus = HeadPoseStatus.tracking(dx: smoothedDyaw, dy: smoothedDpitch)

        if let cooldownUntil {
            if sample.timestamp < cooldownUntil {
                return HeadGestureClassifierOutput(
                    event: nil,
                    status: trackingStatus,
                    dyaw: smoothedDyaw,
                    dpitch: smoothedDpitch,
                    nodProgress: 0,
                    isCooldown: true
                )
            }
            self.cooldownUntil = nil
        }

        ringBuffer.append(BufferedSample(timestamp: sample.timestamp, dyaw: smoothedDyaw, dpitch: smoothedDpitch))
        let cutoff = sample.timestamp - max(sensitivity.window, sensitivity.nodSequenceWindow)
        ringBuffer.removeAll { $0.timestamp < cutoff }

        if evaluateShakeOscillation(at: sample.timestamp) {
            ringBuffer.removeAll(keepingCapacity: true)
            nodPhase = .neutral
            cooldownUntil = sample.timestamp + sensitivity.cooldown

            return HeadGestureClassifierOutput(
                event: .shakeNo,
                status: trackingStatus,
                dyaw: smoothedDyaw,
                dpitch: smoothedDpitch,
                nodProgress: 0,
                isCooldown: true
            )
        }

        if evaluateDoubleNod(at: sample.timestamp, dpitch: smoothedDpitch) {
            ringBuffer.removeAll(keepingCapacity: true)
            nodPhase = .neutral
            cooldownUntil = sample.timestamp + sensitivity.cooldown

            return HeadGestureClassifierOutput(
                event: .nodYes,
                status: trackingStatus,
                dyaw: smoothedDyaw,
                dpitch: smoothedDpitch,
                nodProgress: 2,
                isCooldown: true
            )
        }

        return HeadGestureClassifierOutput(
            event: nil,
            status: trackingStatus,
            dyaw: smoothedDyaw,
            dpitch: smoothedDpitch,
            nodProgress: currentNodProgress,
            isCooldown: false
        )
    }

    // MARK: - Helpers

    private var currentNodProgress: Int {
        switch nodPhase {
        case .neutral, .firstDip:
            return 0
        case .awaitingSecondDip, .secondDip:
            return 1
        }
    }

    private func evaluateShakeOscillation(at timestamp: TimeInterval) -> Bool {
        let shakeCutoff = timestamp - sensitivity.window
        let shakeSamples = ringBuffer.filter { $0.timestamp >= shakeCutoff }
        guard shakeSamples.count >= 3 else { return false }

        var maxYaw = -Double.infinity
        var minYaw = Double.infinity
        var maxPitch = -Double.infinity
        var minPitch = Double.infinity

        for entry in shakeSamples {
            if entry.dyaw > maxYaw { maxYaw = entry.dyaw }
            if entry.dyaw < minYaw { minYaw = entry.dyaw }
            if entry.dpitch > maxPitch { maxPitch = entry.dpitch }
            if entry.dpitch < minPitch { minPitch = entry.dpitch }
        }

        let yawSpan = maxYaw - minYaw
        let pitchSpan = maxPitch - minPitch

        // Allow asymmetric / slightly off-center shakes while rejecting one-way glances back to center.
        let shakeThreshold = effectiveShakeThreshold
        let minSideExcursion = shakeThreshold * 0.45
        let requiredSpan = shakeThreshold * 1.65

        let hasTwoSidedShake = minYaw <= -minSideExcursion
            && maxYaw >= minSideExcursion
            && yawSpan >= requiredSpan

        return hasTwoSidedShake && pitchSpan < yawSpan * 0.90
    }

    private func evaluateDoubleNod(at timestamp: TimeInterval, dpitch: Double) -> Bool {
        let threshold = effectiveNodThreshold

        switch nodPhase {
        case .neutral:
            // Require downward chin dip first (dpitch <= -threshold); chin-up-first does not start a nod.
            if dpitch <= -threshold {
                nodPhase = .firstDip(sign: -1.0, peakExcursion: abs(dpitch), startTime: timestamp)
            }
            return false

        case .firstDip(let sign, var peakExcursion, let startTime):
            if timestamp - startTime > Self.maxSingleDipDuration {
                nodPhase = .neutral
                return false
            }

            let signed = dpitch * sign
            if signed > peakExcursion {
                peakExcursion = signed
                nodPhase = .firstDip(sign: sign, peakExcursion: peakExcursion, startTime: startTime)
            }

            let requiredRebound = max(threshold * 0.45, peakExcursion * 0.45)
            if signed <= peakExcursion - requiredRebound {
                guard isPitchDominant(since: startTime, peakPitch: peakExcursion) else {
                    nodPhase = .neutral
                    return false
                }
                nodPhase = .awaitingSecondDip(sign: sign, completedAt: timestamp, anchorPitch: dpitch)
            }
            return false

        case .awaitingSecondDip(let sign, let completedAt, var anchorPitch):
            if timestamp - completedAt > sensitivity.nodSequenceWindow {
                nodPhase = .neutral
                return false
            }

            // Track further return toward neutral as the new anchor before the 2nd dip starts.
            if (dpitch - anchorPitch) * sign < 0 {
                anchorPitch = dpitch
                nodPhase = .awaitingSecondDip(sign: sign, completedAt: completedAt, anchorPitch: anchorPitch)
            }

            let relativeExcursion = (dpitch - anchorPitch) * sign
            let absoluteExcursion = dpitch * sign
            let secondDipTrigger = max(threshold * 0.85, 0.05)

            if relativeExcursion >= secondDipTrigger || absoluteExcursion >= threshold {
                let peak = max(relativeExcursion, absoluteExcursion)
                nodPhase = .secondDip(
                    sign: sign,
                    firstCompletedAt: completedAt,
                    anchorPitch: anchorPitch,
                    peakExcursion: peak,
                    startTime: timestamp
                )
            }
            return false

        case .secondDip(let sign, let firstCompletedAt, let anchorPitch, var peakExcursion, let startTime):
            if timestamp - firstCompletedAt > sensitivity.nodSequenceWindow ||
               timestamp - startTime > Self.maxSingleDipDuration {
                nodPhase = .neutral
                return false
            }

            let currentExcursion = max((dpitch - anchorPitch) * sign, dpitch * sign)
            if currentExcursion > peakExcursion {
                peakExcursion = currentExcursion
                nodPhase = .secondDip(
                    sign: sign,
                    firstCompletedAt: firstCompletedAt,
                    anchorPitch: anchorPitch,
                    peakExcursion: peakExcursion,
                    startTime: startTime
                )
            }

            let requiredSecondRebound = max(0.025, peakExcursion * 0.32)
            if currentExcursion <= peakExcursion - requiredSecondRebound {
                return isPitchDominant(since: startTime, peakPitch: peakExcursion)
            }
            return false
        }
    }

    private func isPitchDominant(since startTime: TimeInterval, peakPitch: Double) -> Bool {
        let recent = ringBuffer.filter { $0.timestamp >= startTime - 0.10 }
        let peakAbsYaw = recent.reduce(0.0) { max($0, abs($1.dyaw)) }
        return peakAbsYaw < max(peakPitch, effectiveNodThreshold) * Self.nodAxisIsolationRatio
    }

    private func processGuidedCalibration(_ sample: HeadPoseSample) -> HeadGestureClassifierOutput {
        switch guidedCalibration {
        case .idle:
            return currentIntermediateOutput()

        case .neutral(let startTime, var yaws, var pitches):
            let resolvedStart = startTime ?? sample.timestamp
            yaws.append(sample.yaw)
            pitches.append(sample.pitch)

            let elapsed = max(0, sample.timestamp - resolvedStart)
            if elapsed < Self.guidedNeutralDuration - 1e-6 {
                guidedCalibration = .neutral(startTime: resolvedStart, yaws: yaws, pitches: pitches)
                let progress = min(1.0, elapsed / Self.guidedNeutralDuration)
                return HeadGestureClassifierOutput(
                    event: nil,
                    status: .calibrating,
                    dyaw: 0,
                    dpitch: 0,
                    nodProgress: 0,
                    isCooldown: true,
                    calibrationStep: .neutral(progress: progress)
                )
            }

            baselineYaw = Self.median(yaws)
            baselinePitch = Self.median(pitches)
            smoothedDyaw = 0
            smoothedDpitch = 0
            hasSmoothedSample = false
            guidedCalibration = .nod(
                dipsCompleted: 0,
                inDip: false,
                currentDipPeak: 0.0,
                maxDipPeak: 0.0,
                dipStartTime: nil
            )

            return HeadGestureClassifierOutput(
                event: nil,
                status: .tracking(dx: 0, dy: 0),
                dyaw: 0,
                dpitch: 0,
                nodProgress: 0,
                isCooldown: true,
                calibrationStep: .nod(progress: 0.0, peakAmplitude: 0.0)
            )

        case .nod(var dipsCompleted, var inDip, var currentDipPeak, var maxDipPeak, var dipStartTime):
            updateSmoothedDeltas(for: sample)
            let dipAmount = -smoothedDpitch

            if !inDip {
                if dipAmount >= Self.guidedDipEntryThreshold {
                    inDip = true
                    currentDipPeak = dipAmount
                    dipStartTime = sample.timestamp
                }
            } else if let start = dipStartTime, sample.timestamp - start > Self.guidedMaxDipHoldDuration {
                inDip = false
                currentDipPeak = 0.0
                dipStartTime = nil
            } else {
                currentDipPeak = max(currentDipPeak, dipAmount)
                let reboundThreshold = max(0.025, currentDipPeak * 0.45)
                if dipAmount <= currentDipPeak - reboundThreshold {
                    dipsCompleted += 1
                    maxDipPeak = max(maxDipPeak, currentDipPeak)
                    inDip = false
                    currentDipPeak = 0.0
                    dipStartTime = nil
                }
            }

            if dipsCompleted >= 2 {
                pendingGuidedNodPeak = maxDipPeak
                guidedCalibration = .shake(
                    anchorYaw: smoothedDyaw,
                    minYaw: smoothedDyaw,
                    maxYaw: smoothedDyaw,
                    peakSpan: 0.0,
                    reversalDetectedAt: nil
                )
                return HeadGestureClassifierOutput(
                    event: nil,
                    status: .tracking(dx: smoothedDyaw, dy: smoothedDpitch),
                    dyaw: smoothedDyaw,
                    dpitch: smoothedDpitch,
                    nodProgress: 0,
                    isCooldown: true,
                    calibrationStep: .shake(progress: 0.0, peakSpan: 0.0)
                )
            }

            guidedCalibration = .nod(
                dipsCompleted: dipsCompleted,
                inDip: inDip,
                currentDipPeak: currentDipPeak,
                maxDipPeak: maxDipPeak,
                dipStartTime: dipStartTime
            )
            return HeadGestureClassifierOutput(
                event: nil,
                status: .tracking(dx: smoothedDyaw, dy: smoothedDpitch),
                dyaw: smoothedDyaw,
                dpitch: smoothedDpitch,
                nodProgress: 0,
                isCooldown: true,
                calibrationStep: .nod(progress: Double(dipsCompleted) / 2.0, peakAmplitude: maxDipPeak)
            )

        case .shake(let anchorYaw, var minYaw, var maxYaw, var peakSpan, var reversalDetectedAt):
            updateSmoothedDeltas(for: sample)
            minYaw = min(minYaw, smoothedDyaw)
            maxYaw = max(maxYaw, smoothedDyaw)
            peakSpan = max(peakSpan, maxYaw - minYaw)

            let movedLeft = (anchorYaw - minYaw) >= Self.guidedShakeSideThreshold
            let movedRight = (maxYaw - anchorYaw) >= Self.guidedShakeSideThreshold
            let hasFullSwing = movedLeft && movedRight && peakSpan >= Self.guidedShakeMinSpan

            if hasFullSwing {
                if reversalDetectedAt == nil {
                    reversalDetectedAt = sample.timestamp
                }
                let settleElapsed = sample.timestamp - (reversalDetectedAt ?? sample.timestamp)
                let settledTime = settleElapsed >= Self.guidedShakeSettleDuration - 1e-6
                let centeredBack = abs(smoothedDyaw - anchorYaw) <= Self.guidedShakeCenterTolerance

                if settledTime || centeredBack {
                    let nodPeak = pendingGuidedNodPeak
                    let calibration = PersonalHeadCalibration(
                        nodThreshold: min(0.16, max(0.065, nodPeak * 0.65)),
                        shakeThreshold: min(0.26, max(0.11, peakSpan * 0.38)),
                        calibratedAt: .now
                    )

                    customCalibration = calibration
                    pendingGuidedNodPeak = 0
                    guidedCalibration = .idle
                    ringBuffer.removeAll(keepingCapacity: true)
                    nodPhase = .neutral
                    cooldownUntil = nil

                    return HeadGestureClassifierOutput(
                        event: nil,
                        status: .tracking(dx: smoothedDyaw, dy: smoothedDpitch),
                        dyaw: smoothedDyaw,
                        dpitch: smoothedDpitch,
                        nodProgress: 0,
                        isCooldown: true,
                        calibrationStep: .completed(calibration)
                    )
                }
            }

            guidedCalibration = .shake(
                anchorYaw: anchorYaw,
                minYaw: minYaw,
                maxYaw: maxYaw,
                peakSpan: peakSpan,
                reversalDetectedAt: reversalDetectedAt
            )
            let progress: Double
            if reversalDetectedAt != nil {
                progress = 0.85
            } else if movedLeft || movedRight {
                progress = 0.45
            } else {
                progress = 0.0
            }
            return HeadGestureClassifierOutput(
                event: nil,
                status: .tracking(dx: smoothedDyaw, dy: smoothedDpitch),
                dyaw: smoothedDyaw,
                dpitch: smoothedDpitch,
                nodProgress: 0,
                isCooldown: true,
                calibrationStep: .shake(progress: progress, peakSpan: peakSpan)
            )
        }
    }

    private func updateSmoothedDeltas(for sample: HeadPoseSample) {
        let baseYaw = baselineYaw ?? sample.yaw
        let basePitch = baselinePitch ?? sample.pitch
        let rawDyaw = sample.yaw - baseYaw
        let rawDpitch = sample.pitch - basePitch

        if !hasSmoothedSample {
            smoothedDyaw = rawDyaw
            smoothedDpitch = rawDpitch
            hasSmoothedSample = true
        } else {
            smoothedDyaw = Self.emaAlpha * rawDyaw + (1.0 - Self.emaAlpha) * smoothedDyaw
            smoothedDpitch = Self.emaAlpha * rawDpitch + (1.0 - Self.emaAlpha) * smoothedDpitch
        }
    }

    private func currentGuidedStepSnapshot(at timestamp: TimeInterval?) -> HeadCalibrationStep {
        switch guidedCalibration {
        case .idle:
            return .idle
        case .neutral(let startTime, _, _):
            guard let startTime, let timestamp else { return .neutral(progress: 0) }
            return .neutral(progress: min(1.0, max(0, timestamp - startTime) / Self.guidedNeutralDuration))
        case .nod(let dipsCompleted, _, _, let maxDipPeak, _):
            return .nod(progress: Double(dipsCompleted) / 2.0, peakAmplitude: maxDipPeak)
        case .shake(let anchorYaw, let minYaw, let maxYaw, let peakSpan, let reversalDetectedAt):
            let progress: Double
            if reversalDetectedAt != nil {
                progress = 0.85
            } else if (anchorYaw - minYaw) >= Self.guidedShakeSideThreshold || (maxYaw - anchorYaw) >= Self.guidedShakeSideThreshold {
                progress = 0.45
            } else {
                progress = 0.0
            }
            return .shake(progress: progress, peakSpan: peakSpan)
        }
    }

    private func resetForLossOfTracking() {
        calibrationStartTimestamp = nil
        calibrationYaws.removeAll(keepingCapacity: false)
        calibrationPitches.removeAll(keepingCapacity: false)
        baselineYaw = nil
        baselinePitch = nil
        smoothedDyaw = 0
        smoothedDpitch = 0
        hasSmoothedSample = false
        ringBuffer.removeAll(keepingCapacity: false)
        nodPhase = .neutral
        lookAwayStartTimestamp = nil
        cooldownUntil = nil
        isPausedLookingAway = false
    }

    private func resetForLookAway() {
        resetForLossOfTracking()
        isPausedLookingAway = true
    }

    private var activeGuidedStepIsActive: Bool {
        if case .idle = guidedCalibration { return false }
        return true
    }

    private func currentIntermediateOutput(at timestamp: TimeInterval? = nil) -> HeadGestureClassifierOutput {
        let step = currentGuidedStepSnapshot(at: timestamp)
        if inNoFaceState {
            return HeadGestureClassifierOutput(
                event: nil,
                status: .noFace,
                dyaw: 0,
                dpitch: 0,
                nodProgress: 0,
                isCooldown: activeGuidedStepIsActive,
                calibrationStep: step
            )
        }
        if isPausedLookingAway {
            return HeadGestureClassifierOutput(
                event: nil,
                status: .pausedLookingAway,
                dyaw: 0,
                dpitch: 0,
                nodProgress: 0,
                isCooldown: activeGuidedStepIsActive,
                calibrationStep: step
            )
        }
        if baselineYaw != nil, baselinePitch != nil {
            return HeadGestureClassifierOutput(
                event: nil,
                status: .tracking(dx: smoothedDyaw, dy: smoothedDpitch),
                dyaw: smoothedDyaw,
                dpitch: smoothedDpitch,
                nodProgress: currentNodProgress,
                isCooldown: activeGuidedStepIsActive,
                calibrationStep: step
            )
        }
        return HeadGestureClassifierOutput(
            event: nil,
            status: .calibrating,
            dyaw: 0,
            dpitch: 0,
            nodProgress: 0,
            isCooldown: activeGuidedStepIsActive,
            calibrationStep: step
        )
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) * 0.5
        }
        return sorted[mid]
    }
}
