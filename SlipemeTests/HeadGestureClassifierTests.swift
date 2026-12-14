import Foundation
import Testing
@testable import Slipeme

@Suite("HeadGestureClassifier Tests")
struct HeadGestureClassifierTests {

    private let frameStep: TimeInterval = 1.0 / 30.0

    /// Feeds neutral frames over `duration` so the classifier finishes 0.40s calibration and enters `.tracking`.
    @discardableResult
    private func calibrate(
        _ classifier: HeadGestureClassifier,
        startTime: TimeInterval = 0,
        duration: TimeInterval = 0.45,
        yaw: Double = 0,
        pitch: Double = 0
    ) -> TimeInterval {
        var t = startTime
        let end = startTime + duration
        while t <= end + 1e-9 {
            _ = classifier.process(
                HeadPoseSample(timestamp: t, yaw: yaw, pitch: pitch, confidence: 0.95)
            )
            t += frameStep
        }
        return t
    }

    /// Runs a sequence of `(yaw, pitch)` poses for `framesPerPhase` frames each and returns all outputs.
    private func runPhases(
        _ classifier: HeadGestureClassifier,
        startTime: TimeInterval,
        phases: [(yaw: Double, pitch: Double, frames: Int)]
    ) -> (outputs: [HeadGestureClassifierOutput], nextTime: TimeInterval) {
        var t = startTime
        var outputs: [HeadGestureClassifierOutput] = []
        for phase in phases {
            for _ in 0..<phase.frames {
                let output = classifier.process(
                    HeadPoseSample(timestamp: t, yaw: phase.yaw, pitch: phase.pitch, confidence: 0.95)
                )
                outputs.append(output)
                t += frameStep
            }
        }
        return (outputs, t)
    }

    @Test("Sensitivity presets match exact spec thresholds, windows, and cooldowns")
    func sensitivityPresetsMatchSpec() {
        #expect(HeadGestureSensitivity.responsive.shakeThreshold == 0.14)
        #expect(HeadGestureSensitivity.responsive.nodThreshold == 0.11)
        #expect(HeadGestureSensitivity.responsive.window == 0.85)
        #expect(HeadGestureSensitivity.responsive.cooldown == 0.85)

        #expect(HeadGestureSensitivity.balanced.shakeThreshold == 0.19)
        #expect(HeadGestureSensitivity.balanced.nodThreshold == 0.14)
        #expect(HeadGestureSensitivity.balanced.window == 0.75)
        #expect(HeadGestureSensitivity.balanced.cooldown == 1.00)

        #expect(HeadGestureSensitivity.deliberate.shakeThreshold == 0.25)
        #expect(HeadGestureSensitivity.deliberate.nodThreshold == 0.19)
        #expect(HeadGestureSensitivity.deliberate.window == 0.70)
        #expect(HeadGestureSensitivity.deliberate.cooldown == 1.20)
    }

