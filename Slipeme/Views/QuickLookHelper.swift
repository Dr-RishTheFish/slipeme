import AppKit
import QuickLookUI

@MainActor
final class QuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookCoordinator()

    private var currentURL: URL?
    private var onClose: (() -> Void)?
    private var closeObserver: NSObjectProtocol?

    private override init() {
        super.init()
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let closedPanel = notification.object as? QLPreviewPanel
            Task { @MainActor [weak self] in
                guard let self,
                      let closedPanel,
                      QLPreviewPanel.sharedPreviewPanelExists(),
                      closedPanel === QLPreviewPanel.shared() else {
                    return
                }
                self.currentURL = nil
                self.onClose?()
            }
        }
    }

    var isVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && (QLPreviewPanel.shared()?.isVisible ?? false)
    }

    @discardableResult
    func toggle(url: URL?, onClose: (() -> Void)? = nil) -> URL? {
        self.onClose = onClose
        if isVisible {
            close()
            return nil
        } else if let url {
            show(url: url, onClose: onClose)
            return url
        }
        return nil
    }

    func show(url: URL, onClose: (() -> Void)? = nil) {
        self.onClose = onClose
        currentURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    @discardableResult
    func updateIfVisible(url: URL?) -> URL? {
        guard isVisible else {
            currentURL = url
            return nil
        }
        guard let url else {
            close()
            return nil
        }
        currentURL = url
        if let panel = QLPreviewPanel.shared() {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
        }
        return url
    }

    func close() {
        currentURL = nil
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
        }
        onClose?()
    }

    // MARK: - QLPreviewPanelDataSource

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated {
            currentURL == nil ? 0 : 1
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            currentURL as NSURL?
        }
    }

    // MARK: - QLPreviewPanelDelegate

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event else { return false }
        let isSpaceOrEscape = event.type == .keyDown && (event.keyCode == 49 || event.keyCode == 53)
        if isSpaceOrEscape {
            MainActor.assumeIsolated {
                close()
            }
            return true
        }
        return false
    }
}
