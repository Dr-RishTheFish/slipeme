import Foundation
import Testing
@testable import Slipeme

@Suite("HeadGestureClassifier Tests")
struct HeadGestureClassifierTests {

    private let frameStep: TimeInterval = 1.0 / 30.0

    /// Feeds neutral frames over `duration` so the classifier finishes 0.40s baseline calibration and enters `.tracking`.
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

    /// Runs a sequence of `(yaw, pitch)` poses for `frames` frames each and returns all outputs.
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

    @Test("Sensitivity presets match exact Double-Nod and Shake parameters")
    func sensitivityPresetsMatchSpec() {
        #expect(HeadGestureSensitivity.responsive.shakeThreshold == 0.12)
        #expect(HeadGestureSensitivity.responsive.nodThreshold == 0.055)
        #expect(HeadGestureSensitivity.responsive.window == 0.90)
        #expect(HeadGestureSensitivity.responsive.cooldown == 0.95)

        #expect(HeadGestureSensitivity.balanced.shakeThreshold == 0.16)
        #expect(HeadGestureSensitivity.balanced.nodThreshold == 0.075)
        #expect(HeadGestureSensitivity.balanced.window == 0.80)
        #expect(HeadGestureSensitivity.balanced.cooldown == 1.15)

        #expect(HeadGestureSensitivity.deliberate.shakeThreshold == 0.21)
        #expect(HeadGestureSensitivity.deliberate.nodThreshold == 0.105)
        #expect(HeadGestureSensitivity.deliberate.window == 0.75)
        #expect(HeadGestureSensitivity.deliberate.cooldown == 1.35)
    }

    @Test("Double-nod requires downward-first dip, advances nodProgress == 1, triggers .nodYes, and rejects chin-up-first")
    func doubleNodDownwardFirstAndChinUpRejection() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // Chin-up first (+pitch) must NOT start a nod or emit nodProgress == 1
        let chinUpFirst = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.0, pitch: 0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(chinUpFirst.outputs.compactMap(\.event).isEmpty)
        #expect(chinUpFirst.outputs.allSatisfy { $0.nodProgress == 0 })

