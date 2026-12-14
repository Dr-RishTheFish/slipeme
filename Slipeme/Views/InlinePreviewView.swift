import AppKit
import AVFoundation
import Observation
import PDFKit
import SwiftUI

enum InlinePreviewKind: Equatable {
    case pdf
    case video
    case audio

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "pdf":
            self = .pdf
        case "mp4", "mov", "m4v":
            self = .video
        case "mp3", "m4a", "wav", "aac":
            self = .audio
        default:
            return nil
        }
    }
}

struct InlinePreviewView: View {
    let item: FileItem
    let kind: InlinePreviewKind

    var body: some View {
        switch kind {
        case .pdf:
            InlinePDFPeekView(item: item)
        case .video, .audio:
            InlineMediaPeekView(item: item, isVideo: kind == .video)
        }
    }
}

// MARK: - PDF Peek

private struct InlinePDFPeekView: View {
    let item: FileItem

    @Environment(\.displayScale) private var displayScale
    @State private var renderer: PDFDocumentRenderer?
    @State private var pageIndex: Int = 0
    @State private var pageCount: Int = 0
    @State private var pageImage: NSImage?
    @State private var didFailLoad = false

    var body: some View {
        ZStack {
            if let pageImage {
                Image(nsImage: pageImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 340, maxHeight: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.12), radius: 8, x: 0, y: 3)
                    .padding(.top, 8)
                    .padding(.bottom, pageCount > 0 ? 32 : 10)
            } else if didFailLoad {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 88, height: 88)
            } else {
                ProgressView()
                    .controlSize(.small)
            }

            if pageCount > 0 {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Button {
                            guard pageIndex > 0 else { return }
                            pageIndex -= 1
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(pageIndex <= 0)
                        .opacity(pageIndex <= 0 ? 0.35 : 0.9)

                        Text("\(pageIndex + 1) / \(pageCount)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.primary.opacity(0.85))

                        Button {
                            guard pageIndex + 1 < pageCount else { return }
                            pageIndex += 1
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(pageIndex + 1 >= pageCount)
                        .opacity(pageIndex + 1 >= pageCount ? 0.35 : 0.9)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                    .padding(.bottom, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: PDFRenderKey(itemID: item.id, pageIndex: pageIndex)) {
            await renderCurrentPage()
        }
        .onChange(of: item.id) { _, _ in
            renderer = nil
            pageIndex = 0
            pageCount = 0
            pageImage = nil
            didFailLoad = false
        }
    }

    private func renderCurrentPage() async {
        let activeRenderer: PDFDocumentRenderer
        if let existing = renderer, existing.url == item.url {
            activeRenderer = existing
        } else {
            let created = PDFDocumentRenderer(url: item.url)
            renderer = created
            activeRenderer = created
        }

        let scale = max(displayScale, 1.0)
        let targetPixelSize = CGSize(width: 340 * scale, height: 150 * scale)
        let targetPage = pageIndex

        let result = await Task.detached(priority: .userInitiated) {
            activeRenderer.renderPage(at: targetPage, pixelSize: targetPixelSize)
        }.value

        guard !Task.isCancelled else { return }

        if result.pageCount == 0 || result.cgImage == nil {
            pageCount = result.pageCount
            pageImage = nil
            didFailLoad = true
            return
        }

        pageCount = result.pageCount
        if pageIndex >= result.pageCount {
            pageIndex = max(0, result.pageCount - 1)
        }
        if let cgImage = result.cgImage {
            let pointSize = NSSize(
                width: CGFloat(cgImage.width) / scale,
                height: CGFloat(cgImage.height) / scale
            )
            pageImage = NSImage(cgImage: cgImage, size: pointSize)
            didFailLoad = false
        }
    }
}

private struct PDFRenderKey: Equatable {
    let itemID: FileItem.ID
    let pageIndex: Int
}

private final class PDFDocumentRenderer: @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var cachedDocument: PDFDocument?
    private var didAttemptLoad = false

    init(url: URL) {
        self.url = url
    }

    func renderPage(at index: Int, pixelSize: CGSize) -> (pageCount: Int, cgImage: CGImage?) {
        lock.lock()
        defer { lock.unlock() }

        if !didAttemptLoad {
            cachedDocument = PDFDocument(url: url)
            didAttemptLoad = true
        }

        guard let document = cachedDocument, document.pageCount > 0 else {
            return (0, nil)
        }

        let clampedIndex = max(0, min(document.pageCount - 1, index))
        guard let page = document.page(at: clampedIndex) else {
            return (document.pageCount, nil)
        }

        let thumb = page.thumbnail(of: pixelSize, for: .mediaBox)
        var rect = CGRect(origin: .zero, size: thumb.size)
        let cgImage = thumb.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        return (document.pageCount, cgImage)
    }
}

// MARK: - Audio / Video Peek

private struct InlineMediaPeekView: View {
    let item: FileItem
    let isVideo: Bool

    @State private var controller = InlineMediaController()

    var body: some View {
        ZStack(alignment: .bottom) {
            if isVideo, let player = controller.player {
                AVPlayerLayerView(player: player)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 44)
            } else {
                audioVisual
                    .padding(.bottom, 30)
            }

            controlsBar
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            controller.load(url: item.url)
        }
        .onChange(of: item.id) { _, _ in
            controller.load(url: item.url)
        }
        .onDisappear {
            controller.teardown()
        }
    }

    private var audioVisual: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.05))
                    .frame(width: 60, height: 60)
                    .overlay {
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                    }

                Image(systemName: controller.isPlaying ? "waveform" : "speaker.wave.2")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(controller.isPlaying ? Color.accentColor : Color.secondary)
                    .symbolEffect(.variableColor.iterative, isActive: controller.isPlaying)
            }

            Text(item.fileExtension.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var controlsBar: some View {
        HStack(spacing: 10) {
            Button {
                controller.togglePlayback()
            } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!controller.isReady)

            MediaScrubBar(
                progress: controller.progress,
                isEnabled: controller.duration > 0
            ) { fraction in
                controller.seek(to: fraction)
            }

            Text(timeLabel)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
    }

    private var timeLabel: String {
        let current = formatTime(controller.currentTime)
        let total = controller.duration > 0 ? formatTime(controller.duration) : "--:--"
        return "\(current) / \(total)"
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let rounded = Int(seconds.rounded(.down))
        let mins = rounded / 60
        let secs = rounded % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

private struct MediaScrubBar: View {
    let progress: Double
    let isEnabled: Bool
    let onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            let clamped = max(0, min(1, progress))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .frame(height: 4)

                Capsule()
                    .fill(Color.primary.opacity(0.75))
                    .frame(width: max(4, proxy.size.width * clamped), height: 4)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isEnabled, proxy.size.width > 0 else { return }
                        let fraction = max(0, min(1, Double(value.location.x / proxy.size.width)))
                        onSeek(fraction)
                    }
            )
        }
        .frame(height: 16)
    }
}

