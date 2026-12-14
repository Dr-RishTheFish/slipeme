import Foundation
import Testing
@testable import Slipeme

@Suite("Deck Next-Wave Features Tests")
struct DeckFeaturesTests {

    // MARK: - Helpers

    private func makeTempFolder(prefix: String = "SlipemeFeaturesTests") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func removeTempFolder(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    private func createFile(
        in folder: URL,
        name: String,
        content: String = "sample payload",
        modifiedDate: Date? = nil
    ) throws -> URL {
        let fileURL = folder.appendingPathComponent(name)
        try Data(content.utf8).write(to: fileURL)
        if let modifiedDate {
            try FileManager.default.setAttributes(
                [.modificationDate: modifiedDate],
                ofItemAtPath: fileURL.path
            )
        }
        return fileURL
    }

    @discardableResult
    private func createDirectory(
        in folder: URL,
        name: String,
        childFiles: [String] = []
    ) throws -> URL {
        let dirURL = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        for child in childFiles {
            try createFile(in: dirURL, name: child)
        }
        return dirURL
    }

    private func makeIsolatedDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "com.slipeme.tests.features.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    @MainActor
    private func waitForScanCompletion(_ viewModel: DeckViewModel) async throws {
        for _ in 0..<200 {
            if !viewModel.isScanning {
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("Timed out waiting for DeckViewModel scan to complete")
    }

    // MARK: - DeckFilter & Reclaim Meter Tests

    @Test("DeckFilter counts and filteredDeck work across all filter categories")
    @MainActor
    func deckFilterCountsAndFiltering() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let staleDate = now.addingTimeInterval(-45 * 86_400)
        let folder = URL(fileURLWithPath: "/tmp/slipeme-filter-deck", isDirectory: true)

        let entries = [
            FileEntry(url: folder.appendingPathComponent("App.dmg"), sizeBytes: 1_000, modifiedDate: now),
            FileEntry(url: folder.appendingPathComponent("Report copy.pdf"), sizeBytes: 2_000, modifiedDate: now),
            FileEntry(url: folder.appendingPathComponent("Archive.zip"), sizeBytes: 3_000, modifiedDate: now),
            FileEntry(
                url: folder.appendingPathComponent("Archive"),
                sizeBytes: 4_000,
                modifiedDate: now,
                isDirectory: true,
                folderPeekItems: ["readme.txt"]
            ),
            FileEntry(url: folder.appendingPathComponent("BigVideo.mov"), sizeBytes: 150 * 1024 * 1024, modifiedDate: now),
            FileEntry(url: folder.appendingPathComponent("OldNotes.txt"), sizeBytes: 500, modifiedDate: staleDate)
        ]

        let analyzed = SmartDeckAnalyzer.analyze(entries: entries, now: now)
        let viewModel = DeckViewModel(sessionStore: SessionStore(userDefaults: defaults))
        viewModel.deck = analyzed

        #expect(viewModel.count(for: .all) == 6)
        #expect(viewModel.count(for: .installers) == 1)
        #expect(viewModel.count(for: .duplicates) == 1)
        #expect(viewModel.count(for: .archives) == 1)
        #expect(viewModel.count(for: .large) == 1)
        #expect(viewModel.count(for: .stale) == 1)

        viewModel.activeFilter = .installers
        #expect(viewModel.filteredDeck.map(\.name) == ["App.dmg"])

        viewModel.activeFilter = .duplicates
        #expect(viewModel.filteredDeck.map(\.name) == ["Report copy.pdf"])

        viewModel.activeFilter = .archives
        #expect(viewModel.filteredDeck.map(\.name) == ["Archive.zip"])

        viewModel.activeFilter = .large
        #expect(viewModel.filteredDeck.map(\.name) == ["BigVideo.mov"])

        viewModel.activeFilter = .stale
        #expect(viewModel.filteredDeck.map(\.name) == ["OldNotes.txt"])

        viewModel.activeFilter = .all
        #expect(viewModel.filteredDeck.count == 6)

        // Verify reclaim meter updates cleanly when staging the large file
        let bigVideo = analyzed.first { $0.name == "BigVideo.mov" }!
        viewModel.swipeLeft(bigVideo)
        #expect(viewModel.totalReclaimedBytes == bigVideo.sizeBytes)
        #expect(viewModel.totalReviewedAndPendingBytes >= bigVideo.sizeBytes)
        #expect(viewModel.reclaimedFraction > 0.99)
    }

    // MARK: - Pairwise Archive Tests

    @Test("SmartDeckAnalyzer populates pairedFolderURL and pairedFolderName for matched archives")
    func pairedArchiveDetectionMetadata() throws {
        let folder = try makeTempFolder()
        defer { removeTempFolder(folder) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        try createFile(in: folder, name: "comparchfinalquestions.zip", modifiedDate: now)
        let extractedDir = try createDirectory(
            in: folder,
            name: "comparchfinalquestions",
            childFiles: ["exam.pdf"]
        )
        try createFile(in: folder, name: "standalone.zip", modifiedDate: now)

        let items = try SmartDeckAnalyzer.analyzeFolder(at: folder, now: now)
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })

        let matchedArchive = try #require(byName["comparchfinalquestions.zip"])
        #expect(matchedArchive.clutterSignals.contains(.archiveWithExtractedFolder))
        #expect(matchedArchive.pairedFolderName == "comparchfinalquestions")
        #expect(matchedArchive.pairedFolderURL?.standardizedFileURL == extractedDir.standardizedFileURL)

        let unmatchedArchive = try #require(byName["standalone.zip"])
        #expect(unmatchedArchive.pairedFolderName == nil)
        #expect(unmatchedArchive.pairedFolderURL == nil)
    }

    @Test("keepPairedFolderAndStageArchive marks sibling folder kept, stages archive, and undoes cleanly")
    @MainActor
    func keepPairedFolderAndStageArchiveWithUndo() async throws {
        let folder = try makeTempFolder()
        defer { removeTempFolder(folder) }

        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        try createFile(in: folder, name: "comparchfinalquestions.zip", content: "zip-bytes", modifiedDate: now)
        try createDirectory(in: folder, name: "comparchfinalquestions", childFiles: ["q1.pdf"])
        try createFile(in: folder, name: "other.txt", content: "other", modifiedDate: now)

        let store = SessionStore(userDefaults: defaults)
        let viewModel = DeckViewModel(sessionStore: store)
        viewModel.loadFolder(folder)
        try await waitForScanCompletion(viewModel)

        #expect(viewModel.deck.count == 3)
        let archiveItem = try #require(viewModel.deck.first { $0.name == "comparchfinalquestions.zip" })
        let folderItem = try #require(viewModel.deck.first { $0.name == "comparchfinalquestions" })

        viewModel.keepPairedFolderAndStageArchive(archiveItem)

        #expect(viewModel.stagedForTrash == [archiveItem])
        #expect(viewModel.keptItems == [folderItem])
        #expect(store.isKept(folderItem, in: folder) == true)
        #expect(viewModel.deck.map(\.name) == ["other.txt"])
        #expect(viewModel.canUndo == true)

        viewModel.undo()

        #expect(viewModel.stagedForTrash.isEmpty)
        #expect(viewModel.keptItems.isEmpty)
        #expect(store.isKept(folderItem, in: folder) == false)
        #expect(viewModel.deck.count == 3)
        #expect(viewModel.deck.contains(archiveItem))
        #expect(viewModel.deck.contains(folderItem))
        #expect(viewModel.canUndo == false)
    }

    // MARK: - Quick Move & Undo Tests

    @Test("moveItem moves file with collision-safe naming and undo restores original path and deck top")
    @MainActor
    func moveItemCollisionSafeAndUndo() async throws {
        let sourceFolder = try makeTempFolder(prefix: "SlipemeMoveSrc")
        let destFolder = try makeTempFolder(prefix: "SlipemeMoveDst")
        defer {
            removeTempFolder(sourceFolder)
            removeTempFolder(destFolder)
        }

        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let sourceFile = try createFile(in: sourceFolder, name: "Notes.txt", content: "new notes", modifiedDate: now)
        try createFile(in: sourceFolder, name: "Second.txt", content: "second", modifiedDate: now)
        // Pre-seed destination with a same-named file to exercise collision-safe "Notes 2.txt"
        let existingDestFile = try createFile(in: destFolder, name: "Notes.txt", content: "existing notes", modifiedDate: now)

        let store = SessionStore(userDefaults: defaults)
        let viewModel = DeckViewModel(sessionStore: store)
        viewModel.loadFolder(sourceFolder)
        try await waitForScanCompletion(viewModel)

        let topItem = try #require(viewModel.deck.first { $0.name == "Notes.txt" })
        viewModel.moveItem(topItem, to: destFolder)

        let collisionTarget = destFolder.appendingPathComponent("Notes 2.txt")
        #expect(!FileManager.default.fileExists(atPath: sourceFile.path))
        #expect(FileManager.default.fileExists(atPath: existingDestFile.path))
        #expect(FileManager.default.fileExists(atPath: collisionTarget.path))
        #expect(try String(contentsOf: collisionTarget, encoding: .utf8) == "new notes")
        #expect(viewModel.deck.contains(topItem) == false)
        #expect(viewModel.movedItems == [topItem])
        #expect(viewModel.recentMoveDestinations.map(\.path) == [destFolder.standardizedFileURL.path])
        #expect(viewModel.canUndo == true)

        // Undo should move "Notes 2.txt" back to sourceFile and restore topItem to top of deck
        viewModel.undo()

        #expect(FileManager.default.fileExists(atPath: sourceFile.path))
        #expect(!FileManager.default.fileExists(atPath: collisionTarget.path))
        #expect(try String(contentsOf: sourceFile, encoding: .utf8) == "new notes")
        #expect(viewModel.movedItems.isEmpty)
        #expect(viewModel.deck.first == topItem)
        #expect(viewModel.canUndo == false)
    }

    // MARK: - SessionStore Recent Move Folders Tests

    @Test("SessionStore persists, deduplicates, and caps recent custom move folders at 3")
    func sessionStoreRecentMoveFoldersCapAndOrder() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let folderA = URL(fileURLWithPath: "/tmp/slipeme-dest-a", isDirectory: true).standardizedFileURL
        let folderB = URL(fileURLWithPath: "/tmp/slipeme-dest-b", isDirectory: true).standardizedFileURL
        let folderC = URL(fileURLWithPath: "/tmp/slipeme-dest-c", isDirectory: true).standardizedFileURL
        let folderD = URL(fileURLWithPath: "/tmp/slipeme-dest-d", isDirectory: true).standardizedFileURL

        let store1 = SessionStore(userDefaults: defaults)
        store1.recordMoveFolder(folderA)
        store1.recordMoveFolder(folderB)
        store1.recordMoveFolder(folderC)
        store1.recordMoveFolder(folderA) // promotes A to front without duplicating
        store1.recordMoveFolder(folderD) // evicts oldest (B), keeps [D, A, C]

        let expectedPaths = [folderD.path, folderA.path, folderC.path]
        #expect(store1.recentMoveFolders().map(\.path) == expectedPaths)

        let store2 = SessionStore(userDefaults: defaults)
        #expect(store2.recentMoveFolders().map(\.path) == expectedPaths)
        #expect(store2.recentMoveFolders().count == 3)
    }
}