        // First downward dip + rebound enters awaitingSecondDip (nodProgress == 1) without firing
        let firstDip = runPhases(classifier, startTime: chinUpFirst.nextTime, phases: [
            (yaw: 0.0, pitch: -0.16, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(firstDip.outputs.compactMap(\.event).isEmpty)
        #expect(firstDip.outputs.contains { $0.nodProgress == 1 })

        // Second downward dip + rebound completes double-nod -> .nodYes with nodProgress == 2
        let secondDip = runPhases(classifier, startTime: firstDip.nextTime, phases: [
            (yaw: 0.0, pitch: -0.16, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        let nodOutputs = secondDip.outputs.filter { $0.event == .nodYes }
        #expect(nodOutputs.count == 1)
        #expect(nodOutputs.first?.nodProgress == 2)
        #expect(nodOutputs.first?.isCooldown == true)
    }

    @Test("Off-center & tilted shake triggers .shakeNo while one-way glance and diagonal motion are rejected")
    func offCenterTiltedShakeAndRejections() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // One-way glance to the right and back to center -> nil (does not cross negative excursion)
        let oneWayGlance = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.30, pitch: 0.0, frames: 6),
            (yaw: 0.0, pitch: 0.0, frames: 6)
        ])
        #expect(oneWayGlance.outputs.compactMap(\.event).isEmpty)

        // Equal-amplitude diagonal motion (pitchSpan >= yawSpan * 0.90) -> rejected
        let diagonal = runPhases(classifier, startTime: oneWayGlance.nextTime, phases: [
            (yaw: 0.28, pitch: 0.28, frames: 5),
            (yaw: -0.28, pitch: -0.28, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 5)
        ])
        #expect(diagonal.outputs.compactMap(\.event).isEmpty)

        // Off-center shake (-0.14 to +0.26) with slight vertical tilt (pitchSpan < yawSpan * 0.90) -> .shakeNo
        let tiltedShake = runPhases(classifier, startTime: diagonal.nextTime + 0.90, phases: [
            (yaw: -0.16, pitch: 0.05, frames: 4),
            (yaw: 0.28, pitch: -0.05, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 3)
        ])
        #expect(tiltedShake.outputs.compactMap(\.event) == [.shakeNo])
    }

    @Test("Sustained look-away (0.92 rad >= 0.40s) pauses while brief wide excursion does not")
    func sustainedLookAwayVsBriefExcursion() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // Brief wide yaw (> 0.92 rad for ~0.20s < 0.40s) should NOT enter .pausedLookingAway
        let briefWide = runPhases(classifier, startTime: t1, phases: [
            (yaw: 1.02, pitch: 0.0, frames: 6)
        ])
        #expect(briefWide.outputs.allSatisfy { $0.status != .pausedLookingAway })

        let backToCenter = classifier.process(
            HeadPoseSample(timestamp: briefWide.nextTime, yaw: 0.0, pitch: 0.0, confidence: 0.95)
        )
        if case .tracking = backToCenter.status {
            // Expected to remain in tracking without recalibrating
        } else {
            Issue.record("Expected brief wide turn < 0.40s to preserve tracking status")
        }

        // Sustained look-away (> 0.92 rad held >= 0.40s) enters .pausedLookingAway and resets
        let sustained = runPhases(classifier, startTime: briefWide.nextTime + frameStep, phases: [
            (yaw: 1.05, pitch: 0.0, frames: 15)
        ])
        #expect(sustained.outputs.last?.status == .pausedLookingAway)
        #expect(sustained.outputs.compactMap(\.event).isEmpty)

        // Returning forward requires fresh calibration
        let returned = classifier.process(
            HeadPoseSample(timestamp: sustained.nextTime, yaw: 0.0, pitch: 0.0, confidence: 0.95)
        )
        #expect(returned.status == .calibrating)
    }

    @Test("Low confidence gates frames and >0.5s missing face enters .noFace and resets")
    func lowConfidenceAndNoFaceTimeout() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        let briefDrop = classifier.process(
            HeadPoseSample(timestamp: t1 + 0.20, yaw: 0.40, pitch: 0.40, confidence: 0.50)
        )
        #expect(briefDrop.event == nil)
        #expect(briefDrop.status != .noFace)

        let lostFace = classifier.process(
            HeadPoseSample(timestamp: t1 + 0.55, yaw: 0.0, pitch: 0.0, confidence: 0.40)
        )
        #expect(lostFace.event == nil)
        #expect(lostFace.status == .noFace)

