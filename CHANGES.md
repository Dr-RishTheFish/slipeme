# Slipeme (macOS) — Changelog

## Latest Update: Guided Personal Calibration, AirPods Gyro Pitch Assist & Top Camera Overlay

### Core Gesture Engine (`Slipeme/Models/`)
- **`Slipeme/Models/HeadGestureClassifier.swift`**
  - Added `PersonalHeadCalibration` (`nodThreshold`, `shakeThreshold`, `calibratedAt`) and `HeadCalibrationStep` (`.idle`, `.neutral(progress:)`, `.nod(progress:peakAmplitude:)`, `.shake(progress:peakSpan:)`, `.completed(PersonalHeadCalibration)`).
  - Added `calibrationStep` (`HeadCalibrationStep`, default `.idle`) and `isCooldown` / `nodProgress` state outputs to `HeadGestureClassifierOutput`.
  - Updated `HeadGestureClassifier` with `customCalibration: PersonalHeadCalibration?`, `effectiveNodThreshold` / `effectiveShakeThreshold` overrides, and 3-step guided calibration (`startGuidedCalibration()`, `cancelGuidedCalibration()`, `resetCalibration()`, `recenter()`):
    - `0.80s` neutral baseline capture -> `1.60s` nod dip capture -> `1.60s` shake span capture -> computes `PersonalHeadCalibration` (`nodThreshold` clamped `[0.035, 0.14]`, `shakeThreshold` clamped `[0.08, 0.24]`) while returning `event: nil` and `isCooldown: true` so calibration movements never trigger swipes.
  - Tuned Double-Nod downward-first detection (`nodThreshold`: Responsive `0.055`, Balanced `0.075`, Deliberate `0.105`; `nodSequenceWindow`: `1.45s` / `1.30s` / `1.15s`), tilt-tolerant two-sided Shake (`shakeThreshold`: `0.12` / `0.16` / `0.21`; `pitchSpan < yawSpan * 0.90`), and sustained look-away gating (`0.92 rad` held `>= 0.40s`).
  - Added `HandsFreeSourceMode` (`.auto`, `.airPodsOnly`, `.cameraOnly`) and `ActiveTrackingSource` (`.none`, `.airPods`, `.camera`).
- **`Slipeme/Models/HeadPoseCaptureService.swift`**
  - Added `CoreMotion` AirPods gyro tracking (`AirPodsMotionWorker` with `CMHeadphoneMotionManager` + `CMHeadphoneMotionManagerDelegate`), gyro pitch phase-lead assist (`relative.pitch + clamp(motion.rotationRate.x * 0.025, -0.05, 0.05)`), `HandsFreeSourceMode` switching, `resolveActiveSource(mode:airPodsConnected:airPodsAvailable:)`, and `relativeAngles(current:reference:)`.
  - Added per-source `UserDefaults` persistence for `PersonalHeadCalibration` (`"com.slipeme.calibration.camera"`, `"com.slipeme.calibration.airpods"`).
  - Exposed `calibrationStep`, `activeCalibration`, `nodProgress`, `isReadyForGesture`, `previewSession`, `faceMapping`, `startGuidedCalibration()`, `cancelGuidedCalibration()`, `resetCalibration()`, and `recenterPose()`, propagating calibration and recentering across both `AirPodsMotionWorker` and `CameraCaptureWorker`.

### Studio UI (`Slipeme/Views/`)
- **`Slipeme/Views/ContentView.swift`**
  - Moved `CameraFaceMappingOverlayCard` to `.topTrailing` (`.padding(.top, 10)`, `.padding(.trailing, 16)`) of `mainStage` so bottom deck controls, keyboard hints, and cards remain unobstructed.
  - Added `HandsFreeCalibrationOverlay` presentation when `headPoseService.calibrationStep != .idle`, and updated `shouldPauseHandsFree` so guided calibration runs even when `filteredDeck.isEmpty`.
  - Wired `@AppStorage("handsFreeSourceMode")` and `.environment(headPoseService)` on `mainStage`.
- **`Slipeme/Views/HandsFreeViews.swift`**
  - Kept `CameraFaceMappingOverlayCard` at compact 4:3 (`144x108`, without a bottom telemetry bar) featuring the `READY` / `WAIT…` / `NOD 1/2` corner badge, Vision face-mapping overlay, `scope` Calibrate button, and hide/show toggle.
  - Added Calibration controls (`"Personal profile active"` / `"Using preset defaults"`, `Calibrate…`, `Recenter`, `Reset`) and **Tracking Source** (`Auto` / `AirPods` / `Camera`) picker inside `HandsFreeToolbarControl` popover.
  - Added a 1-tap inline `Calibrate` button and active `AirPods` / `Camera` badge to `HandsFreeDeckBanner`.
  - Added `HandsFreeCalibrationOverlay` and `HandsFreeCalibrationCard` for the 3-step Neutral -> Nod -> Shake -> Calibrated workflow.

### Packaging & Tests (`project.yml`, `SlipemeTests/`)
- **`project.yml`**: Added `INFOPLIST_KEY_NSCameraUsageDescription` and `INFOPLIST_KEY_NSMotionUsageDescription`, regenerated `Slipeme.xcodeproj` (`xcodegen generate`), deployed Release build to `/Applications/Slipeme.app`.
- **`SlipemeTests/HeadGestureClassifierTests.swift`**: Updated for Double-Nod (`nodProgress == 1` & chin-up rejection), off-center/tilted shake vs glance/diagonal rejection, sustained look-away (`0.92 rad >= 0.40s`), cooldown suppression, 3-step guided calibration (`startGuidedCalibration()`, threshold override, swipe suppression, cancel/reset), and `HandsFreeSourceMode` / `resolveActiveSource(...)`.
- **Verification**: `xcodebuild test` passed **22/22 tests across 3 suites** (`Deck Next-Wave Features Tests`, `HeadGestureClassifier Tests`, `SmartDeckAnalyzer, SessionStore & DeckViewModel Tests`) in `0.189s`; Release build (`** BUILD SUCCEEDED **`) verified with `codesign --verify --deep --strict` and clean launch at `/Applications/Slipeme.app`.
