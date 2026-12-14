![Slipeme: Native macOS Swipe-to-Clean File Studio](docs/images/cover.jpg)

<div align="center">

<img src="docs/images/icon.png" width="76" height="76" alt="Slipeme app icon" />

# Slipeme

**Card-based file cleaning for macOS — swipe left to remove, swipe right to keep, nod or shake hands-free.**

[![Platform: macOS 15+](https://img.shields.io/badge/macOS-15.0%2B-111827?style=flat-square)](https://github.com/Dr-RishTheFish/slipeme)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Tests: 22 Passing](https://img.shields.io/badge/Tests-22%20Passing-16A34A?style=flat-square)](#running-tests)
[![iOS Sibling](https://img.shields.io/badge/iPhone-Slipeme--iOS-0A84FF?style=flat-square)](https://github.com/Dr-RishTheFish/slipeme-ios)
[![License: MIT](https://img.shields.io/badge/License-MIT-374151?style=flat-square)](LICENSE)

[Privacy and safe use](PRIVACY.md) · [License](LICENSE)

</div>

---

Your `Downloads` folder shouldn't look like a digital landfill. **Slipeme** is a lightweight, native **SwiftUI + AppKit** macOS app that turns folder cleanup into a calm, fast card deck. Drop any folder in, triage the biggest clutter first, preview PDFs and media inline, file keepers away cleanly, and review the **Trash Queue** before confirming removal.

---

## Highlights

- **Fluid Two-Finger Trackpad Swipes** — Direct 1:1 horizontal finger tracking via `NSEvent.scrollWheel` (`isDirectionInvertedFromDevice`-aware) with momentum gating so one flick never sweeps multiple cards.
- **Progressive Tint & Force Touch Haptics** — Cards wash smoothly into coral red (`REMOVE`) or emerald green (`KEEP`) with a `2pt` glowing border and fire a crisp Force Touch trackpad detent as you cross the commit threshold.
- **Smart Clutter Prioritization & Filter Chips** — Surfaces high-signal clutter first (`.dmg`/`.pkg` installers, `(1)` / `copy` duplicates, archives beside extracted folders, `100 MB+` files, and `30d+` stale items) with one-click filter pills and a live space-reclaimed meter.
- **Safe Trash Queue & Session Memory** — Swiped-left files wait in a reviewable **Trash Queue** until you click **Move X Items to Trash**. Kept files are remembered per folder across sessions (unless modified) so you never re-triage the same keepers.
- **Inline Previews (`PDFKit` + `AVFoundation` + `QuickLook`)** — Flip PDF pages (`< 1 / N >`), scrub video/audio clips right on the card, peek inside directories (**Folder Peek**), press `Space` for full QuickLook, or press `R` to reveal in Finder.
- **Reversible Quick Move (`M` / `↓`)** — File keepers straight into `Documents`, `Pictures`, `Desktop`, `Applications`, or your last 3 custom folders with `1`–`7` shortcuts and full `⌘Z` undo back to the original path.
- **Hands-Free Head Gesture Mode (AirPods Gyro + Camera)** — Optional on-device `CoreMotion` (`CMHeadphoneMotionManager` for Spatial AirPods) + `AVFoundation`/`Vision` head tracking (**Double Nod = Queue for Trash**, **Shake No = Keep**, or inverted). Automatically switches to AirPods gyro when connected (or falls back to FaceTime camera) with `0.4s` calibration, look-away auto-pause, `250ms` preview flash, and a live camera preview.

---

## Visual Tour

### Tactile Swiping, Pairwise Archive Cleanup & Inline PDF Peek

![Swipe feedback, duplicate detection, pairwise archive actions, and inline PDF paging](docs/images/swipe-and-preview.jpg)

When an archive like `comparchfinalquestions.zip` sits alongside an already-extracted `comparchfinalquestions/` directory, Slipeme surfaces a one-click **`Keep "comparchfinalquestions/" & Stage .zip`** action right on the card—marking the folder kept and staging the archive for Trash in one undoable step.

### Hands-Free Head Gesture Mode & Quick Move Drawer

![Nod Yes to Remove and Shake No to Keep in Hands-Free Head Gesture Mode](docs/images/handsfree-gestures.jpg)

![Hands-Free head gesture status pill, inline media scrub, and Quick Move drawer](docs/images/handsfree-and-quickmove.jpg)

Toggle **Hands-Free** in the toolbar to triage while leaning back: in **Auto** mode, Slipeme uses **AirPods gyro (`CMHeadphoneMotionManager`)** whenever Spatial AirPods are connected and seamlessly falls back to FaceTime camera (`Vision`) tracking otherwise—locking onto the largest foreground face, auto-pausing if you look away (`> 35°`) or switch apps, flashing `NOD: REMOVE` or `SHAKE: KEEP` for `250ms`, and tearing down sensors immediately when toggled off.

---

## Controls & Shortcuts

| Input | Action | Notes |
|---|---|---|
| **Swipe Left** / `←` | Stage for Trash | Adds to Trash Queue (reversible via `⌘Z`) |
| **Swipe Right** / `→` | Keep | Remembers item for this folder across sessions |
| **Swipe Up** / `↑` | Skip | Defers item for this session without remembering |
| **Swipe Down** / `M` | Quick Move Drawer | File into built-in or recent custom folders (`1`–`7`) |
| `Space` | QuickLook | Opens native macOS `QLPreviewPanel` |
| `R` / `⌘⇧R` | Reveal in Finder | Highlights item in Finder without removing from deck |
| `⌘Z` | Undo | Reverts last swipe, pairwise action, or file move |
| `⌘O` | Open Folder | Choose any folder via `NSOpenPanel` |

---

## Build & Install

### Requirements
- **macOS 15.0+** (Sequoia or newer)
- **Xcode 16+** (Swift 6.0)
- [`xcodegen`](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

### Clone & Install to `/Applications`

```bash
git clone https://github.com/Dr-RishTheFish/slipeme.git
cd slipeme

# Generate Slipeme.xcodeproj from project.yml
xcodegen generate

# Build Release app and copy to /Applications
xcodebuild -project Slipeme.xcodeproj \
  -scheme Slipeme \
  -configuration Release \
  -derivedDataPath build \
  build

cp -R build/Build/Products/Release/Slipeme.app /Applications/Slipeme.app
open /Applications/Slipeme.app
```

### Running Tests

Slipeme includes **22 Swift Testing unit tests** across 3 suites covering smart clutter ranking, duplicate/archive detection, session persistence, collision-safe `moveItem` + `⌘Z` undo, AirPods/Camera source selection, and `HeadGestureClassifier` signal processing:

```bash
xcodebuild -project Slipeme.xcodeproj \
  -scheme Slipeme \
  -destination 'platform=macOS' \
  -derivedDataPath build \
  test
```

---

## Architecture

Slipeme uses pure Apple frameworks with **zero third-party dependencies**:

```text
Slipeme/
├── SlipemeApp.swift                  # WindowGroup, hidden titlebar, ⌘O / ⌘Z commands
├── Models/
│   ├── FileItem.swift                # ClutterSignal weights, DeckFilter, FileItem metadata
│   ├── SmartDeckAnalyzer.swift       # Directory scan, duplicate/installer/archive/stale scoring
│   ├── SessionStore.swift            # Thread-safe UserDefaults kept signatures & recent move folders
│   ├── HeadGestureClassifier.swift   # Pure Swift 6 EMA + sliding-window nod/shake state machine
│   └── HeadPoseCaptureService.swift  # CoreMotion AirPods gyro + AVFoundation/Vision fallback
├── ViewModels/
│   └── DeckViewModel.swift           # @Observable state, undo stack, Finder reveal, move & trash
└── Views/
    ├── ContentView.swift             # Studio backdrop, toolbar, filter chips, reclaim meter
    ├── SwipeDeckView.swift           # 3-card spring stack, drag/haptics, keyboard & gesture flash
    ├── FileCardView.swift            # Card layout, QLThumbnailGenerator, Folder Peek, pairwise pill
    ├── InlinePreviewView.swift       # PDFKit page stepper & AVPlayer audio/video scrub bar
    ├── TrackpadSwipeHelper.swift     # Momentum-gated NSEvent.scrollWheel 1:1 horizontal monitor
    ├── QuickMoveDrawer.swift         # Numbered destination sheet (1–7) + NSOpenPanel custom picker
    ├── HandsFreeViews.swift          # Hands-Free toolbar popover & 2D reactive tilt indicator
    ├── TrashQueueSheet.swift         # Reviewable staged removals + FileManager.trashItem commit
    └── QuickLookHelper.swift         # QLPreviewPanelDataSource & Delegate coordinator
```
---

## Privacy and safe use

Read the [privacy and use notice](PRIVACY.md) before enabling Hands-Free or changing files. The apps process camera and motion input on device. Local preferences include kept-item history, recent destinations and optional calibration thresholds. Cloud providers can retrieve previews and sync deletions. The separate website demo uses MediaPipe, which reports usage and performance metrics to Google.

**Back up important items and review the entire queue.** Gestures and duplicate suggestions can be wrong. Moves and album edits can happen immediately. Undo and recovery are not guaranteed.

## License

Original Slipeme code and documentation are available under the [MIT license](LICENSE) © 2026 Rishab Ohri. Keep the copyright and permission notice with copies or substantial portions. See [third-party notices](THIRD_PARTY.md) for website dependencies, media credits and trademarks.
