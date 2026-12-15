# Slipeme (macOS) — Changelog

## v2.0.0 (Build 2) — Gesture-Gated Calibration, Calmer Sensitivity & DMG Release

### Core Gesture Engine (`Slipeme/Models/`)
- **`Slipeme/Models/HeadGestureClassifier.swift`**
  - **Calmer Sensitivity Presets (~20% calmer) & Cooldowns**:
    - `.responsive`: `nodThreshold = 0.070`, `shakeThreshold = 0.14`, `cooldown = 1.00s`
    - `.balanced`: `nodThreshold = 0.095`, `shakeThreshold = 0.18`, `cooldown = 1.25s`
    - `.deliberate`: `nodThreshold = 0.130`, `shakeThreshold = 0.24`, `cooldown = 1.45s`
  - **Gesture-Gated 3-Step Calibration (replaces timed `.nod`/`.shake` windows)**:
    - Step 1 (`.neutral`): collects `0.80s` neutral baseline (`yaw`/`pitch`).
    - Step 2 (`.nod`): waits indefinitely until `dipsCompleted >= 2` real chin dips (`-smoothedDpitch >= 0.050` entry with rebound, `> 0.90s` look-down timeout reset, `progress = Double(dipsCompleted) / 2.0`).
    - Step 3 (`.shake`): waits indefinitely until a full two-sided swing (`anchorYaw - minYaw >= 0.08`, `maxYaw - anchorYaw >= 0.08`, `peakSpan >= 0.18`) plus `0.25s` settle or `<= 0.07` return near `anchorYaw` (`progress: 0.0 -> 0.45 -> 0.85 -> .completed`).
    - Calibrated floor/ceiling clamping: `nodThreshold = min(0.16, max(0.065, nodPeak * 0.65))`, `shakeThreshold = min(0.26, max(0.11, peakSpan * 0.38))`.
    - Suppresses swipe triggers (`event: nil`, `isCooldown: true`) throughout calibration.
  - Added `PersonalHeadCalibration`, `HeadCalibrationStep`, `HandsFreeSourceMode`, and `ActiveTrackingSource`.
- **`Slipeme/Models/HeadPoseCaptureService.swift`**
  - Preserves active `calibrationStep` cleanly across pause/unpause (`setPaused(true)` / `setPaused(false)`) and runs the updated classifier across both `CameraCaptureWorker` and `AirPodsMotionWorker`.
  - Added per-source `UserDefaults` persistence (`"com.slipeme.calibration.camera"`, `"com.slipeme.calibration.airpods"`), AirPods gyro pitch phase-lead assist (`relative.pitch + clamp(motion.rotationRate.x * 0.025, -0.05, 0.05)`), `HandsFreeSourceMode` switching, `resolveActiveSource(...)`, and `relativeAngles(...)`.

### Studio UI (`Slipeme/Views/`)
- **`Slipeme/Views/ContentView.swift`**
  - Moved `CameraFaceMappingOverlayCard` to `.topTrailing` (`.padding(.top, 10)`, `.padding(.trailing, 16)`) of `mainStage` so bottom action buttons and cards stay unobstructed.
  - Presented `HandsFreeCalibrationOverlay` when `headPoseService.calibrationStep != .idle` and allowed calibration to stay unpaused even when `filteredDeck.isEmpty`.
- **`Slipeme/Views/HandsFreeViews.swift`**
  - Updated `sensitivitySubtitle(for:)` in `HandsFreeToolbarControl`:
    - `.responsive`: `"Subtle double-nod (~4.5°) · ~8° shake"`
    - `.balanced`: `"Natural double-nod (~6°) · ~11° shake"`
    - `.deliberate`: `"Intentional double-nod (~8°) · ~14° shake"`
  - Updated `HandsFreeCalibrationCard` real-time gesture prompts (`"1 of 2 nods detected — dip once more!"`, `"Great! Now swing the other way"`, `"Got it — centering…"`) and `.completed` summary with `"Redo"` and `"Done"`.
  - Kept compact 4:3 `CameraFaceMappingOverlayCard` (`144x108`), `HandsFreeToolbarControl` Calibration/Tracking Source popover controls, and 1-tap `Calibrate` button in `HandsFreeDeckBanner`.

### Packaging & Tests (`project.yml`, `SlipemeTests/`)
- **`project.yml`**: Set `MARKETING_VERSION: "2.0.0"`, `CURRENT_PROJECT_VERSION: "2"`, `INFOPLIST_KEY_NSCameraUsageDescription`, and `INFOPLIST_KEY_NSMotionUsageDescription`.
- **`SlipemeTests/HeadGestureClassifierTests.swift`**: Updated for v2.0.0 thresholds/cooldowns, 4.0s indefinite wait checks during `.nod` and `.shake`, calibrated floor clamping (`>= 0.065` nod, `>= 0.11` shake), Double-Nod/Shake/look-away rules, and AirPods/Camera source resolution.
- **Verification**:
  - `xcodebuild test`: **22/22 tests across 3 suites passed** (`Deck Next-Wave Features Tests` 5/5, `HeadGestureClassifier Tests` 10/10, `SmartDeckAnalyzer, SessionStore & DeckViewModel Tests` 7/7) in `0.170s`.
  - Release build (`** BUILD SUCCEEDED **`) installed to `/Applications/Slipeme.app` (`CFBundleShortVersionString = "2.0.0"`, `CFBundleVersion = "2"`).
  - Created and verified `build/Slipeme-2.0.0-macOS.dmg` (`hdiutil verify` valid, `SHA-256` recorded in `build/SHA256SUMS.txt`).
