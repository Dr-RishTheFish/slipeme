# Slipeme — AI & Developer Context Handoff

> **Project Root:** `/Users/rishthefish/Downloads/slipeme`  
> **Installed App:** `/Applications/Slipeme.app` (`com.slipeme.app`)  
> **Platform / Language:** macOS 15.0+, Swift 6.0, SwiftUI + AppKit (zero external dependencies)  
> **Project Generator:** XcodeGen (`project.yml` -> `Slipeme.xcodeproj`)

---

## 1. What Slipeme Is & How It Was Built

**Slipeme** is a native macOS folder-cleaning app designed around a tactile, spring-physics swipe card deck. Instead of browsing Finder lists, the user selects or drops any folder (e.g., `~/Downloads`) and rapidly triages files one card at a time—prioritizing likely clutter first—using trackpad swipes, mouse drags, keyboard shortcuts, or hands-free head gestures.

### Development History (3 Iterative Waves)
1. **Wave 1 — Core App & Studio UI:**
   - Built `Slipeme` from scratch using Swift 6 `@Observable` state, `SmartDeckAnalyzer` clutter scoring, `SessionStore` per-folder kept memory, `QLThumbnailGenerator` previews, Directory "Folder Peek", native `QLPreviewPanel` QuickLook, and a safe `TrashQueueSheet` staging items before calling `FileManager.default.trashItem`.
   - Configured `project.yml` via `xcodegen`, generated a custom `AppIcon.appiconset`, and disabled App Sandbox (`ENABLE_APP_SANDBOX: NO`) so users can clean any folder cleanly.
2. **Wave 2 — Hands-Free Head Gesture Mode (Camera + AirPods CoreMotion):**
   - Added on-device `AVFoundation` (`640x480` on a dedicated serial queue) + Apple `Vision` (`VNDetectFaceRectanglesRequest`) head-pose tracking AND native `CoreMotion` (`CMHeadphoneMotionManager` + `CMHeadphoneMotionManagerDelegate`) AirPods gyro head-tracking with zero webcam preview clutter.
   - Built a pure unit-testable `HeadGestureClassifier` state machine (`0.4s` neutral calibration, EMA smoothing, sliding-window nod/shake oscillation detection, axis isolation, `> 0.61 rad` look-away auto-pause, largest-face bystander filtering, and `Responsive`/`Balanced`/`Deliberate` presets), plus `HandsFreeSourceMode` (`.auto`, `.airPodsOnly`, `.cameraOnly`) that automatically prefers Spatial AirPods when connected and falls back cleanly to FaceTime camera.
   - Wired toolbar **Hands-Free** pill + active source glyph (`airpodspro` / `camera`) + sensitivity/source/`Invert Mapping` popover, explicit card prompt (`"Trash this file? · Nod Yes (←) · Shake No (→)"`), 2D reactive tilt dot, and `250ms` preview flash before card fly-off.
   - An independent iPhone sibling project lives in the ignored `Slipeme-iOS/` subfolder (`Dr-RishTheFish/slipeme-ios`).
3. **Wave 3 — Next-Wave Fluidity & Intelligence:**
   - Added **Two-Finger Trackpad Fluid Swipe** (`NSEvent.scrollWheel` with `isDirectionInvertedFromDevice` and `momentumPhase` gating), **Progressive Red/Green Card Tint & Glow**, and **Force Touch Trackpad Haptics**.
   - Added **Quick Reveal in Finder** (`R` / `⌘⇧R` / card footer button), **Smart Filter Chips + Animated Reclaim Meter**, **Pairwise Archive Actions** (`Keep "<folder>/" & Stage .zip`), **Reversible Quick Move Drawer** (`M` / `↓` with collision-safe moving and `⌘Z` undo), and **Inline PDF (`PDFKit`) & Audio/Video (`AVFoundation`) Peek**.

### Execution Methodology
All three waves were built using parallel `/swarm` worker specialization with strict file-ownership boundaries (`core-engine`, `studio-ui`, `deck-gestures-ui`, `qa-packager`) and verified end-to-end with `xcodegen`, `swiftc -typecheck -swift-version 6`, and `xcodebuild test`.

---

## 2. Build, Test, and Packaging Commands

