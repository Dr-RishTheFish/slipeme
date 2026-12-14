import AppKit
import SwiftUI

struct QuickMoveDrawer: View {
    @Bindable var viewModel: DeckViewModel
    let item: FileItem

    @Environment(\.dismiss) private var dismiss
    @State private var keyMonitor: Any?
    @State private var hoveredID: String?
    @State private var isChoosingCustomFolder = false

    private let destructiveCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private struct MoveDestination: Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let url: URL
        let shortcutNumber: Int
        let isCurrentParent: Bool
    }

    private var currentParentPath: String {
        item.url.deletingLastPathComponent().standardizedFileURL.path
    }

    private var builtInDestinations: [MoveDestination] {
        let specs: [(title: String, directory: FileManager.SearchPathDirectory, domain: FileManager.SearchPathDomainMask, fallbackPath: String?)] = [
            ("Documents", .documentDirectory, .userDomainMask, nil),
            ("Pictures", .picturesDirectory, .userDomainMask, nil),
            ("Desktop", .desktopDirectory, .userDomainMask, nil),
            ("Applications", .applicationDirectory, .localDomainMask, "/Applications")
        ]

        var items: [MoveDestination] = []
        for (index, spec) in specs.enumerated() {
            let resolvedURL = FileManager.default.urls(for: spec.directory, in: spec.domain).first
                ?? spec.fallbackPath.map { URL(fileURLWithPath: $0) }
            guard let url = resolvedURL?.standardizedFileURL else { continue }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            items.append(
                MoveDestination(
                    id: "builtin-\(url.path)",
                    title: spec.title,
                    subtitle: nil,
                    url: url,
                    shortcutNumber: index + 1,
                    isCurrentParent: url.path == currentParentPath
                )
            )
        }
        return items
    }

    private var recentDestinations: [MoveDestination] {
        let builtInPaths = Set(builtInDestinations.map(\.url.path))
        let startShortcut = builtInDestinations.count + 1
        var seenPaths = builtInPaths
        var items: [MoveDestination] = []

        for rawURL in viewModel.recentMoveDestinations {
            let url = rawURL.standardizedFileURL
            guard !seenPaths.contains(url.path) else { continue }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            seenPaths.insert(url.path)
            let shortcut = startShortcut + items.count
            guard shortcut <= 7 else { break }

            items.append(
                MoveDestination(
                    id: "recent-\(url.path)",
                    title: url.lastPathComponent,
                    subtitle: abbreviatedParentPath(for: url),
                    url: url,
                    shortcutNumber: shortcut,
                    isCurrentParent: url.path == currentParentPath
                )
            )
            if items.count >= 3 { break }
        }
        return items
    }

    private var allDestinations: [MoveDestination] {
        builtInDestinations + recentDestinations
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                destinationSection(title: "Folders", destinations: builtInDestinations)

                if !recentDestinations.isEmpty {
                    destinationSection(title: "Recent Folders", destinations: recentDestinations)
                }

                chooseFolderRow
            }
            .padding(16)

            if let errorMessage = viewModel.lastError {
                errorStrip(message: errorMessage)
            }

            Divider()

            footer
        }
        .frame(width: 400)
        .background(.ultraThinMaterial)
        .onAppear {
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text("Move to Folder")
                    .font(.headline)

                Text("\(item.name) · \(item.formattedSize)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Button("Cancel") {
                closeDrawer()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private func destinationSection(title: String, destinations: [MoveDestination]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 4)

            VStack(spacing: 4) {
                ForEach(destinations) { destination in
                    destinationRow(destination)
                }
            }
        }
    }

    private func destinationRow(_ destination: MoveDestination) -> some View {
        let isHovered = hoveredID == destination.id && !destination.isCurrentParent

        return Button {
            move(to: destination.url)
        } label: {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: destination.url.path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text(destination.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(destination.isCurrentParent ? .tertiary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let subtitle = destination.subtitle {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 8)

                if destination.isCurrentParent {
                    Text("Current")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.04), in: Capsule())
                }

                shortcutBadge(number: destination.shortcutNumber, isDisabled: destination.isCurrentParent)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isHovered ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07),
                        lineWidth: 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(destination.isCurrentParent)
        .onHover { hovering in
            hoveredID = hovering ? destination.id : (hoveredID == destination.id ? nil : hoveredID)
        }
    }

    private var chooseFolderRow: some View {
        let isHovered = hoveredID == "choose-custom-folder"

        return Button {
            chooseCustomFolder()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20, height: 20)

                Text("Choose Folder…")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isHovered ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.32) : Color.primary.opacity(0.08),
                        lineWidth: 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isChoosingCustomFolder)
        .onHover { hovering in
            hoveredID = hovering ? "choose-custom-folder" : (hoveredID == "choose-custom-folder" ? nil : hoveredID)
        }
    }

    private func shortcutBadge(number: Int, isDisabled: Bool) -> some View {
        Text("\(number)")
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(isDisabled ? .quaternary : .secondary)
            .frame(width: 22, height: 20)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
            }
    }

    private func errorStrip(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(destructiveCoral)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(destructiveCoral.opacity(0.09))
    }

    private var footer: some View {
        HStack {
            let maxNumber = allDestinations.map(\.shortcutNumber).max() ?? 4
            Text("Press 1–\(maxNumber) to move immediately · ⌘Z to undo")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private func abbreviatedParentPath(for url: URL) -> String {
        let parentPath = url.deletingLastPathComponent().path
        let home = NSHomeDirectory()
        if parentPath == home {
            return "~"
        }
        if parentPath.hasPrefix(home + "/") {
            return "~" + parentPath.dropFirst(home.count)
        }
        return parentPath
    }

    private func move(to destinationURL: URL) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            viewModel.moveItem(item, to: destinationURL)
        }
    }

    private func closeDrawer() {
        viewModel.lastError = nil
        viewModel.showQuickMoveDrawer = false
        dismiss()
    }

    private func chooseCustomFolder() {
        guard !isChoosingCustomFolder else { return }
        isChoosingCustomFolder = true

        Task { @MainActor in
            defer { isChoosingCustomFolder = false }

            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.canCreateDirectories = true
            panel.showsHiddenFiles = false
            panel.message = "Choose a destination folder for “\(item.name)”"
            panel.prompt = "Move Here"
            panel.directoryURL = item.url.deletingLastPathComponent()

            let response: NSApplication.ModalResponse
            if let window = NSApp.keyWindow {
                response = await panel.beginSheetModal(for: window)
            } else {
                response = await panel.begin()
            }

            if response == .OK, let selectedURL = panel.url {
                move(to: selectedURL)
            }
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers

            let handled = MainActor.assumeIsolated { () -> Bool in
                guard !isChoosingCustomFolder,
                      viewModel.showQuickMoveDrawer,
                      NSApp.isActive,
                      let keyWindow = NSApp.keyWindow,
                      keyWindow.sheetParent != nil,
                      !(keyWindow is NSPanel),
                      modifiers.intersection([.command, .option, .control]).isEmpty else {
                    return false
                }

                if keyCode == 53 { // Escape
                    closeDrawer()
                    return true
                }

                if let chars,
                   chars.count == 1,
                   let shortcut = Int(chars),
                   (1...7).contains(shortcut),
                   let destination = allDestinations.first(where: { $0.shortcutNumber == shortcut && !$0.isCurrentParent }) {
                    move(to: destination.url)
                    return true
                }

                return false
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
