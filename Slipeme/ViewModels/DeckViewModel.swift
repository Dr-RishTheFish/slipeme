import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class DeckViewModel {
    private enum SwipeAction {
        case left(item: FileItem, originalIndex: Int)
        case right(item: FileItem, originalIndex: Int)
        case up(item: FileItem, originalIndex: Int)
        case moved(item: FileItem, movedURL: URL, originalIndex: Int)
        case pairedArchive(archive: FileItem, archiveIndex: Int, keptFolder: FileItem?, folderIndex: Int?)

        var primaryItemID: URL {
            switch self {
            case .left(let item, _), .right(let item, _), .up(let item, _), .moved(let item, _, _):
                return item.id
            case .pairedArchive(let archive, _, _, _):
                return archive.id
            }
        }
    }

    var selectedFolderURL: URL?
    var deck: [FileItem] = []
    var activeFilter: DeckFilter = .all
    var keptItems: [FileItem] = []
    var stagedForTrash: [FileItem] = []
    var skippedItems: [FileItem] = []
    var movedItems: [FileItem] = []
    var totalScannedCount: Int = 0
    var isScanning: Bool = false
    var isCommittingTrash: Bool = false
    var lastError: String?
    var showTrashQueue: Bool = false
    var showQuickMoveDrawer: Bool = false
    var quickLookURL: URL?

    private let sessionStore: SessionStore
    private var history: [SwipeAction] = []
    private var scanTask: Task<Void, Never>?
    private var activeScanID = UUID()
    private var sessionStoreRevision: Int = 0

    init(sessionStore: SessionStore = SessionStore()) {
        self.sessionStore = sessionStore
    }

    var filteredDeck: [FileItem] {
        guard activeFilter != .all else { return deck }
        return deck.filter { activeFilter.matches($0) }
    }

    func count(for filter: DeckFilter) -> Int {
        guard filter != .all else { return deck.count }
        return deck.reduce(into: 0) { count, item in
            if filter.matches(item) {
                count += 1
            }
        }
    }

    var recentMoveDestinations: [URL] {
        _ = sessionStoreRevision
        return sessionStore.recentMoveFolders()
    }

    var canUndo: Bool {
        !history.isEmpty
    }

    var totalReclaimedBytes: Int64 {
        stagedForTrash.reduce(0) { $0 + max(0, $1.sizeBytes) }
    }

    var totalReviewedAndPendingBytes: Int64 {
        let allItems = deck + keptItems + stagedForTrash + skippedItems + movedItems
        return allItems.reduce(0) { $0 + max(0, $1.sizeBytes) }
    }

    var reclaimedFraction: Double {
        let total = totalReviewedAndPendingBytes
        guard total > 0 else { return 0 }
        return min(1.0, max(0.0, Double(totalReclaimedBytes) / Double(total)))
    }

    var formattedReclaimedSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, totalReclaimedBytes), countStyle: .file)
    }

    var progressText: String {
        guard selectedFolderURL != nil else { return "" }
        if isScanning { return "Scanning…" }

        let reviewedCount = keptItems.count + stagedForTrash.count + skippedItems.count + movedItems.count
        let activeTotal = reviewedCount + deck.count

        if activeTotal == 0 {
            let rememberedCount = keptInSessionMemoryCount
            return rememberedCount > 0
                ? "All caught up · \(rememberedCount) kept"
                : "Folder is empty"
        }

        return "\(reviewedCount) / \(activeTotal) reviewed"
    }

    var keptInSessionMemoryCount: Int {
        _ = sessionStoreRevision
        guard let folderURL = selectedFolderURL else { return 0 }
        return sessionStore.keptCount(in: folderURL)
    }

    /// Scans `url` off the main actor, filtering out items already remembered as kept.
    func loadFolder(_ url: URL) {
        scanTask?.cancel()

        let standardizedURL = url.standardizedFileURL
        let scanID = UUID()
        activeScanID = scanID

        selectedFolderURL = standardizedURL
        deck = []
        activeFilter = .all
        keptItems = []
        stagedForTrash = []
        skippedItems = []
        movedItems = []
        history = []
        totalScannedCount = 0
        lastError = nil
        showQuickMoveDrawer = false
        quickLookURL = nil
        isScanning = true
        sessionStoreRevision &+= 1

        let store = sessionStore

        scanTask = Task { [weak self] in
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    let analyzed = try SmartDeckAnalyzer.analyzeFolder(at: standardizedURL)
                    let unkept = analyzed.filter { !store.isKept($0, in: standardizedURL) }
                    return (total: analyzed.count, deck: unkept)
                }.value

                guard let self, !Task.isCancelled, self.activeScanID == scanID else { return }
                self.totalScannedCount = result.total
                self.deck = result.deck
                self.isScanning = false
                self.sessionStoreRevision &+= 1
            } catch is CancellationError {
                // Superseded by a newer folder selection.
            } catch {
                guard let self, !Task.isCancelled, self.activeScanID == scanID else { return }
                self.lastError = error.localizedDescription
                self.isScanning = false
            }
        }
    }

    /// Stages the item for Trash (swipe left).
    func swipeLeft(_ item: FileItem) {
        guard let index = deck.firstIndex(where: { $0.id == item.id }) else { return }
        deck.remove(at: index)
        if !stagedForTrash.contains(where: { $0.id == item.id }) {
            stagedForTrash.append(item)
        }
        history.append(.left(item: item, originalIndex: index))
        syncQuickLookAfterDeckChange(swipedItem: item)
    }

    /// Marks the item as kept and persists its signature for the current folder (swipe right).
    func swipeRight(_ item: FileItem) {
        guard let index = deck.firstIndex(where: { $0.id == item.id }) else { return }
        deck.remove(at: index)
        if !keptItems.contains(where: { $0.id == item.id }) {
            keptItems.append(item)
        }
        if let folderURL = selectedFolderURL {
            sessionStore.markKept(item, in: folderURL)
            sessionStoreRevision &+= 1
        }
        history.append(.right(item: item, originalIndex: index))
        syncQuickLookAfterDeckChange(swipedItem: item)
    }

    /// Skips the item for this session without remembering it as kept (swipe up).
    func swipeUp(_ item: FileItem) {
        guard let index = deck.firstIndex(where: { $0.id == item.id }) else { return }
        deck.remove(at: index)
        if !skippedItems.contains(where: { $0.id == item.id }) {
            skippedItems.append(item)
        }
        history.append(.up(item: item, originalIndex: index))
        syncQuickLookAfterDeckChange(swipedItem: item)
    }

    /// Reveals the item in Finder without removing it from the deck.
    func revealInFinder(_ item: FileItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    /// Marks the paired extracted folder as kept (if in deck) and stages the archive for Trash as one undoable action.
    func keepPairedFolderAndStageArchive(_ archiveItem: FileItem) {
        guard let archiveIndex = deck.firstIndex(where: { $0.id == archiveItem.id }) else { return }

        var keptFolder: FileItem?
        var folderIndex: Int?

        if let pairedURL = archiveItem.pairedFolderURL?.standardizedFileURL,
           let matchedIndex = deck.firstIndex(where: { $0.url.standardizedFileURL == pairedURL && $0.id != archiveItem.id }) {
            keptFolder = deck[matchedIndex]
            folderIndex = matchedIndex
        }

        // Remove higher index first so earlier positions stay intact during removal.
        if let matchedFolder = keptFolder, let matchedIndex = folderIndex {
            if matchedIndex > archiveIndex {
                deck.remove(at: matchedIndex)
                deck.remove(at: archiveIndex)
            } else {
                deck.remove(at: archiveIndex)
                deck.remove(at: matchedIndex)
            }

            if !keptItems.contains(where: { $0.id == matchedFolder.id }) {
                keptItems.append(matchedFolder)
            }
            if let folderURL = selectedFolderURL {
                sessionStore.markKept(matchedFolder, in: folderURL)
                sessionStoreRevision &+= 1
            }
        } else {
            deck.remove(at: archiveIndex)
        }

        if !stagedForTrash.contains(where: { $0.id == archiveItem.id }) {
            stagedForTrash.append(archiveItem)
        }

        history.append(
            .pairedArchive(
                archive: archiveItem,
                archiveIndex: archiveIndex,
                keptFolder: keptFolder,
                folderIndex: folderIndex
            )
        )
        syncQuickLookAfterDeckChange(swipedItem: archiveItem)
    }

    /// Moves `item` into `destinationFolder` with collision-safe naming and records a reversible move in undo history.
    func moveItem(_ item: FileItem, to destinationFolder: URL) {
        guard let index = deck.firstIndex(where: { $0.id == item.id }) else { return }

        let standardizedDestination = destinationFolder.standardizedFileURL
        if item.url.deletingLastPathComponent().standardizedFileURL == standardizedDestination {
            showQuickMoveDrawer = false
            return
        }

        let targetURL = Self.collisionSafeDestinationURL(
            for: item.url,
            in: standardizedDestination,
            isDirectory: item.isDirectory
        )

        do {
            try FileManager.default.moveItem(at: item.url, to: targetURL)
            deck.remove(at: index)
            if !movedItems.contains(where: { $0.id == item.id }) {
                movedItems.append(item)
            }

            if !Self.isBuiltInMoveDestination(standardizedDestination) {
                sessionStore.recordMoveFolder(standardizedDestination)
                sessionStoreRevision &+= 1
            }

            history.append(.moved(item: item, movedURL: targetURL, originalIndex: index))
            lastError = nil
            showQuickMoveDrawer = false
            syncQuickLookAfterDeckChange(swipedItem: item)
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Reverts the most recent swipe or move decision and restores the item(s) to the deck.
    func undo() {
        guard let action = history.popLast() else { return }

        switch action {
        case .left(let removed, let originalIndex):
            stagedForTrash.removeAll { $0.id == removed.id }
            insertBackIntoDeck(removed, preferredIndex: originalIndex)

        case .right(let kept, let originalIndex):
            keptItems.removeAll { $0.id == kept.id }
            if let folderURL = selectedFolderURL {
                sessionStore.unmarkKept(kept, in: folderURL)
                sessionStoreRevision &+= 1
            }
            insertBackIntoDeck(kept, preferredIndex: originalIndex)

        case .up(let skipped, let originalIndex):
            skippedItems.removeAll { $0.id == skipped.id }
            insertBackIntoDeck(skipped, preferredIndex: originalIndex)

        case .moved(let item, let movedURL, let originalIndex):
            do {
                try FileManager.default.moveItem(at: movedURL, to: item.url)
                movedItems.removeAll { $0.id == item.id }
                lastError = nil
                insertBackIntoDeck(item, preferredIndex: originalIndex)
            } catch {
                lastError = error.localizedDescription
            }

        case .pairedArchive(let archive, let archiveIndex, let keptFolder, let folderIndex):
            stagedForTrash.removeAll { $0.id == archive.id }
            if let folder = keptFolder {
                keptItems.removeAll { $0.id == folder.id }
                if let folderURL = selectedFolderURL {
                    sessionStore.unmarkKept(folder, in: folderURL)
                    sessionStoreRevision &+= 1
                }
            }

            if let folder = keptFolder, let folderIndex {
                if folderIndex < archiveIndex {
                    insertBackIntoDeck(folder, preferredIndex: folderIndex)
                    insertBackIntoDeck(archive, preferredIndex: archiveIndex)
                } else {
                    insertBackIntoDeck(archive, preferredIndex: archiveIndex)
                    insertBackIntoDeck(folder, preferredIndex: folderIndex)
                }
            } else {
                insertBackIntoDeck(archive, preferredIndex: archiveIndex)
            }
        }

        if quickLookURL != nil {
            quickLookURL = filteredDeck.first?.url
        }
    }

    /// Removes an item from the trash queue and places it back on top of the deck.
    func restoreFromQueue(_ item: FileItem) {
        guard let trashIndex = stagedForTrash.firstIndex(where: { $0.id == item.id }) else { return }
        stagedForTrash.remove(at: trashIndex)
        history.removeAll { $0.primaryItemID == item.id }

        if !deck.contains(where: { $0.id == item.id }) {
            deck.insert(item, at: 0)
        }

        if quickLookURL != nil {
            quickLookURL = filteredDeck.first?.url
        }
    }

    /// Moves all staged items to macOS Trash via `FileManager.default.trashItem`.
    func commitTrash() {
        guard !isCommittingTrash, !stagedForTrash.isEmpty else { return }

        isCommittingTrash = true
        lastError = nil
        let itemsToTrash = stagedForTrash

        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                var trashedIDs: Set<URL> = []
                var failures: [(item: FileItem, message: String)] = []

                for item in itemsToTrash {
                    do {
                        try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                        trashedIDs.insert(item.id)
                    } catch {
                        failures.append((item, "\(item.name): \(error.localizedDescription)"))
                    }
                }

                return (trashedIDs: trashedIDs, failures: failures)
            }.value

            guard let self else { return }
            self.stagedForTrash.removeAll { outcome.trashedIDs.contains($0.id) }
            self.history.removeAll { action in
                switch action {
                case .left(let item, _), .pairedArchive(let item, _, _, _):
                    return outcome.trashedIDs.contains(item.id)
                default:
                    return false
                }
            }

            if outcome.failures.isEmpty {
                self.showTrashQueue = false
            } else {
                self.lastError = outcome.failures.map(\.message).joined(separator: "\n")
            }

            self.isCommittingTrash = false
        }
    }

    /// Clears remembered kept signatures for the active folder and reloads previously kept items into the deck.
    func resetKeptForCurrentFolder() {
        guard let folderURL = selectedFolderURL else { return }

        scanTask?.cancel()
        sessionStore.resetFolder(folderURL)
        sessionStoreRevision &+= 1

        keptItems = []
        history.removeAll { action in
            switch action {
            case .right, .pairedArchive:
                return true
            default:
                return false
            }
        }

        let excludedIDs = Set(stagedForTrash.map(\.id))
            .union(skippedItems.map(\.id))
            .union(movedItems.map(\.id))
        let scanID = UUID()
        activeScanID = scanID
        isScanning = true
        lastError = nil

        scanTask = Task { [weak self] in
            do {
                let analyzed = try await Task.detached(priority: .userInitiated) {
                    try SmartDeckAnalyzer.analyzeFolder(at: folderURL)
                }.value

                guard let self, !Task.isCancelled, self.activeScanID == scanID else { return }
                self.totalScannedCount = analyzed.count
                self.deck = analyzed.filter { !excludedIDs.contains($0.id) }
                self.isScanning = false
                if self.quickLookURL != nil {
                    self.quickLookURL = self.filteredDeck.first?.url
                }
            } catch is CancellationError {
                // Superseded by a newer folder load.
            } catch {
                guard let self, !Task.isCancelled, self.activeScanID == scanID else { return }
                self.lastError = error.localizedDescription
                self.isScanning = false
            }
        }
    }

    // MARK: - Helpers

    private func insertBackIntoDeck(_ item: FileItem, preferredIndex: Int) {
        guard !deck.contains(where: { $0.id == item.id }) else { return }
        let safeIndex = min(max(0, preferredIndex), deck.count)
        deck.insert(item, at: safeIndex)
    }

    private func syncQuickLookAfterDeckChange(swipedItem: FileItem) {
        if quickLookURL == swipedItem.url {
            quickLookURL = filteredDeck.first?.url
        }
    }

    private static func collisionSafeDestinationURL(
        for sourceURL: URL,
        in destinationFolder: URL,
        isDirectory: Bool
    ) -> URL {
        let fileManager = FileManager.default
        let originalName = sourceURL.lastPathComponent
        let initialCandidate = destinationFolder.appendingPathComponent(originalName)
        if !fileManager.fileExists(atPath: initialCandidate.path) {
            return initialCandidate
        }

        let ext = sourceURL.pathExtension
        let hasCompoundTarGz = !isDirectory && originalName.lowercased().hasSuffix(".tar.gz") && originalName.count > 7
        let stem: String
        let suffixWithDot: String

        if hasCompoundTarGz {
            stem = String(originalName.dropLast(7))
            suffixWithDot = String(originalName.suffix(7))
        } else if !isDirectory && !ext.isEmpty {
            stem = sourceURL.deletingPathExtension().lastPathComponent
            suffixWithDot = ".\(ext)"
        } else {
            stem = originalName
            suffixWithDot = ""
        }

        var counter = 2
        while true {
            let candidateName = "\(stem) \(counter)\(suffixWithDot)"
            let candidateURL = destinationFolder.appendingPathComponent(candidateName)
            if !fileManager.fileExists(atPath: candidateURL.path) {
                return candidateURL
            }
            counter += 1
        }
    }

    private static func isBuiltInMoveDestination(_ folderURL: URL) -> Bool {
        let targetPath = folderURL.standardizedFileURL.path
        if targetPath == "/Applications" {
            return true
        }
        let standardDirs: [FileManager.SearchPathDirectory] = [
            .documentDirectory,
            .picturesDirectory,
            .desktopDirectory,
            .applicationDirectory
        ]
        for dir in standardDirs {
            if let url = FileManager.default.urls(for: dir, in: .userDomainMask).first?.standardizedFileURL,
               url.path == targetPath {
                return true
            }
        }
        if let localApp = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first?.standardizedFileURL,
           localApp.path == targetPath {
            return true
        }
        return false
    }
}
