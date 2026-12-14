import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum FolderPicker {
    static func chooseFolder(startingAt initialURL: URL? = nil) async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = false
        panel.message = "Choose a folder to review with Slipeme"
        panel.prompt = "Select Folder"
        if let initialURL {
            panel.directoryURL = initialURL
        }

        if let window = NSApp.keyWindow {
            let response = await panel.beginSheetModal(for: window)
            return response == .OK ? panel.url : nil
        } else {
            let response = await panel.begin()
            return response == .OK ? panel.url : nil
        }
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct ContentView: View {
    @Bindable var viewModel: DeckViewModel
    @State private var headPoseService = HeadPoseCaptureService()
    @AppStorage("handsFreeSourceMode") private var handsFreeSourceModeRaw: String = HandsFreeSourceMode.auto.rawValue
    @AppStorage("handsFreeSensitivity") private var handsFreeSensitivityRaw: String = HeadGestureSensitivity.balanced.rawValue
    @AppStorage("handsFreeInvertMapping") private var handsFreeInvertMapping: Bool = false
    @State private var isAppActive: Bool = NSApp.isActive
    @State private var isDropTargeted = false

    private var selectedSourceMode: HandsFreeSourceMode {
        HandsFreeSourceMode(rawValue: handsFreeSourceModeRaw) ?? .auto
    }

    private var selectedSensitivity: HeadGestureSensitivity {
        HeadGestureSensitivity(rawValue: handsFreeSensitivityRaw) ?? .balanced
    }

    private var shouldPauseHandsFree: Bool {
        !isAppActive
            || viewModel.showTrashQueue
            || viewModel.showQuickMoveDrawer
            || viewModel.isScanning
            || viewModel.isCommittingTrash
            || (viewModel.filteredDeck.isEmpty && headPoseService.calibrationStep == .idle)
    }

    private let destructiveCoral = Color(red: 0.90, green: 0.29, blue: 0.27)
    private let keepEmerald = Color(red: 0.15, green: 0.68, blue: 0.43)

    private struct QuickFolderOption: Identifiable {
        let id: String
        let title: String
        let symbolName: String
        let url: URL
    }

    private var quickFolderOptions: [QuickFolderOption] {
        let candidates: [(String, String, FileManager.SearchPathDirectory)] = [
            ("Downloads", "arrow.down.circle", .downloadsDirectory),
            ("Desktop", "menubar.dock.rectangle", .desktopDirectory),
            ("Documents", "doc.text", .documentDirectory)
        ]

        return candidates.compactMap { title, symbol, directory in
            guard let url = FileManager.default.urls(for: directory, in: .userDomainMask).first else {
                return nil
            }
            return QuickFolderOption(id: title, title: title, symbolName: symbol, url: url)
        }
    }

    var body: some View {
        ZStack {
            VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topToolbar

                if viewModel.selectedFolderURL != nil && !viewModel.deck.isEmpty {
                    smartFilterBar
                }

                if let errorMessage = viewModel.lastError {
                    errorBanner(message: errorMessage)
                }

                mainStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(headPoseService)
                    .overlay {
                        if headPoseService.calibrationStep != .idle {
                            HandsFreeCalibrationOverlay(headPoseService: headPoseService)
                                .transition(.opacity)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if headPoseService.isEnabled,
                           headPoseService.activeSource == .camera,
                           !headPoseService.isPaused,
                           (!viewModel.filteredDeck.isEmpty || headPoseService.calibrationStep != .idle) {
                            CameraFaceMappingOverlayCard(headPoseService: headPoseService)
                                .padding(.top, 10)
                                .padding(.trailing, 16)
                                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        }
                    }
            }
        }
        .frame(minWidth: 820, minHeight: 620)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFolderDrop(providers: providers)
        }
        .sheet(isPresented: $viewModel.showTrashQueue) {
            TrashQueueSheet(viewModel: viewModel)
        }
        .onAppear {
            isAppActive = NSApp.isActive
            syncHandsFreeConfiguration()
        }
        .onDisappear {
            headPoseService.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isAppActive = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            isAppActive = false
        }
        .onChange(of: handsFreeSourceModeRaw) { _, _ in
            headPoseService.setSourceMode(selectedSourceMode)
        }
        .onChange(of: handsFreeSensitivityRaw) { _, _ in
            headPoseService.sensitivity = selectedSensitivity
        }
        .onChange(of: handsFreeInvertMapping) { _, newValue in
            headPoseService.invertMapping = newValue
        }
        .onChange(of: shouldPauseHandsFree) { _, newValue in
            headPoseService.setPaused(newValue)
        }
        .onChange(of: headPoseService.isEnabled) { _, _ in
            syncHandsFreeConfiguration()
        }
    }

    private var topToolbar: some View {
        HStack(spacing: 12) {
            folderPickerPill

            Spacer(minLength: 12)

            if viewModel.selectedFolderURL != nil {
                HStack(spacing: 10) {
                    if !viewModel.progressText.isEmpty {
                        Text(viewModel.progressText)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    if viewModel.keptInSessionMemoryCount > 0 {
                        Button {
                            viewModel.resetKeptForCurrentFolder()
                        } label: {
                            Label("Reset Kept (\(viewModel.keptInSessionMemoryCount))", systemImage: "arrow.counterclockwise")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.primary.opacity(0.05), in: Capsule())
                                .overlay {
                                    Capsule()
                                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                                }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Re-include items remembered as Kept in this folder")
                    }
                }
            }

            Spacer(minLength: 10)

            HStack(spacing: 8) {
                HandsFreeToolbarControl(
                    headPoseService: headPoseService,
                    sourceModeRaw: $handsFreeSourceModeRaw,
                    sensitivityRaw: $handsFreeSensitivityRaw,
                    invertMapping: $handsFreeInvertMapping
                )

                trashQueuePill
            }
            .layoutPriority(1)
        }
        .padding(.leading, 78)
        .padding(.trailing, 18)
        .frame(height: 52)
        .overlay(alignment: .bottom) {
            if viewModel.selectedFolderURL == nil || viewModel.deck.isEmpty {
                reclaimMeterDivider
            } else {
                Rectangle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 1)
            }
        }
    }

    private var smartFilterBar: some View {
        let filters = DeckFilter.allCases.filter {
            $0 == .all || $0 == viewModel.activeFilter || viewModel.count(for: $0) > 0
        }

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(filters) { filter in
                    let isSelected = viewModel.activeFilter == filter
                    let itemCount = viewModel.count(for: filter)

                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            viewModel.activeFilter = filter
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: filter.symbolName)
                                .font(.system(size: 10, weight: .semibold))
                            Text(filter.title)
                                .font(.caption.weight(.medium))
                            Text("\(itemCount)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06),
                                    in: Capsule()
                                )
                        }
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.12)) : AnyShapeStyle(Color.primary.opacity(0.03)),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    isSelected ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08),
                                    lineWidth: 1
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
        }
        .background(Color.primary.opacity(0.015))
        .overlay(alignment: .bottom) {
            reclaimMeterDivider
        }
    }

    private var reclaimMeterDivider: some View {
        let fraction = min(1.0, max(0.0, viewModel.reclaimedFraction))
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)

                if viewModel.selectedFolderURL != nil && fraction > 0 {
                    Rectangle()
                        .fill(destructiveCoral.opacity(0.75))
                        .frame(width: max(4, proxy.size.width * fraction), height: 2)
                        .animation(.spring(response: 0.36, dampingFraction: 0.85), value: fraction)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: 2)
    }

    private var folderPickerPill: some View {
        Button {
            pickFolder()
        } label: {
            HStack(spacing: 7) {
                if let folderURL = viewModel.selectedFolderURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: folderURL.path))
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 16, height: 16)
                    Text(folderURL.lastPathComponent)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Image(systemName: "folder")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Choose Folder…")
                        .font(.subheadline.weight(.medium))
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .help("Select a folder to review (⌘O)")
    }

    private var trashQueuePill: some View {
        let count = viewModel.stagedForTrash.count
        let hasItems = count > 0
        let fraction = min(1.0, max(0.0, viewModel.reclaimedFraction))

        return Button {
            viewModel.showTrashQueue = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "trash")
                    .font(.caption.weight(.semibold))
                Text("Trash Queue · \(count) (\(viewModel.formattedReclaimedSize))")
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
            }
            .foregroundStyle(hasItems ? destructiveCoral : .secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                if hasItems {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            destructiveCoral.opacity(0.07)
                            destructiveCoral.opacity(0.14)
                                .frame(width: max(0, proxy.size.width * fraction))
                                .animation(.spring(response: 0.36, dampingFraction: 0.85), value: fraction)
                        }
                    }
                } else {
                    Rectangle().fill(.regularMaterial)
                }
            }
            .clipShape(Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        hasItems ? destructiveCoral.opacity(0.28) : Color.primary.opacity(0.09),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(.plain)
        .help("Review files staged for Trash")
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(destructiveCoral)

            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)

            Spacer()

            Button {
                viewModel.lastError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(destructiveCoral.opacity(0.09))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(destructiveCoral.opacity(0.18))
                .frame(height: 1)
        }
    }

    @ViewBuilder
    private var mainStage: some View {
        if viewModel.isScanning {
            scanningView
        } else if viewModel.selectedFolderURL == nil {
            onboardingView
        } else if viewModel.deck.isEmpty {
            completionView
        } else if viewModel.filteredDeck.isEmpty {
            filteredEmptyView
        } else {
            SwipeDeckView(viewModel: viewModel, headPoseService: headPoseService)
        }
    }

    private var filteredEmptyView: some View {
        VStack(spacing: 16) {
            Image(systemName: viewModel.activeFilter.symbolName)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)

            VStack(spacing: 5) {
                Text("No items match \(viewModel.activeFilter.title)")
                    .font(.title3.weight(.semibold))

                Text("You still have \(viewModel.deck.count) \(viewModel.deck.count == 1 ? "item" : "items") to review across other categories.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button("Show All (\(viewModel.deck.count))") {
                withAnimation(.easeOut(duration: 0.16)) {
                    viewModel.activeFilter = .all
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(32)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.08), radius: 18, y: 8)
    }

    private func syncHandsFreeConfiguration() {
        headPoseService.setSourceMode(selectedSourceMode)
        headPoseService.sensitivity = selectedSensitivity
        headPoseService.invertMapping = handsFreeInvertMapping
        headPoseService.setPaused(shouldPauseHandsFree)
    }

    private var onboardingView: some View {
        VStack(spacing: 26) {
            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                        .frame(width: 58, height: 58)
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        }

                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 24, weight: .regular))
                        .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                }

                VStack(spacing: 6) {
                    Text("Drop a folder to triage")
                        .font(.title2.weight(.semibold))

                    Text("Review clutter candidates one card at a time with native QuickLook.\nNothing is deleted until you confirm the Trash Queue.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                }

                Button("Choose Folder…") {
                    pickFolder()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 40)
            .frame(maxWidth: 500)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.10),
                        style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: isDropTargeted ? [6, 5] : [])
                    )
            }
            .shadow(color: .black.opacity(0.08), radius: 18, y: 8)
            .animation(.easeOut(duration: 0.16), value: isDropTargeted)

            if !quickFolderOptions.isEmpty {
                VStack(spacing: 10) {
                    Text("Quick Open")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tertiary)

                    HStack(spacing: 10) {
                        ForEach(quickFolderOptions) { option in
                            Button {
                                viewModel.loadFolder(option.url)
                            } label: {
                                Label(option.title, systemImage: option.symbolName)
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 7)
                                    .background(.regularMaterial, in: Capsule())
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(32)
    }

    private var scanningView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.regular)

            Text("Scanning \(viewModel.selectedFolderURL?.lastPathComponent ?? "folder")…")
                .font(.headline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var completionView: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(keepEmerald)

                Text("Review Complete")
                    .font(.title2.weight(.semibold))

                if let folderName = viewModel.selectedFolderURL?.lastPathComponent {
                    Text(completionSubtitle(folderName: folderName))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }

            HStack(spacing: 0) {
                statCell(
                    title: "Kept",
                    value: "\(viewModel.keptItems.count)",
                    subtitle: "session",
                    accent: keepEmerald
                )

                Divider()
                    .frame(height: 44)

                statCell(
                    title: "Staged for Trash",
                    value: "\(viewModel.stagedForTrash.count)",
                    subtitle: viewModel.formattedReclaimedSize,
                    accent: viewModel.stagedForTrash.isEmpty ? .secondary : destructiveCoral
                )

                Divider()
                    .frame(height: 44)

                statCell(
                    title: "Skipped",
                    value: "\(viewModel.skippedItems.count)",
                    subtitle: "untouched",
                    accent: .secondary
                )

                if !viewModel.movedItems.isEmpty {
                    Divider()
                        .frame(height: 44)

                    statCell(
                        title: "Moved",
                        value: "\(viewModel.movedItems.count)",
                        subtitle: "filed",
                        accent: .accentColor
                    )
                }
            }
            .padding(.vertical, 16)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            }

            HStack(spacing: 10) {
                if !viewModel.stagedForTrash.isEmpty {
                    Button {
                        viewModel.showTrashQueue = true
                    } label: {
                        Text("Review Trash Queue (\(viewModel.stagedForTrash.count))")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(destructiveCoral)
                }

                Button("Choose Another Folder…") {
                    pickFolder()
                }
                .buttonStyle(.bordered)

                if viewModel.keptInSessionMemoryCount > 0 {
                    Button("Reset Kept (\(viewModel.keptInSessionMemoryCount))") {
                        viewModel.resetKeptForCurrentFolder()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(32)
        .frame(maxWidth: 480)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.08), radius: 18, y: 8)
    }

    private func completionSubtitle(folderName: String) -> String {
        let reviewedThisPass = viewModel.keptItems.count
            + viewModel.stagedForTrash.count
            + viewModel.skippedItems.count
            + viewModel.movedItems.count

        if viewModel.totalScannedCount == 0 {
            return "No visible items found in “\(folderName)”."
        }
        if reviewedThisPass == 0 && viewModel.keptInSessionMemoryCount > 0 {
            return "All items in “\(folderName)” are remembered as Kept from earlier passes."
        }
        return "You finished reviewing “\(folderName)”."
    }

    private func statCell(title: String, value: String, subtitle: String, accent: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.title2.weight(.semibold))
                .foregroundStyle(accent)
                .monospacedDigit()

            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary.opacity(0.85))

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private func pickFolder() {
        Task {
            if let url = await FolderPicker.chooseFolder(startingAt: viewModel.selectedFolderURL) {
                viewModel.loadFolder(url)
            }
        }
    }

    private func handleFolderDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }

        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
            guard let data,
                  let droppedURL = URL(dataRepresentation: data, relativeTo: nil) else {
                return
            }

            Task { @MainActor in
                let resourceValues = try? droppedURL.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                if resourceValues?.isDirectory == true && resourceValues?.isPackage != true {
                    viewModel.loadFolder(droppedURL)
                } else {
                    viewModel.lastError = "Drop a folder (not an individual file) to review its contents."
                }
            }
        }
        return true
    }
}
