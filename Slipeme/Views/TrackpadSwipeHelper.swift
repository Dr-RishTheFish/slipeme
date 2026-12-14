import AppKit
import SwiftUI

/// Monitors local trackpad `.scrollWheel` events for 1:1 horizontal card swiping with momentum gating.
@MainActor
final class TrackpadSwipeMonitor {
    private var monitor: Any?
    private var isTrackingGesture = false
    private var isHorizontalEngaged = false
    private var accumulatedDX: CGFloat = 0
    private var accumulatedDY: CGFloat = 0

    private var isActive: (() -> Bool)?
    private var onOffsetChanged: ((CGSize) -> Void)?
    private var onSwipeEnded: ((CGFloat) -> Void)?

    func install(
        isActive: @escaping () -> Bool,
        onOffsetChanged: @escaping (CGSize) -> Void,
        onSwipeEnded: @escaping (CGFloat) -> Void
    ) {
        self.isActive = isActive
        self.onOffsetChanged = onOffsetChanged
        self.onSwipeEnded = onSwipeEnded

        guard monitor == nil else { return }

        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let shouldConsume = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                return self.handleScrollWheel(event)
            }
            return shouldConsume ? nil : event
        }
    }

    func remove() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        reset()
        isActive = nil
        onOffsetChanged = nil
        onSwipeEnded = nil
    }

    func reset() {
        isTrackingGesture = false
        isHorizontalEngaged = false
        accumulatedDX = 0
        accumulatedDY = 0
    }

    private func handleScrollWheel(_ event: NSEvent) -> Bool {
        // Ignore inertial momentum coasting so a single flick never sweeps multiple cards.
        guard event.momentumPhase.isEmpty else {
            return false
        }

        let phase = event.phase
        guard !phase.isEmpty else {
            return false
        }

        guard isEligibleEvent(event), isActive?() == true else {
            if isHorizontalEngaged {
                reset()
                onSwipeEnded?(0)
            } else {
                reset()
            }
            return false
        }

        if phase == .mayBegin {
            if !isTrackingGesture {
                reset()
            }
            return false
        }

        // In AppKit, `isDirectionInvertedFromDevice == true` (Natural Scrolling) already delivers
        // deltas aligned with screen-space finger movement (negative = left, positive = right).
        // When Natural Scrolling is disabled, classic scroll deltas are inverted relative to fingers.
        let physicalDX = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
        let physicalDY = event.isDirectionInvertedFromDevice ? event.scrollingDeltaY : -event.scrollingDeltaY

        if phase == .began {
            isTrackingGesture = true
            isHorizontalEngaged = false
            accumulatedDX = physicalDX
            accumulatedDY = physicalDY

            if abs(accumulatedDX) > abs(accumulatedDY) * 1.2 && abs(accumulatedDX) > 6 {
                isHorizontalEngaged = true
                onOffsetChanged?(CGSize(width: accumulatedDX, height: 0))
                return true
            }
            return false
        }

        if phase == .changed {
            guard isTrackingGesture else { return false }

            accumulatedDX += physicalDX
            accumulatedDY += physicalDY

            if !isHorizontalEngaged && abs(accumulatedDX) > abs(accumulatedDY) * 1.2 && abs(accumulatedDX) > 6 {
                isHorizontalEngaged = true
            }

            if isHorizontalEngaged {
                onOffsetChanged?(CGSize(width: accumulatedDX, height: 0))
                return true
            }
            return false
        }

        if phase == .ended || phase == .cancelled {
            guard isTrackingGesture else { return false }

            let wasEngaged = isHorizontalEngaged
            let finalDX = accumulatedDX
            reset()

            if wasEngaged {
                onSwipeEnded?(finalDX)
                return true
            }
            return false
        }

        return false
    }

    private func isEligibleEvent(_ event: NSEvent) -> Bool {
        guard NSApp.isActive,
              let keyWindow = NSApp.keyWindow,
              keyWindow.sheetParent == nil,
              !(keyWindow is NSPanel),
              NSApp.modalWindow == nil else {
            return false
        }

        if let eventWindow = event.window, eventWindow !== keyWindow {
            return false
        }

        return true
    }
}