    @Test("Crisp pitch oscillation triggers .nodYes")
    func crispNodTriggersNodYes() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        let result = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.0, pitch: -0.28, frames: 5),
            (yaw: 0.0, pitch: 0.28, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 3)
        ])

        let events = result.outputs.compactMap(\.event)
        #expect(events == [.nodYes])
    }

    @Test("Crisp yaw oscillation triggers .shakeNo")
    func crispShakeTriggersShakeNo() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        let result = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.34, pitch: 0.0, frames: 5),
            (yaw: -0.34, pitch: 0.0, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 3)
        ])

        let events = result.outputs.compactMap(\.event)
        #expect(events == [.shakeNo])
    }

    @Test("Single glance or slow one-way turn without reversal returns nil")
    func singleGlanceWithoutReversalReturnsNil() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // One-way turn left within look-away limit and hold without swinging positive
        let result = runPhases(classifier, startTime: t1, phases: [
            (yaw: -0.15, pitch: 0.0, frames: 4),
            (yaw: -0.32, pitch: 0.0, frames: 8),
            (yaw: -0.35, pitch: 0.0, frames: 8),
            (yaw: 0.0, pitch: 0.0, frames: 8)
        ])

        #expect(result.outputs.compactMap(\.event).isEmpty)
        if case .tracking = result.outputs.last?.status {
            // Expected tracking state
        } else {
            Issue.record("Expected tracking status after single non-lookaway turn")
        }
    }

    @Test("Diagonal oscillation is rejected by axis isolation")
    func diagonalMotionRejectedByAxisIsolation() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // Equal amplitude oscillation on both yaw and pitch exceeds 0.65 isolation ratio
        let result = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.34, pitch: 0.32, frames: 5),
            (yaw: -0.34, pitch: -0.32, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])

        #expect(result.outputs.compactMap(\.event).isEmpty)
    }

    @Test("Look-away > 0.61 rad enters .pausedLookingAway and resets oscillation buffer")
    func lookAwayPausesAndResetsBuffer() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // Half-shake positive excursion before looking away
        let halfShake = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.34, pitch: 0.0, frames: 4)
        ])
        #expect(halfShake.outputs.compactMap(\.event).isEmpty)

        // Turn past 0.61 rad look-away threshold
        let lookAwayOutput = classifier.process(
            HeadPoseSample(timestamp: halfShake.nextTime, yaw: 0.72, pitch: 0.0, confidence: 0.95)
        )
        #expect(lookAwayOutput.event == nil)
        #expect(lookAwayOutput.status == .pausedLookingAway)

        // Returning forward requires fresh 0.40s calibration
        let returnStart = halfShake.nextTime + frameStep
        let firstBack = classifier.process(
            HeadPoseSample(timestamp: returnStart, yaw: 0.0, pitch: 0.0, confidence: 0.95)
        )
        #expect(firstBack.status == .calibrating)

        let t2 = calibrate(classifier, startTime: returnStart + frameStep)

        // Only a negative swing after recalibration must NOT pair with the pre-look-away positive swing
        let postReturn = runPhases(classifier, startTime: t2, phases: [
            (yaw: -0.34, pitch: 0.0, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 5)
        ])
        #expect(postReturn.outputs.compactMap(\.event).isEmpty)
    }

    @Test("Low confidence gates frames and >0.5s missing face enters .noFace and resets")
    func lowConfidenceAndNoFaceTimeout() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // Brief low-confidence frames (< 0.70) within 0.50s should not immediately trigger .noFace
        let briefDrop = classifier.process(
            HeadPoseSample(timestamp: t1 + 0.20, yaw: 0.40, pitch: 0.40, confidence: 0.50)
        )
        #expect(briefDrop.event == nil)
        #expect(briefDrop.status != .noFace)

        // After > 0.50s since last valid frame, enters .noFace and resets calibration
        let lostFace = classifier.process(
            HeadPoseSample(timestamp: t1 + 0.55, yaw: 0.0, pitch: 0.0, confidence: 0.40)
        )
        #expect(lostFace.event == nil)
        #expect(lostFace.status == .noFace)

        // Next valid frame restarts calibration
        let recovered = classifier.process(
            HeadPoseSample(timestamp: t1 + 0.60, yaw: 0.0, pitch: 0.0, confidence: 0.95)
        )
        #expect(recovered.status == .calibrating)
    }

    @Test("Multiple faces select largest foreground boundingArea and ignore bystanders")
    func multipleFacesSelectPrimaryForegroundFace() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        var t: TimeInterval = 0

        // Calibrate with steady primary face (area 0.35) and bystander (area 0.04)
        while t <= 0.45 {
            let primary = HeadPoseSample(timestamp: t, yaw: 0.0, pitch: 0.0, confidence: 0.95, boundingArea: 0.35)
            let bystander = HeadPoseSample(timestamp: t, yaw: 0.0, pitch: 0.0, confidence: 0.98, boundingArea: 0.04)
            _ = classifier.process(samples: [bystander, primary], at: t)
            t += frameStep
        }

        // Bystander shakes vigorously while primary foreground face stays still -> nil
        var events: [HeadGestureEvent] = []
        let bystanderOscillations: [Double] = [0.4, 0.4, 0.4, 0.4, -0.4, -0.4, -0.4, -0.4]
        for bYaw in bystanderOscillations {
            let primary = HeadPoseSample(timestamp: t, yaw: 0.0, pitch: 0.0, confidence: 0.95, boundingArea: 0.35)
            let bystander = HeadPoseSample(timestamp: t, yaw: bYaw, pitch: 0.0, confidence: 0.98, boundingArea: 0.04)
            let out = classifier.process(samples: [bystander, primary], at: t)
            if let event = out.event { events.append(event) }
            t += frameStep
        }
        #expect(events.isEmpty)

        // Primary foreground face nods while bystander stays still -> .nodYes
        let primaryNods: [Double] = [-0.28, -0.28, -0.28, -0.28, -0.28, 0.28, 0.28, 0.28, 0.28, 0.28]
        for pPitch in primaryNods {
            let primary = HeadPoseSample(timestamp: t, yaw: 0.0, pitch: pPitch, confidence: 0.95, boundingArea: 0.35)
            let bystander = HeadPoseSample(timestamp: t, yaw: 0.0, pitch: 0.0, confidence: 0.98, boundingArea: 0.04)
            let out = classifier.process(samples: [bystander, primary], at: t)
            if let event = out.event { events.append(event) }
            t += frameStep
        }
        #expect(events == [.nodYes])
    }

    @Test("Gestures inside 1.0s balanced cooldown are suppressed, then re-enabled afterward")
    func cooldownSuppressesSecondTrigger() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // First nod triggers .nodYes
        var t = t1
        var triggerTime: TimeInterval?
        let firstNodPitches: [Double] = [-0.28, -0.28, -0.28, -0.28, -0.28, 0.28, 0.28, 0.28, 0.28, 0.28]
        for p in firstNodPitches {
            let out = classifier.process(HeadPoseSample(timestamp: t, yaw: 0.0, pitch: p, confidence: 0.95))
            if out.event == .nodYes {
                triggerTime = t
                break
            }
            t += frameStep
        }
        #expect(triggerTime != nil)
        let firedAt = triggerTime ?? t

        // Second nod completely inside the 1.00s cooldown window must be suppressed
        let insideCooldown = runPhases(classifier, startTime: firedAt + frameStep, phases: [
            (yaw: 0.0, pitch: 0.0, frames: 3),
            (yaw: 0.0, pitch: -0.30, frames: 5),
            (yaw: 0.0, pitch: 0.30, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(insideCooldown.nextTime - firedAt < HeadGestureSensitivity.balanced.cooldown)
        #expect(insideCooldown.outputs.compactMap(\.event).isEmpty)

        // After 1.00s cooldown expires, a fresh nod triggers again
        let afterCooldownStart = firedAt + HeadGestureSensitivity.balanced.cooldown + 0.05
        let postCooldown = runPhases(classifier, startTime: afterCooldownStart, phases: [
            (yaw: 0.0, pitch: -0.28, frames: 5),
            (yaw: 0.0, pitch: 0.28, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 3)
        ])
        #expect(postCooldown.outputs.compactMap(\.event) == [.nodYes])
    }

    @Test("Gradual posture drift is absorbed by idle baseline adaptation without triggering")
    func postureDriftAbsorbedWithoutTriggering() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        var t = calibrate(classifier, yaw: 0.0, pitch: 0.0)

        // Slowly slouch/drift pitch by 0.001 rad/frame (~0.03 rad/s) for 6 seconds -> 0.18 rad total drift
        var currentPitch = 0.0
        var events: [HeadGestureEvent] = []
        for _ in 0..<180 {
            currentPitch += 0.001
            let out = classifier.process(
                HeadPoseSample(timestamp: t, yaw: 0.0, pitch: currentPitch, confidence: 0.95)
            )
            if let event = out.event { events.append(event) }
            t += frameStep
        }

        // Drift back slowly the opposite way
        for _ in 0..<180 {
            currentPitch -= 0.001
            let out = classifier.process(
                HeadPoseSample(timestamp: t, yaw: 0.0, pitch: currentPitch, confidence: 0.95)
            )
            if let event = out.event { events.append(event) }
            t += frameStep
        }

        #expect(events.isEmpty)
    }

    @Test("HandsFreeSourceMode and resolveActiveSource prefer AirPods in auto when connected and fall back to camera")
    func handsFreeSourceResolutionAndMetadata() {
        #expect(HandsFreeSourceMode.auto.title == "Auto (AirPods → Camera)")
        #expect(HandsFreeSourceMode.auto.shortTitle == "Auto")
        #expect(HandsFreeSourceMode.airPodsOnly.shortTitle == "AirPods")
        #expect(HandsFreeSourceMode.cameraOnly.shortTitle == "Camera")

        #expect(ActiveTrackingSource.airPods.label == "AirPods")
        #expect(ActiveTrackingSource.airPods.symbolName == "airpodspro")
        #expect(ActiveTrackingSource.camera.label == "Camera")
        #expect(ActiveTrackingSource.camera.symbolName == "camera")

        // Auto prefers AirPods when available & connected, otherwise falls back to Camera
        #expect(
            HeadPoseCaptureService.resolveActiveSource(
                mode: .auto,
                airPodsConnected: true,
                airPodsAvailable: true
            ) == .airPods
        )
        #expect(
            HeadPoseCaptureService.resolveActiveSource(
                mode: .auto,
                airPodsConnected: false,
                airPodsAvailable: true
            ) == .camera
        )
        #expect(
            HeadPoseCaptureService.resolveActiveSource(
                mode: .auto,
                airPodsConnected: true,
                airPodsAvailable: false
            ) == .camera
        )

        // Explicit modes ignore connection status
        #expect(
            HeadPoseCaptureService.resolveActiveSource(
                mode: .airPodsOnly,
                airPodsConnected: false,
                airPodsAvailable: false
            ) == .airPods
        )
        #expect(
            HeadPoseCaptureService.resolveActiveSource(
                mode: .cameraOnly,
                airPodsConnected: true,
                airPodsAvailable: true
            ) == .camera
        )
    }
}