        let recovered = classifier.process(
            HeadPoseSample(timestamp: t1 + 0.60, yaw: 0.0, pitch: 0.0, confidence: 0.95)
        )
        #expect(recovered.status == .calibrating)
    }

    @Test("Multiple faces select largest foreground boundingArea and ignore bystanders")
    func multipleFacesSelectPrimaryForegroundFace() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        var t: TimeInterval = 0

        while t <= 0.45 {
            let primary = HeadPoseSample(timestamp: t, yaw: 0.0, pitch: 0.0, confidence: 0.95, boundingArea: 0.35)
            let bystander = HeadPoseSample(timestamp: t, yaw: 0.0, pitch: 0.0, confidence: 0.98, boundingArea: 0.04)
            _ = classifier.process(samples: [bystander, primary], at: t)
            t += frameStep
        }

        var events: [HeadGestureEvent] = []
        let bystanderOscillations: [Double] = [0.35, 0.35, 0.35, 0.35, -0.35, -0.35, -0.35, -0.35]
        for bYaw in bystanderOscillations {
            let primary = HeadPoseSample(timestamp: t, yaw: 0.0, pitch: 0.0, confidence: 0.95, boundingArea: 0.35)
            let bystander = HeadPoseSample(timestamp: t, yaw: bYaw, pitch: 0.0, confidence: 0.98, boundingArea: 0.04)
            let out = classifier.process(samples: [bystander, primary], at: t)
            if let event = out.event { events.append(event) }
            t += frameStep
        }
        #expect(events.isEmpty)

        let primaryDoubleNod: [Double] = [
            -0.16, -0.16, -0.16, -0.16, 0.0, 0.0, 0.0, 0.0,
            -0.16, -0.16, -0.16, -0.16, 0.0, 0.0, 0.0, 0.0
        ]
        for pPitch in primaryDoubleNod {
            let primary = HeadPoseSample(timestamp: t, yaw: 0.0, pitch: pPitch, confidence: 0.95, boundingArea: 0.35)
            let bystander = HeadPoseSample(timestamp: t, yaw: 0.0, pitch: 0.0, confidence: 0.98, boundingArea: 0.04)
            let out = classifier.process(samples: [bystander, primary], at: t)
            if let event = out.event { events.append(event) }
            t += frameStep
        }
        #expect(events == [.nodYes])
    }

    @Test("Gestures inside 1.15s balanced cooldown are suppressed, then re-enabled afterward")
    func cooldownSuppressesSecondTrigger() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        let firstDoubleNod = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.0, pitch: -0.16, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4),
            (yaw: 0.0, pitch: -0.16, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        let firstTrigger = firstDoubleNod.outputs.first { $0.event == .nodYes }
        #expect(firstTrigger != nil)

        // Second double-nod inside 1.15s cooldown must be suppressed with isCooldown == true
        let insideCooldown = runPhases(classifier, startTime: firstDoubleNod.nextTime, phases: [
            (yaw: 0.0, pitch: -0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4),
            (yaw: 0.0, pitch: -0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(insideCooldown.outputs.compactMap(\.event).isEmpty)
        #expect(insideCooldown.outputs.allSatisfy { $0.isCooldown })

        // After cooldown expires, a fresh double-nod triggers again
        let afterCooldownStart = firstDoubleNod.nextTime + HeadGestureSensitivity.balanced.cooldown + 0.10
        let postCooldown = runPhases(classifier, startTime: afterCooldownStart, phases: [
            (yaw: 0.0, pitch: -0.16, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4),
            (yaw: 0.0, pitch: -0.16, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(postCooldown.outputs.compactMap(\.event) == [.nodYes])
    }

    @Test("Gradual posture drift is absorbed by idle baseline adaptation without triggering")
    func postureDriftAbsorbedWithoutTriggering() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        var t = calibrate(classifier, yaw: 0.0, pitch: 0.0)

        var currentPitch = 0.0
        var events: [HeadGestureEvent] = []
        for _ in 0..<240 {
            currentPitch += 0.0005
            let out = classifier.process(
                HeadPoseSample(timestamp: t, yaw: 0.0, pitch: currentPitch, confidence: 0.95)
            )
            if let event = out.event { events.append(event) }
            t += frameStep
        }

        for _ in 0..<240 {
            currentPitch -= 0.0005
            let out = classifier.process(
                HeadPoseSample(timestamp: t, yaw: 0.0, pitch: currentPitch, confidence: 0.95)
            )
            if let event = out.event { events.append(event) }
            t += frameStep
        }

        #expect(events.isEmpty)
    }

    @Test("3-step guided calibration produces personal thresholds, overrides defaults, and suppresses swipes")
    func guidedCalibrationFlowAndCustomThresholds() throws {
        let classifier = HeadGestureClassifier(sensitivity: .deliberate)
        #expect(classifier.effectiveNodThreshold == HeadGestureSensitivity.deliberate.nodThreshold)
        #expect(classifier.effectiveShakeThreshold == HeadGestureSensitivity.deliberate.shakeThreshold)

        classifier.startGuidedCalibration()
        var t: TimeInterval = 0
        var allOutputs: [HeadGestureClassifierOutput] = []

        // Step 1: Neutral pose for 0.85s (>= 0.80s) at slight offset baseline (0.04, -0.02)
        while t <= 0.85 {
            let out = classifier.process(
                HeadPoseSample(timestamp: t, yaw: 0.04, pitch: -0.02, confidence: 0.95)
            )
            allOutputs.append(out)
            t += frameStep
        }
        #expect(allOutputs.contains {
            if case .neutral = $0.calibrationStep { return true }
            return false
        })

        // Step 2: Nod phase for 1.65s (>= 1.60s) with gentle ~0.070 dip (relative to -0.02 baseline)
        var sawNodStep = false
        let nodEnd = t + 1.65
        var nodFrame = 0
        while t <= nodEnd {
            let pitchDelta: Double = (nodFrame >= 5 && nodFrame < 14) ? -0.075 : 0.0
            let out = classifier.process(
                HeadPoseSample(timestamp: t, yaw: 0.04, pitch: -0.02 + pitchDelta, confidence: 0.95)
            )
            allOutputs.append(out)
            if case .nod = out.calibrationStep { sawNodStep = true }
            nodFrame += 1
            t += frameStep
        }
        #expect(sawNodStep)

        // Step 3: Shake phase for 1.65s (>= 1.60s) with gentle +-0.14 yaw swing
        var sawShakeStep = false
        var completedCalibration: PersonalHeadCalibration?
        let shakeEnd = t + 1.75
        var shakeFrame = 0
        while t <= shakeEnd {
            let yawDelta: Double
            if shakeFrame >= 5 && shakeFrame < 14 {
                yawDelta = -0.15
            } else if shakeFrame >= 16 && shakeFrame < 25 {
                yawDelta = 0.15
            } else {
                yawDelta = 0.0
            }
            let out = classifier.process(
                HeadPoseSample(timestamp: t, yaw: 0.04 + yawDelta, pitch: -0.02, confidence: 0.95)
            )
            allOutputs.append(out)
            if case .shake = out.calibrationStep { sawShakeStep = true }
            if case .completed(let cal) = out.calibrationStep {
                completedCalibration = cal
                t += frameStep
                break
            }
            shakeFrame += 1
            t += frameStep
        }
        #expect(sawShakeStep)
        let savedCal = try #require(completedCalibration)
        #expect(classifier.customCalibration == savedCal)

        // Calibration movements MUST NEVER emit a swipe event and must keep isCooldown == true
        #expect(allOutputs.compactMap(\.event).isEmpty)
        #expect(allOutputs.allSatisfy { $0.isCooldown })

        // Personal thresholds should override deliberate defaults (0.105 / 0.21) with gentler personalized thresholds
        #expect(savedCal.nodThreshold >= 0.035 && savedCal.nodThreshold < HeadGestureSensitivity.deliberate.nodThreshold)
        #expect(savedCal.shakeThreshold >= 0.08 && savedCal.shakeThreshold < HeadGestureSensitivity.deliberate.shakeThreshold)
        #expect(classifier.effectiveNodThreshold == savedCal.nodThreshold)
        #expect(classifier.effectiveShakeThreshold == savedCal.shakeThreshold)

        // Verify a subtle double-nod (~0.060 pitch dip, smaller than deliberate 0.105!) now triggers .nodYes
        let subtleNod = runPhases(classifier, startTime: t, phases: [
            (yaw: 0.04, pitch: -0.02 - 0.070, frames: 4),
            (yaw: 0.04, pitch: -0.02, frames: 4),
            (yaw: 0.04, pitch: -0.02 - 0.070, frames: 4),
            (yaw: 0.04, pitch: -0.02, frames: 4)
        ])
        #expect(subtleNod.outputs.compactMap(\.event) == [.nodYes])

        // Canceling an in-progress calibration preserves customCalibration; resetCalibration clears it
        classifier.startGuidedCalibration()
        classifier.cancelGuidedCalibration()
        #expect(classifier.customCalibration == savedCal)

        classifier.resetCalibration()
        #expect(classifier.customCalibration == nil)
        #expect(classifier.effectiveNodThreshold == HeadGestureSensitivity.deliberate.nodThreshold)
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