> **Important:** `Slipeme.xcodeproj` is generated from `project.yml`. Whenever you add or remove files, regenerate the project before building.

```bash
# 1. Regenerate Xcode project from project.yml
cd /Users/rishthefish/Downloads/slipeme
xcodegen generate

# 2. Run all unit tests (22 tests across 3 Swift Testing suites)
xcodebuild -project /Users/rishthefish/Downloads/slipeme/Slipeme.xcodeproj \
  -scheme Slipeme \
  -destination 'platform=macOS' \
  -derivedDataPath /Users/rishthefish/Downloads/slipeme/build \
  test

# 3. Build Release & reinstall /Applications/Slipeme.app
xcodebuild -project /Users/rishthefish/Downloads/slipeme/Slipeme.xcodeproj \
  -scheme Slipeme \
  -configuration Release \
  -derivedDataPath /Users/rishthefish/Downloads/slipeme/build \
  build

rm -rf /Applications/Slipeme.app
cp -R /Users/rishthefish/Downloads/slipeme/build/Build/Products/Release/Slipeme.app /Applications/Slipeme.app
```

---

## 3. Architecture & Complete Codebase Map

### Project Configuration & Assets
| File | Purpose |
|---|---|
| `project.yml` | XcodeGen spec (`macOS 15.0`, `SWIFT_VERSION: 6.0`, `com.slipeme.app`, `ENABLE_APP_SANDBOX: NO`, `INFOPLIST_KEY_NSCameraUsageDescription`, `INFOPLIST_KEY_NSMotionUsageDescription`, `Slipeme` + `SlipemeTests` targets). |
| `Slipeme/Slipeme.entitlements` | App entitlements (`com.apple.security.app-sandbox = false`). |
| `Slipeme/Assets.xcassets/` | `AppIcon.appiconset` (16px–1024px icons) and `AccentColor.colorset`. |
| `Slipeme/SlipemeApp.swift` | `@main` SwiftUI entry point (`WindowGroup`, `.windowStyle(.hiddenTitleBar)`, `.windowToolbarStyle(.unified)`, `880x680` default) and `⌘O` / `⌘Z` menu commands. |

---

### Models (`Slipeme/Models/`)
| File | Lines | Key Symbols & Responsibilities |
|---|---|---|
| `FileItem.swift` | 190 | `ClutterSignal` (`.installer`, `.archiveWithExtractedFolder`, `.duplicateName`, `.largeFile`, `.staleFile` with labels, SF Symbols, priority weights); `DeckFilter` (`.all`, `.installers`, `.duplicates`, `.archives`, `.large`, `.stale`); `FileItem` (`url`, `name`, `fileExtension`, `sizeBytes`, `modifiedDate`, `isDirectory`, `folderPeekItems`, `clutterSignals`, `priorityScore`, `pairedFolderURL`, `pairedFolderName`, `formattedSize`, `formattedAge`). |
| `SmartDeckAnalyzer.swift` | 285 | `FileEntry` + `SmartDeckAnalyzer`. Scans immediate non-hidden folder contents (`analyzeFolder(at:now:)`), summarizes directory byte totals and up to 4 visible `folderPeekItems`, runs pure `analyze(entries:now:)`, matches archive stems to sibling extracted directories (`pairedFolderURL`/`pairedFolderName`), detects `(1)` / `copy` duplicates, `.dmg`/`.pkg` installers, `>= 100 MB` large files, and `> 30d` stale files, then sorts by `priorityScore` desc, `sizeBytes` desc, `name` asc. |
| `SessionStore.swift` | 115 | Thread-safe `@unchecked Sendable` persistence backed by `UserDefaults` (`NSLock`-guarded). Tracks per-folder kept file signatures (`path -> modifiedDate.timeIntervalSince1970`) via `isKept`, `markKept`, `unmarkKept`, `resetFolder`, `keptCount`, plus up to 3 recent custom move destinations via `recentMoveFolders()` and `recordMoveFolder(_:)`. |
| `HeadGestureClassifier.swift` | 403+ | Pure Swift 6 state machine (no camera/motion imports). Defines `HeadPoseSample`, `HeadGestureEvent` (`.nodYes`, `.shakeNo`), `HeadGestureSensitivity` (`.responsive`, `.balanced`, `.deliberate`), `HandsFreeSourceMode` (`.auto`, `.airPodsOnly`, `.cameraOnly`), `ActiveTrackingSource` (`.none`, `.airPods`, `.camera`), `HeadPoseStatus`, `HeadGestureClassifierOutput`, and `HeadGestureClassifier`. |
| `HeadPoseCaptureService.swift` | — | `@MainActor @Observable` service unifying `CMHeadphoneMotionManager` (`CoreMotion` AirPods attitude via `multiply(byInverseOf: startingPose)`) and `AVFoundation` + `Vision` (`VNDetectFaceRectanglesRequest`) fallback. Automatically picks AirPods when connected in `.auto` mode and tears down both sensors cleanly on `stop()`. |