private struct AVPlayerLayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerHostView {
        let view = PlayerHostView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ nsView: PlayerHostView, context: Context) {
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
        }
    }

    final class PlayerHostView: NSView {
        let playerLayer = AVPlayerLayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer = playerLayer
        }

        required init?(coder: NSCoder) {
            nil
        }
    }
}

@MainActor
@Observable
private final class InlineMediaController {
    var player: AVPlayer?
    var isPlaying = false
    var isReady = false
    var currentTime: Double = 0
    var duration: Double = 0

    private var loadedURL: URL?
    private var timeObserverToken: Any?
    private var endObserverToken: NSObjectProtocol?
    private var durationTask: Task<Void, Never>?

    var progress: Double {
        guard duration > 0 else { return 0 }
        return max(0, min(1, currentTime / duration))
    }

    func load(url: URL) {
        if loadedURL == url, player != nil { return }
        teardown()
        loadedURL = url

        let asset = AVURLAsset(url: url)
        let playerItem = AVPlayerItem(asset: asset)
        let avPlayer = AVPlayer(playerItem: playerItem)
        avPlayer.actionAtItemEnd = .pause
        self.player = avPlayer
        self.isReady = true

        let interval = CMTime(seconds: 0.08, preferredTimescale: 600)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = CMTimeGetSeconds(time)
            MainActor.assumeIsolated {
                guard let self, seconds.isFinite else { return }
                self.currentTime = max(0, seconds)
            }
        }

        endObserverToken = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isPlaying = false
            }
        }

        durationTask = Task { [weak self] in
            if let loadedDuration = try? await asset.load(.duration) {
                let seconds = CMTimeGetSeconds(loadedDuration)
                guard let self, !Task.isCancelled, seconds.isFinite, seconds > 0 else { return }
                self.duration = seconds
            }
        }
    }

    func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0 && currentTime >= max(0, duration - 0.05) {
                player.seek(to: .zero)
                currentTime = 0
            }
            player.play()
            isPlaying = true
        }
    }

    func seek(to fraction: Double) {
        guard let player, duration > 0 else { return }
        let targetSeconds = max(0, min(duration, fraction * duration))
        let cmTime = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        currentTime = targetSeconds
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func teardown() {
        durationTask?.cancel()
        durationTask = nil

        if let endObserverToken {
            NotificationCenter.default.removeObserver(endObserverToken)
            self.endObserverToken = nil
        }

        if let timeObserverToken, let player {
            player.removeTimeObserver(timeObserverToken)
            self.timeObserverToken = nil
        }

        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        loadedURL = nil
        isPlaying = false
        isReady = false
        currentTime = 0
        duration = 0
    }
}
