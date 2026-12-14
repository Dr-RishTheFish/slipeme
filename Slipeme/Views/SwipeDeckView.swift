import AppKit
import SwiftUI

struct SwipeDeckView: View {
    @Bindable var viewModel: DeckViewModel
    var headPoseService: HeadPoseCaptureService

    @State private var dragOffset: CGSize = .zero
    @State private var isExiting = false
    @State private var isAnimatingSwipe = false
    @State private var hasCrossedSwipeThreshold = false
    @State private var gestureFlash: GesturePreviewFlash?
    @State private var gestureTask: Task<Void, Never>?
    @State private var keyMonitor: Any?
    @State private var trackpadMonitor = TrackpadSwipeMonitor()
    @State private var quickMoveTargetItem: FileItem?

    private enum SwipeDirection {
        case left
        case right
        case up
    }

    private struct GesturePreviewFlash: Equatable {
        let itemID: FileItem.ID
        let direction: SwipeDirection
        let title: String
        let systemImage: String
    }

    private let removeColor = Color(red: 0.90, green: 0.29, blue: 0.27)
    private let keepColor = Color(red: 0.15, green: 0.68, blue: 0.43)
    private let moveColor = Color.accentColor
    private let skipColor = Color.secondary

    private var visibleCards: [FileItem] {
        Array(viewModel.filteredDeck.prefix(3))
    }

    private var topItem: FileItem? {
        viewModel.filteredDeck.first
    }

    private var isInteractionLocked: Bool {
        isAnimatingSwipe || gestureFlash != nil
    }

    private var isUpwardDominant: Bool {
        Self.isUpwardDominant(for: dragOffset)
    }

    private var isDownwardDominant: Bool {
        Self.isDownwardDominant(for: dragOffset)
    }

    private var dragProgress: CGFloat {
        let horizontal = abs(dragOffset.width) / 120.0
        let upward = isUpwardDominant ? abs(dragOffset.height) / 100.0 : 0
        let downward = isDownwardDominant ? abs(dragOffset.height) / 100.0 : 0
        return min(1.0, max(horizontal, max(upward, downward)))
    }

    private var horizontalRatio: Double {
        guard !isUpwardDominant && !isDownwardDominant else { return 0 }
        return min(1.0, max(0.0, Double(abs(dragOffset.width) - 12) / 108.0))
    }