---

### ViewModel (`Slipeme/ViewModels/`)
| File | Lines | Key Symbols & Responsibilities |
|---|---|---|
| `DeckViewModel.swift` | 536 | `@MainActor @Observable final class DeckViewModel`. Manages `selectedFolderURL`, `deck`, `activeFilter`, `filteredDeck`, `keptItems`, `stagedForTrash`, `skippedItems`, `movedItems`, `showTrashQueue`, `showQuickMoveDrawer`, `quickLookURL`, `isScanning`, `isCommittingTrash`, `lastError`, `recentMoveDestinations`, `totalReviewedAndPendingBytes`, `reclaimedFraction`, and `progressText`. Implements `loadFolder(_:)`, `swipeLeft(_:)`, `swipeRight(_:)`, `swipeUp(_:)`, `revealInFinder(_:)`, `keepPairedFolderAndStageArchive(_:)`, `moveItem(_:to:)` (collision-safe naming + recent folder recording), `undo()` (reverses swipes, paired archive actions, AND filesystem moves), `restoreFromQueue(_:)`, `commitTrash()`, and `resetKeptForCurrentFolder()`. |

---

### Views (`Slipeme/Views/`)
| File | Lines | Key Symbols & Responsibilities |
|---|---|---|
| `ContentView.swift` | 711 | `FolderPicker` (`NSOpenPanel`), `VisualEffectBackground` (`NSVisualEffectView`), and `ContentView`. Renders top toolbar (folder picker pill, progress counter, Reset Kept button, `HandsFreeToolbarControl`, Trash Queue pill with animated Reclaim Meter fill), `Smart Filter Chips` bar, hairline reclaim progress strip, drag-and-drop onboarding with `Downloads`/`Desktop`/`Documents` quick chips, filtered-empty & completion summaries, and `HeadPoseCaptureService` active/modal/empty lifecycle pausing. |
| `SwipeDeckView.swift` | 794 | `SwipeDeckView` + `DeckActionButton`. Renders 3-card spring stack from `viewModel.filteredDeck`, handles mouse `DragGesture`, `TrackpadSwipeMonitor` 2-finger swipes, Force Touch `NSHapticFeedbackManager` threshold detents, progressive Red/Green wash + `2pt` glowing border, `REMOVE`/`KEEP`/`SKIP` stamps, `250ms` `HeadGestureEvent` preview flash (`NOD: REMOVE` / `SHAKE: KEEP` + inverted modes), `HandsFreeDeckBanner`, local `NSEvent` key monitor (`←`, `→`, `↑`, `↓`/`M`, `R`/`⌘⇧R`, `Space`), and `QuickMoveDrawer` sheet. |
| `FileCardView.swift` | 350 | `FileCardView` (`420x440` `.regularMaterial` card) + `SignalFlowLayout`. Displays `InlinePreviewView` for PDFs/audio/video, Folder Peek preview for directories, `QLThumbnailGenerator` / `NSWorkspace` icon fallback for all other files, `ClutterSignal` micro-pills, `"Keep \"<folder>/\" & Stage .ext"` pairwise button when `pairedFolderName != nil`, SF Mono metadata line, and Finder reveal button. |
| `InlinePreviewView.swift` | 503 | `InlinePreviewKind`, `InlinePreviewView`, `InlinePDFPeekView`, `PDFDocumentRenderer`, `InlineMediaPeekView`, `MediaScrubBar`, `AVPlayerLayerView`, and `InlineMediaController`. Async `PDFKit` page rendering with `< 1 / N >` stepper; `AVPlayer` video/audio playback with scrub bar and automatic teardown on card change/disappear. |
| `TrackpadSwipeHelper.swift` | 152 | `@MainActor final class TrackpadSwipeMonitor`. Monitors local `.scrollWheel` events when main window is key and unlocked; ignores `momentumPhase != []`; normalizes horizontal delta via `isDirectionInvertedFromDevice`; locks horizontal axis (`abs(dx) > abs(dy) * 1.2 && abs(dx) > 6`); triggers `onChanged` / `onEnded` / `onCancelled`. |
| `QuickMoveDrawer.swift` | 422 | `QuickMoveDrawer` sheet. Lists built-in destinations (`Documents`, `Pictures`, `Desktop`, `Applications`), up to 3 `recentMoveDestinations`, and `"Choose Folder…"`, with `1`–`7` keyboard shortcut badges and local key handler (`Esc` cancels). |
| `HandsFreeViews.swift` | 334 | `HandsFreeToolbarControl` (toolbar pill with status dot + popover for `HeadGestureSensitivity` & `Invert Mapping` `@AppStorage` settings + camera permission helper) and `HandsFreeDeckBanner` (prompt pill + 2D reactive tilt dot + calibrating/paused/no-face captions). |
| `TrashQueueSheet.swift` | 175 | `TrashQueueSheet` showing staged items, reclaimed bytes summary, per-item `Restore`, and `"Move X Items to Trash"` confirmation. |
| `QuickLookHelper.swift` | 114 | `@MainActor final class QuickLookCoordinator` (`QLPreviewPanelDataSource`, `QLPreviewPanelDelegate`) coordinating `Space` QuickLook previews synced to the top card. |

