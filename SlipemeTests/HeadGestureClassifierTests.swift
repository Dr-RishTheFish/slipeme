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

    @Test("Sensitivity presets match exact v2.0 Double-Nod and Shake parameters")
    func sensitivityPresetsMatchSpec() {
        #expect(HeadGestureSensitivity.responsive.shakeThreshold == 0.14)
        #expect(HeadGestureSensitivity.responsive.nodThreshold == 0.070)
        #expect(HeadGestureSensitivity.responsive.window == 0.90)
        #expect(HeadGestureSensitivity.responsive.cooldown == 1.00)

        #expect(HeadGestureSensitivity.balanced.shakeThreshold == 0.18)
        #expect(HeadGestureSensitivity.balanced.nodThreshold == 0.095)
        #expect(HeadGestureSensitivity.balanced.window == 0.80)
        #expect(HeadGestureSensitivity.balanced.cooldown == 1.25)

        #expect(HeadGestureSensitivity.deliberate.shakeThreshold == 0.24)
        #expect(HeadGestureSensitivity.deliberate.nodThreshold == 0.130)
        #expect(HeadGestureSensitivity.deliberate.window == 0.75)
        #expect(HeadGestureSensitivity.deliberate.cooldown == 1.45)
    }

    @Test("Double-nod requires downward-first dip, advances nodProgress == 1, triggers .nodYes, and rejects chin-up-first")
    func doubleNodDownwardFirstAndChinUpRejection() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // Chin-up first (+pitch) must NOT start a nod or emit nodProgress == 1
        let chinUpFirst = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.0, pitch: 0.20, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(chinUpFirst.outputs.compactMap(\.event).isEmpty)
        #expect(chinUpFirst.outputs.allSatisfy { $0.nodProgress == 0 })

        // First downward dip + rebound enters awaitingSecondDip (nodProgress == 1) without firing
        let firstDip = runPhases(classifier, startTime: chinUpFirst.nextTime, phases: [
            (yaw: 0.0, pitch: -0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(firstDip.outputs.compactMap(\.event).isEmpty)
        #expect(firstDip.outputs.contains { $0.nodProgress == 1 })

        // Second downward dip + rebound completes double-nod -> .nodYes with nodProgress == 2
        let secondDip = runPhases(classifier, startTime: firstDip.nextTime, phases: [
            (yaw: 0.0, pitch: -0.18, frames: 4),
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
            (yaw: 0.32, pitch: 0.0, frames: 6),
            (yaw: 0.0, pitch: 0.0, frames: 6)
        ])
        #expect(oneWayGlance.outputs.compactMap(\.event).isEmpty)

        // Equal-amplitude diagonal motion (pitchSpan >= yawSpan * 0.90) -> rejected
        let diagonal = runPhases(classifier, startTime: oneWayGlance.nextTime, phases: [
            (yaw: 0.30, pitch: 0.30, frames: 5),
            (yaw: -0.30, pitch: -0.30, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 5)
        ])
        #expect(diagonal.outputs.compactMap(\.event).isEmpty)

        // Off-center shake (-0.18 to +0.30) with slight vertical tilt (pitchSpan < yawSpan * 0.90) -> .shakeNo
        let tiltedShake = runPhases(classifier, startTime: diagonal.nextTime + 0.90, phases: [
            (yaw: -0.18, pitch: 0.05, frames: 4),
            (yaw: 0.32, pitch: -0.05, frames: 4),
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
            -0.18, -0.18, -0.18, -0.18, 0.0, 0.0, 0.0, 0.0,
            -0.18, -0.18, -0.18, -0.18, 0.0, 0.0, 0.0, 0.0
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

    @Test("Gestures inside 1.25s balanced cooldown are suppressed, then re-enabled afterward")
    func cooldownSuppressesSecondTrigger() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        let firstDoubleNod = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.0, pitch: -0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4),
            (yaw: 0.0, pitch: -0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        let firstTrigger = firstDoubleNod.outputs.first { $0.event == .nodYes }
        #expect(firstTrigger != nil)

        // Second double-nod inside 1.25s cooldown must be suppressed with isCooldown == true
        let insideCooldown = runPhases(classifier, startTime: firstDoubleNod.nextTime, phases: [
            (yaw: 0.0, pitch: -0.20, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4),
            (yaw: 0.0, pitch: -0.20, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(insideCooldown.outputs.compactMap(\.event).isEmpty)
        #expect(insideCooldown.outputs.allSatisfy { $0.isCooldown })

        // After cooldown expires, a fresh double-nod triggers again
        let afterCooldownStart = firstDoubleNod.nextTime + HeadGestureSensitivity.balanced.cooldown + 0.10
        let postCooldown = runPhases(classifier, startTime: afterCooldownStart, phases: [
            (yaw: 0.0, pitch: -0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4),
            (yaw: 0.0, pitch: -0.18, frames: 4),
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

    @Test("Gesture-gated guided calibration waits indefinitely during .nod/.shake and clamps personal floors")
    func gestureGatedCalibrationWaitsAndClampsFloors() throws {
        let classifier = HeadGestureClassifier(sensitivity: .deliberate)
        classifier.startGuidedCalibration()

        var t: TimeInterval = 0
        var allOutputs: [HeadGestureClassifierOutput] = []

        // Step 1: Neutral pose for 0.85s (>= 0.80s) at slight baseline offset (0.04, -0.02)
        while t <= 0.85 {
            let out = classifier.process(
                HeadPoseSample(timestamp: t, yaw: 0.04, pitch: -0.02, confidence: 0.95)
            )
            allOutputs.append(out)
            t += frameStep
        }

        // Step 2 (.nod): Feeding 4.0s of neutral frames MUST keep calibration in .nod(progress: 0.0) indefinitely!
        let idleNodEnd = t + 4.0
        var lastIdleNodOut: HeadGestureClassifierOutput?
        while t <= idleNodEnd {
            let out = classifier.process(
                HeadPoseSample(timestamp: t, yaw: 0.04, pitch: -0.02, confidence: 0.95)
            )
            allOutputs.append(out)
            lastIdleNodOut = out
            t += frameStep
        }
        #expect(lastIdleNodOut?.calibrationStep == .nod(progress: 0.0, peakAmplitude: 0.0))

        // 1st gentle dip (~0.070) + rebound -> stays in .nod with progress == 0.5
        let firstCalDip = runPhases(classifier, startTime: t, phases: [
            (yaw: 0.04, pitch: -0.02 - 0.080, frames: 5),
            (yaw: 0.04, pitch: -0.02, frames: 5)
        ])
        allOutputs.append(contentsOf: firstCalDip.outputs)
        t = firstCalDip.nextTime
        if case .nod(let progress, let peak) = firstCalDip.outputs.last?.calibrationStep {
            #expect(progress == 0.5)
            #expect(peak >= 0.050)
        } else {
            Issue.record("Expected .nod(progress: 0.5) after 1st nod dip")
        }

        // 2nd gentle dip + rebound -> transitions cleanly to .shake(progress: 0.0)
        let secondCalDip = runPhases(classifier, startTime: t, phases: [
            (yaw: 0.04, pitch: -0.02 - 0.080, frames: 5),
            (yaw: 0.04, pitch: -0.02, frames: 5)
        ])
        allOutputs.append(contentsOf: secondCalDip.outputs)
        t = secondCalDip.nextTime
        #expect(secondCalDip.outputs.contains {
            if case .shake(let progress, _) = $0.calibrationStep { return progress == 0.0 }
            return false
        })

        // Step 3 (.shake): Feeding 4.0s of neutral frames MUST keep calibration in .shake(progress: 0.0) indefinitely!
        let idleShakeEnd = t + 4.0
        var lastIdleShakeOut: HeadGestureClassifierOutput?
        while t <= idleShakeEnd {
            let out = classifier.process(
                HeadPoseSample(timestamp: t, yaw: 0.04, pitch: -0.02, confidence: 0.95)
            )
            allOutputs.append(out)
            lastIdleShakeOut = out
            t += frameStep
        }
        if case .shake(let progress, _) = lastIdleShakeOut?.calibrationStep {
            #expect(progress == 0.0)
        } else {
            Issue.record("Expected calibration to remain in .shake(progress: 0.0) during 4.0s idle")
        }

        // Perform a real two-sided left-right shake (>= 0.08 each side, >= 0.18 span) + brief settle
        var completedCal: PersonalHeadCalibration?
        let shakeSchedule: [(yaw: Double, frames: Int)] = [
            (0.04 - 0.12, 6),
            (0.04 + 0.12, 6),
            (0.04, 15)
        ]
        for segment in shakeSchedule where completedCal == nil {
            for _ in 0..<segment.frames {
                let out = classifier.process(
                    HeadPoseSample(timestamp: t, yaw: segment.yaw, pitch: -0.02, confidence: 0.95)
                )
                allOutputs.append(out)
                t += frameStep
                if case .completed(let cal) = out.calibrationStep {
                    completedCal = cal
                    break
                }
            }
        }
        let savedCal = try #require(completedCal)
        #expect(classifier.customCalibration == savedCal)

        // Floor clamping: nod >= 0.065 (<= 0.16), shake >= 0.11 (<= 0.26)
        #expect(savedCal.nodThreshold >= 0.065 && savedCal.nodThreshold <= 0.16)
        #expect(savedCal.shakeThreshold >= 0.11 && savedCal.shakeThreshold <= 0.26)
        #expect(savedCal.nodThreshold < HeadGestureSensitivity.deliberate.nodThreshold)
        #expect(savedCal.shakeThreshold < HeadGestureSensitivity.deliberate.shakeThreshold)

        // Calibration never emits swipe events and stays in cooldown
        #expect(allOutputs.compactMap(\.event).isEmpty)
        #expect(allOutputs.allSatisfy { $0.isCooldown })

        // Verify subtle double-nod below deliberate threshold (0.130) now triggers via personal threshold
        let subtleNod = runPhases(classifier, startTime: t + 0.05, phases: [
            (yaw: 0.04, pitch: -0.02 - 0.095, frames: 4),
            (yaw: 0.04, pitch: -0.02, frames: 4),
            (yaw: 0.04, pitch: -0.02 - 0.095, frames: 4),
            (yaw: 0.04, pitch: -0.02, frames: 4)
        ])
        #expect(subtleNod.outputs.compactMap(\.event) == [.nodYes])

        // Cancel preserves saved calibration; reset clears it back to preset defaults
        classifier.startGuidedCalibration()
        classifier.cancelGuidedCalibration()
        #expect(classifier.customCalibration == savedCal)

        classifier.resetCalibration()
        #expect(classifier.customCalibration == nil)
        #expect(classifier.effectiveNodThreshold == HeadGestureSensitivity.deliberate.nodThreshold)
        #expect(classifier.effectiveShakeThreshold == HeadGestureSensitivity.deliberate.shakeThreshold)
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