    var body: some View {
        VStack(spacing: headPoseService.isEnabled ? 10 : 16) {
            Spacer(minLength: 2)

            if headPoseService.isEnabled {
                HandsFreeDeckBanner(
                    status: headPoseService.status,
                    liveTilt: headPoseService.liveTilt,
                    invertMapping: headPoseService.invertMapping,
                    isPaused: headPoseService.isPaused
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            deckStack
                .frame(width: FileCardView.cardWidth, height: FileCardView.cardHeight + 20, alignment: .top)

            actionBar

            keyboardHints

            Spacer(minLength: 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.18), value: headPoseService.isEnabled)
        .sheet(isPresented: $viewModel.showQuickMoveDrawer, onDismiss: {
            quickMoveTargetItem = nil
        }) {
            if let target = quickMoveTargetItem ?? topItem {
                QuickMoveDrawer(viewModel: viewModel, item: target)
            }
        }
        .onAppear {
            installKeyMonitor()
            installTrackpadMonitor()
            headPoseService.onGesture = { gesture in
                handleHeadGesture(gesture)
            }
        }
        .onDisappear {
            removeKeyMonitor()
            trackpadMonitor.remove()
            gestureTask?.cancel()
            gestureTask = nil
            gestureFlash = nil
            hasCrossedSwipeThreshold = false
            headPoseService.onGesture = nil
            QuickLookCoordinator.shared.close()
            viewModel.quickLookURL = nil
        }
        .onChange(of: viewModel.showQuickMoveDrawer) { _, isPresented in
            if !isPresented {
                quickMoveTargetItem = nil
            }
        }
        .onChange(of: viewModel.filteredDeck.first?.id) { _, newID in
            if let flash = gestureFlash, flash.itemID != newID {
                gestureTask?.cancel()
                gestureTask = nil
                gestureFlash = nil
            }
            if !isAnimatingSwipe {
                dragOffset = .zero
                hasCrossedSwipeThreshold = false
                trackpadMonitor.reset()
            }
            viewModel.quickLookURL = QuickLookCoordinator.shared.updateIfVisible(url: viewModel.filteredDeck.first?.url)
        }
    }

    private var deckStack: some View {
        ZStack(alignment: .top) {
            ForEach(Array(visibleCards.enumerated().reversed()), id: \.element.id) { index, item in
                let isTop = index == 0
                let cardScale = scaleForCard(at: index)
                let cardOffsetY = verticalOffsetForCard(at: index)
                let cardOpacity = isTop ? (isExiting ? 0.0 : 1.0) : opacityForCard(at: index)

                FileCardView(
                    item: item,
                    onRevealInFinder: {
                        viewModel.revealInFinder(item)
                    },
                    onKeepPairedFolderAndStageArchive: {
                        performPairwiseArchiveStage(item: item)
                    }
                )
                .overlay {
                    if isTop {
                        progressiveTintOverlay
                        directionalStampOverlay
                        if let flash = gestureFlash, flash.itemID == item.id {
                            gestureFlashOverlay(flash)
                        }
                    }
                }
                .shadow(
                    color: .black.opacity(isTop ? 0.16 : 0.09),
                    radius: isTop ? 20 : 10,
                    x: 0,
                    y: isTop ? 10 : 5
                )
                .scaleEffect(cardScale, anchor: .bottom)
                .offset(
                    x: isTop ? dragOffset.width : 0,
                    y: isTop ? dragOffset.height : cardOffsetY
                )
                .rotationEffect(isTop ? rotationAngle : .zero, anchor: .bottom)
                .opacity(cardOpacity)
                .allowsHitTesting(isTop && !isInteractionLocked)
                .gesture(isTop ? cardDragGesture(for: item) : nil)
                .zIndex(Double(visibleCards.count - index))
            }
        }
    }

    @ViewBuilder
    private var progressiveTintOverlay: some View {
        if gestureFlash == nil && horizontalRatio > 0 {
            let tintColor = dragOffset.width < -12 ? removeColor : keepColor
            cardTintWashOverlay(color: tintColor, ratio: horizontalRatio)
        }
    }

    @ViewBuilder
    private var directionalStampOverlay: some View {
        ZStack {
            if !isUpwardDominant && !isDownwardDominant && dragOffset.width < -18 {
                let strength = min(1.0, Double((abs(dragOffset.width) - 18) / 102))
                stampPill(
                    title: "REMOVE",
                    systemImage: "trash",
                    color: removeColor
                )
                .rotationEffect(.degrees(7))
                .opacity(strength)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(20)
            } else if !isUpwardDominant && !isDownwardDominant && dragOffset.width > 18 {
                let strength = min(1.0, Double((dragOffset.width - 18) / 102))
                stampPill(
                    title: "KEEP",
                    systemImage: "checkmark",
                    color: keepColor
                )
                .rotationEffect(.degrees(-7))
                .opacity(strength)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(20)
            } else if isUpwardDominant {
                let strength = min(1.0, Double((abs(dragOffset.height) - 20) / 80))
                stampPill(
                    title: "SKIP",
                    systemImage: "arrow.up",
                    color: skipColor
                )
                .opacity(strength)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 24)
            } else if isDownwardDominant {
                let strength = min(1.0, Double((dragOffset.height - 20) / 80))
                stampPill(
                    title: "MOVE",
                    systemImage: "folder.badge.plus",
                    color: moveColor
                )
                .opacity(strength)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 20)
            }
        }
        .allowsHitTesting(false)
    }

    private func cardTintWashOverlay(color: Color, ratio: Double) -> some View {
        let clampedRatio = min(1.0, max(0.0, ratio))
        let cardShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return ZStack {
            cardShape
                .fill(color.opacity(0.28 * clampedRatio))

            cardShape
                .strokeBorder(color.opacity(0.75 * clampedRatio), lineWidth: 2)
                .shadow(color: color.opacity(0.45 * clampedRatio), radius: 10)
        }
        .allowsHitTesting(false)
    }