---

### Unit Tests (`SlipemeTests/` — 22 Tests, All Passing)
| File | Lines | Coverage |
|---|---|---|
| `SmartDeckAnalyzerTests.swift` | 338 | Duplicate naming patterns, `.dmg`/`.pkg` installers, archive + extracted sibling folder, hidden-file filtering, priority sort order, pure `analyze(entries:now:)`, `SessionStore` persistence/reset, and `DeckViewModel` swipe/undo/restore transitions (7 tests). |
| `HeadGestureClassifierTests.swift` | 301 | Sensitivity presets, crisp nod (`.nodYes`), crisp shake (`.shakeNo`), single glance rejection, diagonal axis-isolation, `> 0.61 rad` look-away pause + buffer reset, low confidence & `> 0.5s` no-face timeout, largest-face primary selection, `1.0s` cooldown suppression, and idle posture drift absorption (10 tests). |
| `DeckFeaturesTests.swift` | 281 | `DeckFilter` matching/counts & `reclaimedFraction`, `pairedFolderURL`/`pairedFolderName`, `keepPairedFolderAndStageArchive(_:)` + `undo()`, collision-safe `moveItem(_:to:)` (`Notes 2.txt`) + `undo()`, and `SessionStore.recentMoveFolders()` cap at 3 (5 tests). |

---

## 4. Key Conventions & Gotchas for Future AIs
- **Swift 6 Concurrency:** The project compiles with `SWIFT_VERSION: "6.0"` strict concurrency. Keep `Models/` `Sendable` / `@MainActor` clean and isolate background `AVCaptureSession`, `PDFDocument`, and `FileManager` work properly.
- **No App Sandbox:** `ENABLE_APP_SANDBOX` is `NO` (`Slipeme.entitlements`) intentionally so users can freely clean `~/Downloads`, move files across arbitrary folders, and reveal/trash items without sandbox bookmark deadlocks. If you ever enable sandboxing for App Store distribution, add security-scoped bookmarks (`startAccessingSecurityScopedResource`) and `com.apple.security.device.camera`.
- **Keyboard Event Monitors:** `SwipeDeckView`, `QuickMoveDrawer`, and `TrackpadSwipeMonitor` all install local `NSEvent` monitors—always clean them up in `onDisappear` / `stop()` and guard on modal sheet state (`!showTrashQueue`, `!showQuickMoveDrawer`) and key window status.
- **Keep `project.yml` as Source of Truth:** Always update `project.yml` (rather than editing `.pbxproj` manually) and run `xcodegen generate`.
