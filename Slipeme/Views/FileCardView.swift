import AppKit
import QuickLookThumbnailing
import SwiftUI

struct FileCardView: View {
    static let cardWidth: CGFloat = 420
    static let cardHeight: CGFloat = 386

    let item: FileItem
    var onRevealInFinder: (() -> Void)? = nil
    var onKeepPairedFolderAndStageArchive: (() -> Void)? = nil

    @Environment(\.displayScale) private var displayScale
    @State private var thumbnailImage: NSImage?
    @State private var isContentThumbnail = false
    @State private var isHoveringReveal = false
    @State private var isHoveringPairedAction = false

    private let pairedActionTint = Color(red: 0.72, green: 0.45, blue: 0.18)

    var body: some View {
        VStack(spacing: 0) {
            previewArea
                .frame(height: 194)
                .frame(maxWidth: .infinity)
                .background(Color.primary.opacity(0.025))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 1)
                }

            metadataArea
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 20)
                .padding(.vertical, 13)
        }
        .frame(width: Self.cardWidth, height: Self.cardHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .task(id: item.id) {
            await loadPreview()
        }
    }

    @ViewBuilder
    private var previewArea: some View {
        ZStack(alignment: .topTrailing) {
            if item.isDirectory {
                folderPeekPreview
            } else if let inlineKind = InlinePreviewKind(fileExtension: item.fileExtension) {
                InlinePreviewView(item: item, kind: inlineKind)
            } else if let thumbnailImage, isContentThumbnail {
                Image(nsImage: thumbnailImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 360, maxHeight: 162)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.12), radius: 10, x: 0, y: 4)
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let iconImage = thumbnailImage ?? NSWorkspace.shared.icon(forFile: item.url.path)
                Image(nsImage: iconImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 86, height: 86)
                    .shadow(color: .black.opacity(0.08), radius: 6, x: 0, y: 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if !item.fileExtension.isEmpty && !item.isDirectory {
                Text(item.fileExtension.uppercased())
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                    }
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
    }

    private var folderPeekPreview: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 68, height: 68)

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Label("Folder Peek", systemImage: "folder")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text(folderBadgeText)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }

                Divider()
                    .opacity(0.4)

                if item.folderPeekItems.isEmpty {
                    Text("No visible items inside")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(item.folderPeekItems.prefix(4).enumerated()), id: \.offset) { _, childName in
                            HStack(spacing: 6) {
                                Image(systemName: childName.contains(".") ? "doc" : "folder")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 12)
                                Text(childName)
                                    .font(.caption)
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: 138, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.45), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var metadataArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.name)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)

            if !item.clutterSignals.isEmpty {
                SignalFlowLayout(spacing: 6) {
                    ForEach(item.clutterSignals) { signal in
                        let tint = signalTint(for: signal)
                        Label(signal.label, systemImage: signal.symbolName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(tint.opacity(0.11), in: Capsule())
                            .overlay {
                                Capsule()
                                    .strokeBorder(tint.opacity(0.22), lineWidth: 1)
                            }
                    }
                }
            }

            if let pairedFolderName = item.pairedFolderName {
                let archiveLabel = item.fileExtension.isEmpty ? "archive" : ".\(item.fileExtension)"
                Button {
                    onKeepPairedFolderAndStageArchive?()
                } label: {
                    Label("Keep \"\(pairedFolderName)/\" & Stage \(archiveLabel)", systemImage: "checkmark.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(pairedActionTint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            pairedActionTint.opacity(isHoveringPairedAction ? 0.18 : 0.11),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .strokeBorder(pairedActionTint.opacity(isHoveringPairedAction ? 0.45 : 0.26), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .disabled(onKeepPairedFolderAndStageArchive == nil)
                .onHover { hovering in
                    isHoveringPairedAction = hovering
                }
                .help("Keep extracted folder \"\(pairedFolderName)/\" and move \(archiveLabel) to Trash Queue")
            }

            Spacer(minLength: 2)

            HStack(spacing: 8) {
                Text(metadataLine)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                if let onRevealInFinder {
                    Button(action: onRevealInFinder) {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isHoveringReveal ? .primary : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(
                                Color.primary.opacity(isHoveringReveal ? 0.08 : 0.04),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        isHoveringReveal = hovering
                    }
                    .help("Reveal in Finder (R)")
                }
            }
        }
    }

    private var folderBadgeText: String {
        let count = item.folderPeekItems.count
        if count == 0 { return "Empty" }
        if count >= 4 { return "4+ items" }
        return "\(count) \(count == 1 ? "item" : "items")"
    }

    private var metadataLine: String {
        var parts = [item.formattedSize, item.formattedAge]
        if item.isDirectory {
            parts.append("folder")
        } else if !item.fileExtension.isEmpty {
            parts.append(".\(item.fileExtension)")
        }
        return parts.joined(separator: " · ")
    }

    private func signalTint(for signal: ClutterSignal) -> Color {
        switch signal {
        case .installer:
            return Color(red: 0.85, green: 0.50, blue: 0.12)
        case .duplicateName:
            return Color(red: 0.86, green: 0.30, blue: 0.28)
        case .archiveWithExtractedFolder:
            return Color(red: 0.72, green: 0.45, blue: 0.18)
        case .largeFile:
            return Color(red: 0.26, green: 0.48, blue: 0.82)
        case .staleFile:
            return Color.secondary
        }
    }

    private func loadPreview() async {
        thumbnailImage = nil
        isContentThumbnail = false
        guard !item.isDirectory, InlinePreviewKind(fileExtension: item.fileExtension) == nil else {
            return
        }

        let request = QLThumbnailGenerator.Request(
            fileAt: item.url,
            size: CGSize(width: 360, height: 162),
            scale: max(displayScale, 1.0),
            representationTypes: .all
        )

        do {
            let representation = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            guard !Task.isCancelled else { return }
            isContentThumbnail = representation.type == .thumbnail || representation.type == .lowQualityThumbnail
            thumbnailImage = representation.nsImage
        } catch {
            guard !Task.isCancelled else { return }
            isContentThumbnail = false
            thumbnailImage = NSWorkspace.shared.icon(forFile: item.url.path)
        }
    }
}

private struct SignalFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0, currentX + size.width > maxWidth {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }

        return CGSize(width: proposal.width ?? currentX, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX, currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