    private func stampPill(title: String, systemImage: String, color: Color) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .tracking(0.8)
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThickMaterial, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(color.opacity(0.65), lineWidth: 1.5)
            }
            .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
    }

    private func gestureFlashOverlay(_ flash: GesturePreviewFlash) -> some View {
        let flashColor = flash.direction == .left ? removeColor : keepColor
        return cardTintWashOverlay(color: flashColor, ratio: 1.0)
            .overlay(alignment: flash.direction == .left ? .topTrailing : .topLeading) {
                stampPill(title: flash.title, systemImage: flash.systemImage, color: flashColor)
                    .rotationEffect(.degrees(flash.direction == .left ? 7 : -7))
                    .padding(20)
            }
            .transition(.opacity)
    }

    private var actionBar: some View {
        HStack(spacing: 11) {
            DeckActionButton(
                systemImage: "arrow.uturn.backward",
                helpText: "Undo last swipe (⌘Z)",
                tint: .secondary,
                size: 36,
                isDisabled: !viewModel.canUndo || isInteractionLocked
            ) {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    viewModel.undo()
                }
            }

            DeckActionButton(
                systemImage: "xmark",
                helpText: "Move to Trash Queue (←)",
                tint: removeColor,
                size: 42,
                isDisabled: topItem == nil || isInteractionLocked
            ) {
                if let topItem {
                    performSwipe(.left, item: topItem)
                }
            }

            DeckActionButton(
                systemImage: "arrow.up",
                helpText: "Skip for now (↑)",
                tint: .secondary,
                size: 38,
                isDisabled: topItem == nil || isInteractionLocked
            ) {
                if let topItem {
                    performSwipe(.up, item: topItem)
                }
            }

            DeckActionButton(
                systemImage: "folder.badge.plus",
                helpText: "Quick Move to Folder (M / ↓)",
                tint: moveColor,
                size: 38,
                isActive: viewModel.showQuickMoveDrawer,
                isDisabled: topItem == nil || isInteractionLocked
            ) {
                if let topItem {
                    openQuickMoveDrawer(for: topItem)
                }
            }

            DeckActionButton(
                systemImage: "arrow.up.forward.app",
                helpText: "Reveal in Finder (R)",
                tint: .secondary,
                size: 38,
                isDisabled: topItem == nil
            ) {
                if let topItem {
                    viewModel.revealInFinder(topItem)
                }
            }

            DeckActionButton(
                systemImage: "eye",
                helpText: "QuickLook Preview (Space)",
                tint: viewModel.quickLookURL != nil ? .accentColor : .secondary,
                size: 38,
                isActive: viewModel.quickLookURL != nil,
                isDisabled: topItem == nil
            ) {
                toggleQuickLook()
            }

            DeckActionButton(
                systemImage: "checkmark",
                helpText: "Keep file (→)",
                tint: keepColor,
                size: 42,
                isDisabled: topItem == nil || isInteractionLocked
            ) {
                if let topItem {
                    performSwipe(.right, item: topItem)
                }
            }
        }
    }

    private var keyboardHints: some View {
        HStack(spacing: 12) {
            hintItem(key: "←", label: "Remove")
            hintItem(key: "↑", label: "Skip")
            hintItem(key: "M", label: "Move")
            hintItem(key: "R", label: "Finder")
            hintItem(key: "Space", label: "QuickLook")
            hintItem(key: "→", label: "Keep")
            hintItem(key: "⌘Z", label: "Undo")
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
    }

    private func hintItem(key: String, label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                }

            Text(label)
                .foregroundStyle(.secondary)
        }
    }

    private var rotationAngle: Angle {
        let clamped = max(-8.0, min(8.0, Double(dragOffset.width / 160.0) * 8.0))
        return .degrees(clamped)
    }

    private func scaleForCard(at index: Int) -> CGFloat {
        switch index {
        case 0:
            return 1.0
        case 1:
            return 0.96 + (0.04 * dragProgress)
        default:
            return 0.92 + (0.04 * dragProgress)
        }
    }

    private func verticalOffsetForCard(at index: Int) -> CGFloat {
        switch index {
        case 0:
            return 0
        case 1:
            return 10 - (10 * dragProgress)
        default:
            return 20 - (10 * dragProgress)
        }
    }

    private func opacityForCard(at index: Int) -> Double {
        switch index {
        case 0:
            return 1.0
        case 1:
            return 0.95 + (0.05 * Double(dragProgress))
        default:
            return 0.86 + (0.09 * Double(dragProgress))
        }
    }

    private func cardDragGesture(for item: FileItem) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard !isInteractionLocked else { return }
                dragOffset = value.translation
                updateThresholdHaptic(for: value.translation)
            }
            .onEnded { value in
                guard !isInteractionLocked else { return }
                let translation = value.translation

                if translation.width <= -120 {
                    performSwipe(.left, item: item)
                } else if translation.width >= 120 {
                    performSwipe(.right, item: item)
                } else if translation.height <= -100 && abs(translation.height) > abs(translation.width) {
                    performSwipe(.up, item: item)
                } else if translation.height >= 100 && abs(translation.height) > abs(translation.width) {
                    snapBackToZero()
                    openQuickMoveDrawer(for: item)
                } else {
                    snapBackToZero()
                }
            }
    }

    private func handleHeadGesture(_ gesture: HeadGestureEvent) {
        guard headPoseService.isEnabled,
              !headPoseService.isPaused,
              !isInteractionLocked,
              !viewModel.showTrashQueue,
              !viewModel.showQuickMoveDrawer,
              !viewModel.isScanning,
              !viewModel.isCommittingTrash,
              NSApp.isActive,
              let currentTop = viewModel.filteredDeck.first else {
            return
        }

        let invert = headPoseService.invertMapping
        let direction: SwipeDirection
        let title: String
        let systemImage: String

        switch gesture {
        case .nodYes:
            if invert {
                direction = .right
                title = "NOD: KEEP"
                systemImage = "checkmark"
            } else {
                direction = .left
                title = "NOD: REMOVE"
                systemImage = "trash"
            }
        case .shakeNo:
            if invert {
                direction = .left
                title = "SHAKE: REMOVE"
                systemImage = "trash"
            } else {
                direction = .right
                title = "SHAKE: KEEP"
                systemImage = "checkmark"
            }
        }

        withAnimation(.easeOut(duration: 0.10)) {
            gestureFlash = GesturePreviewFlash(
                itemID: currentTop.id,
                direction: direction,
                title: title,
                systemImage: systemImage
            )
        }

        gestureTask?.cancel()
        gestureTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else {
                gestureFlash = nil
                return
            }

            let flashDirection = gestureFlash?.direction ?? direction
            gestureFlash = nil

            guard viewModel.filteredDeck.first?.id == currentTop.id,
                  !viewModel.showTrashQueue,
                  !viewModel.showQuickMoveDrawer,
                  !viewModel.isScanning,
                  !viewModel.isCommittingTrash else {
                return
            }

            performSwipe(flashDirection, item: currentTop)
        }
    }

    private func performSwipe(_ direction: SwipeDirection, item: FileItem) {
        animateCardExit(direction: direction, item: item) {
            switch direction {
            case .left:
                viewModel.swipeLeft(item)
            case .right:
                viewModel.swipeRight(item)
            case .up:
                viewModel.swipeUp(item)
            }
        }
    }

    private func performPairwiseArchiveStage(item: FileItem) {
        animateCardExit(direction: .left, item: item) {
            viewModel.keepPairedFolderAndStageArchive(item)
        }
    }

    private func animateCardExit(
        direction: SwipeDirection,
        item: FileItem,
        commit: @escaping @MainActor () -> Void
    ) {
        guard !isInteractionLocked, viewModel.filteredDeck.first?.id == item.id else { return }
        isAnimatingSwipe = true
        hasCrossedSwipeThreshold = false

        let targetOffset: CGSize = switch direction {
        case .left:
            CGSize(width: -540, height: 30)
        case .right:
            CGSize(width: 540, height: 30)
        case .up:
            CGSize(width: 0, height: -480)
        }

        withAnimation(.easeOut(duration: 0.16)) {
            dragOffset = targetOffset
            isExiting = true
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            dragOffset = .zero
            isExiting = false

            if viewModel.filteredDeck.first?.id == item.id {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    commit()
                }
            }
            isAnimatingSwipe = false
        }
    }

    private func snapBackToZero() {
        hasCrossedSwipeThreshold = false
        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
            dragOffset = .zero
        }
    }

    private func updateThresholdHaptic(for offset: CGSize) {
        guard !isAnimatingSwipe else { return }

        let crossedHorizontal = abs(offset.width) >= 120
        let crossedUpward = Self.isUpwardDominant(for: offset) && offset.height <= -100
        let crossedDownward = Self.isDownwardDominant(for: offset) && offset.height >= 100
        let isPastThreshold = crossedHorizontal || crossedUpward || crossedDownward

        if isPastThreshold && !hasCrossedSwipeThreshold {
            hasCrossedSwipeThreshold = true
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        } else if !isPastThreshold && hasCrossedSwipeThreshold {
            hasCrossedSwipeThreshold = false
        }
    }

    private static func isUpwardDominant(for offset: CGSize) -> Bool {
        offset.height < -20
            && abs(offset.height) > abs(offset.width) * 1.15
            && abs(offset.width) < 120
    }

    private static func isDownwardDominant(for offset: CGSize) -> Bool {
        offset.height > 20
            && abs(offset.height) > abs(offset.width) * 1.15
            && abs(offset.width) < 120
    }

    private func openQuickMoveDrawer(for item: FileItem) {
        quickMoveTargetItem = item
        viewModel.lastError = nil
        viewModel.showQuickMoveDrawer = true
    }

    private func toggleQuickLook() {
        viewModel.quickLookURL = QuickLookCoordinator.shared.toggle(url: topItem?.url) {
            viewModel.quickLookURL = nil
        }
    }

    private func installTrackpadMonitor() {
        trackpadMonitor.install(
            isActive: {
                !viewModel.showTrashQueue
                    && !viewModel.showQuickMoveDrawer
                    && !viewModel.isScanning
                    && !viewModel.isCommittingTrash
                    && !isInteractionLocked
                    && topItem != nil
            },
            onOffsetChanged: { offset in
                dragOffset = offset
                updateThresholdHaptic(for: offset)
            },
            onSwipeEnded: { finalDX in
                guard !isInteractionLocked, let currentTop = topItem else {
                    snapBackToZero()
                    return
                }
                if finalDX <= -120 {
                    performSwipe(.left, item: currentTop)
                } else if finalDX >= 120 {
                    performSwipe(.right, item: currentTop)
                } else {
                    snapBackToZero()
                }
            }
        )
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let relevantModifiers = modifiers.intersection([.command, .shift, .option, .control])

            let handled = MainActor.assumeIsolated { () -> Bool in
                guard !viewModel.showTrashQueue,
                      !viewModel.showQuickMoveDrawer,
                      !viewModel.isScanning,
                      !viewModel.isCommittingTrash,
                      !isInteractionLocked,
                      let keyWindow = NSApp.keyWindow,
                      keyWindow.sheetParent == nil,
                      !(keyWindow is NSPanel),
                      NSApp.modalWindow == nil,
                      let currentTop = viewModel.filteredDeck.first else {
                    return false
                }

                if relevantModifiers == [.command, .shift], keyCode == 15 { // ⌘⇧R
                    viewModel.revealInFinder(currentTop)
                    return true
                }

                guard relevantModifiers.isEmpty else {
                    return false
                }

                switch keyCode {
                case 123: // LeftArrow
                    performSwipe(.left, item: currentTop)
                    return true
                case 124: // RightArrow
                    performSwipe(.right, item: currentTop)
                    return true
                case 126: // UpArrow
                    performSwipe(.up, item: currentTop)
                    return true
                case 49: // Space
                    toggleQuickLook()
                    return true
                case 15: // R
                    viewModel.revealInFinder(currentTop)
                    return true
                case 46: // M
                    openQuickMoveDrawer(for: currentTop)
                    return true
                default:
                    return false
                }
            }

            return handled ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

private struct DeckActionButton: View {
    let systemImage: String
    let helpText: String
    let tint: Color
    let size: CGFloat
    var isActive: Bool = false
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(foregroundColor)
                .frame(width: size, height: size)
                .background(backgroundShape)
                .overlay {
                    Circle()
                        .strokeBorder(borderColor, lineWidth: 1)
                }
                .scaleEffect(isHovering && !isDisabled ? 1.05 : 1.0)
                .animation(.easeOut(duration: 0.14), value: isHovering)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.38 : 1.0)
        .onHover { hovering in
            isHovering = hovering
        }
        .help(helpText)
    }

    private var foregroundColor: Color {
        if isActive {
            return tint
        }
        return isHovering && !isDisabled ? tint : .primary.opacity(0.78)
    }

    @ViewBuilder
    private var backgroundShape: some View {
        if isActive || (isHovering && !isDisabled) {
            Circle().fill(tint.opacity(0.12))
        } else {
            Circle().fill(.regularMaterial)
        }
    }

    private var borderColor: Color {
        if isActive || (isHovering && !isDisabled) {
            return tint.opacity(0.32)
        }
        return Color.primary.opacity(0.10)
    }
}
