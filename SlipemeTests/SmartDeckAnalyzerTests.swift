import Foundation
import Testing
@testable import Slipeme

@Suite("SmartDeckAnalyzer, SessionStore & DeckViewModel Tests")
struct SmartDeckAnalyzerTests {

    // MARK: - Test Helpers

    private func makeTempFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SlipemeTests-\(UUID().uuidString)", isDirectory: true)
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
        size: Int = 64,
        modifiedDate: Date? = nil
    ) throws -> URL {
        let fileURL = folder.appendingPathComponent(name)
        let data = Data(repeating: 0x41, count: size)
        try data.write(to: fileURL)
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
            try createFile(in: dirURL, name: child, size: 32)
        }
        return dirURL
    }

    private func makeIsolatedDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "com.slipeme.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    // MARK: - Analyzer Tests

    @Test("Detects duplicate file naming patterns")
    func duplicateNameDetection() throws {
        let folder = try makeTempFolder()
        defer { removeTempFolder(folder) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        try createFile(in: folder, name: "file (1).dmg", modifiedDate: now)
        try createFile(in: folder, name: "Report copy.pdf", modifiedDate: now)
        try createFile(in: folder, name: "Report copy 2.pdf", modifiedDate: now)
        try createFile(in: folder, name: "Notes.txt", modifiedDate: now)

        let items = try SmartDeckAnalyzer.analyzeFolder(at: folder, now: now)
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })

        #expect(byName["file (1).dmg"]?.clutterSignals.contains(.duplicateName) == true)
        #expect(byName["file (1).dmg"]?.clutterSignals.contains(.installer) == true)
        #expect(byName["Report copy.pdf"]?.clutterSignals.contains(.duplicateName) == true)
        #expect(byName["Report copy 2.pdf"]?.clutterSignals.contains(.duplicateName) == true)
        #expect(byName["Notes.txt"]?.clutterSignals.contains(.duplicateName) == false)
    }

    @Test("Detects .dmg and .pkg installers")
    func installerDetection() throws {
        let folder = try makeTempFolder()
        defer { removeTempFolder(folder) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        try createFile(in: folder, name: "Docker.dmg", modifiedDate: now)
        try createFile(in: folder, name: "Homebrew.pkg", modifiedDate: now)
        try createFile(in: folder, name: "README.md", modifiedDate: now)

        let items = try SmartDeckAnalyzer.analyzeFolder(at: folder, now: now)
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })

        #expect(byName["Docker.dmg"]?.clutterSignals.contains(.installer) == true)
        #expect(byName["Homebrew.pkg"]?.clutterSignals.contains(.installer) == true)
        #expect(byName["README.md"]?.clutterSignals.contains(.installer) == false)
    }

    @Test("Detects archive with matching sibling extracted folder and skips hidden files")
    func archiveWithExtractedFolderDetection() throws {
        let folder = try makeTempFolder()
        defer { removeTempFolder(folder) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        try createFile(in: folder, name: "comparchfinalquestions.zip", modifiedDate: now)
        try createDirectory(
            in: folder,
            name: "comparchfinalquestions",
            childFiles: ["q1.pdf", "q2.pdf"]
        )
        try createFile(in: folder, name: "unextracted.zip", modifiedDate: now)
        try createFile(in: folder, name: "bundle.tar.gz", modifiedDate: now)
        try createDirectory(in: folder, name: "bundle", childFiles: ["index.txt"])
        try createFile(in: folder, name: ".DS_Store", modifiedDate: now)

        let items = try SmartDeckAnalyzer.analyzeFolder(at: folder, now: now)
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })

        #expect(byName[".DS_Store"] == nil)
        #expect(byName["comparchfinalquestions.zip"]?.clutterSignals.contains(.archiveWithExtractedFolder) == true)
        #expect(byName["bundle.tar.gz"]?.clutterSignals.contains(.archiveWithExtractedFolder) == true)
        #expect(byName["unextracted.zip"]?.clutterSignals.contains(.archiveWithExtractedFolder) == false)

        let extractedDir = byName["comparchfinalquestions"]
        #expect(extractedDir?.isDirectory == true)
        #expect(Set(extractedDir?.folderPeekItems ?? []) == Set(["q1.pdf", "q2.pdf"]))
    }

    @Test("Sorts deck by priorityScore descending, sizeBytes descending, then name ascending")
    func prioritySortingOrder() throws {
        let folder = try makeTempFolder()
        defer { removeTempFolder(folder) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let staleDate = now.addingTimeInterval(-45 * 86_400)

        // Multiple clutter signals (installer + duplicate + stale)
        try createFile(in: folder, name: "Setup (1).dmg", size: 128, modifiedDate: staleDate)
        // Single signal (installer only)
        try createFile(in: folder, name: "Tool.pkg", size: 128, modifiedDate: now)
        // Zero signals, larger size
        try createFile(in: folder, name: "zebra_large.txt", size: 2048, modifiedDate: now)
        // Zero signals, equal smaller size -> alphabetical tie-break
        try createFile(in: folder, name: "alpha.txt", size: 64, modifiedDate: now)
        try createFile(in: folder, name: "beta.txt", size: 64, modifiedDate: now)

        let items = try SmartDeckAnalyzer.analyzeFolder(at: folder, now: now)
        let names = items.map(\.name)

        #expect(names == [
            "Setup (1).dmg",
            "Tool.pkg",
            "zebra_large.txt",
            "alpha.txt",
            "beta.txt"
        ])
        #expect(items[0].priorityScore > items[1].priorityScore)
        #expect(items[1].priorityScore > items[2].priorityScore)
        #expect(items[2].sizeBytes > items[3].sizeBytes)
    }

    @Test("Pure analyze(entries:now:) detects largeFile and staleFile signals accurately")
    func pureAnalyzeLargeAndStaleSignals() {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let folder = URL(fileURLWithPath: "/tmp/slipeme-pure")
        let staleDate = now.addingTimeInterval(-31 * 86_400)
        let freshDate = now.addingTimeInterval(-5 * 86_400)

        let entries = [
            FileEntry(
                url: folder.appendingPathComponent("video.mov"),
                sizeBytes: 120 * 1024 * 1024,
                modifiedDate: freshDate
            ),
            FileEntry(
                url: folder.appendingPathComponent("old-note.txt"),
                sizeBytes: 1024,
                modifiedDate: staleDate
            ),
            FileEntry(
                url: folder.appendingPathComponent(".hidden"),
                sizeBytes: 500 * 1024 * 1024,
                modifiedDate: staleDate
            )
        ]

        let items = SmartDeckAnalyzer.analyze(entries: entries, now: now)
        #expect(items.count == 2)
        #expect(items[0].name == "video.mov")
        #expect(items[0].clutterSignals == [.largeFile])
        #expect(items[1].name == "old-note.txt")
        #expect(items[1].clutterSignals == [.staleFile])
    }

    // MARK: - SessionStore Tests

    @Test("SessionStore persists kept items across instances and supports unmark/reset")
    func sessionStorePersistenceAndReset() throws {
        let folder = try makeTempFolder()
        defer { removeTempFolder(folder) }

        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        try createFile(in: folder, name: "KeepMe.pdf", modifiedDate: now)
        let items = try SmartDeckAnalyzer.analyzeFolder(at: folder, now: now)
        let item = try #require(items.first)

        let store1 = SessionStore(userDefaults: defaults)
        #expect(store1.isKept(item, in: folder) == false)
        #expect(store1.keptCount(in: folder) == 0)

        store1.markKept(item, in: folder)
        #expect(store1.isKept(item, in: folder) == true)
        #expect(store1.keptCount(in: folder) == 1)

        // New instance using same UserDefaults suite should see kept item
        let store2 = SessionStore(userDefaults: defaults)
        #expect(store2.isKept(item, in: folder) == true)
        #expect(store2.keptCount(in: folder) == 1)

        store2.unmarkKept(item, in: folder)
        #expect(store2.isKept(item, in: folder) == false)
        #expect(store2.keptCount(in: folder) == 0)

        store2.markKept(item, in: folder)
        #expect(store2.keptCount(in: folder) == 1)
        store2.resetFolder(folder)
        #expect(store2.isKept(item, in: folder) == false)
        #expect(store2.keptCount(in: folder) == 0)
    }

    // MARK: - DeckViewModel Tests

    @Test("DeckViewModel handles swipeLeft, swipeRight, swipeUp, undo, and restoreFromQueue")
    @MainActor
    func deckViewModelStateTransitions() async throws {
        let folder = try makeTempFolder()
        defer { removeTempFolder(folder) }

        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        try createFile(in: folder, name: "First.dmg", size: 512, modifiedDate: now)
        try createFile(in: folder, name: "Second.pkg", size: 256, modifiedDate: now)
        try createFile(in: folder, name: "Third.txt", size: 128, modifiedDate: now)

        let store = SessionStore(userDefaults: defaults)
        let viewModel = DeckViewModel(sessionStore: store)
        viewModel.loadFolder(folder)

        // Wait for async scan to complete
        for _ in 0..<200 {
            if !viewModel.isScanning && viewModel.totalScannedCount == 3 {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(viewModel.isScanning == false)
        #expect(viewModel.deck.count == 3)
        #expect(viewModel.canUndo == false)

        let first = try #require(viewModel.deck.first)
        viewModel.swipeLeft(first)
        #expect(viewModel.deck.count == 2)
        #expect(viewModel.stagedForTrash == [first])
        #expect(viewModel.totalReclaimedBytes == first.sizeBytes)
        #expect(viewModel.canUndo == true)

        let second = try #require(viewModel.deck.first)
        viewModel.swipeRight(second)
        #expect(viewModel.deck.count == 1)
        #expect(viewModel.keptItems == [second])
        #expect(store.isKept(second, in: folder) == true)

        let third = try #require(viewModel.deck.first)
        viewModel.swipeUp(third)
        #expect(viewModel.deck.isEmpty)
        #expect(viewModel.skippedItems == [third])

        // Undo swipeUp
        viewModel.undo()
        #expect(viewModel.skippedItems.isEmpty)
        #expect(viewModel.deck.first == third)

        // Undo swipeRight
        viewModel.undo()
        #expect(viewModel.keptItems.isEmpty)
        #expect(store.isKept(second, in: folder) == false)
        #expect(viewModel.deck.first == second)

        // Undo swipeLeft
        viewModel.undo()
        #expect(viewModel.stagedForTrash.isEmpty)
        #expect(viewModel.totalReclaimedBytes == 0)
        #expect(viewModel.deck.first == first)
        #expect(viewModel.canUndo == false)

        // Swipe left again and restoreFromQueue
        viewModel.swipeLeft(first)
        #expect(viewModel.stagedForTrash == [first])
        #expect(viewModel.deck.contains(first) == false)

        viewModel.restoreFromQueue(first)
        #expect(viewModel.stagedForTrash.isEmpty)
        #expect(viewModel.totalReclaimedBytes == 0)
        #expect(viewModel.deck.contains(first) == true)

        // Keeping an item persists across reloads and resetKeptForCurrentFolder restores it
        viewModel.swipeRight(second)
        #expect(store.keptCount(in: folder) == 1)

        viewModel.loadFolder(folder)
        for _ in 0..<200 {
            if !viewModel.isScanning && viewModel.totalScannedCount == 3 {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(viewModel.deck.count == 2)
        #expect(viewModel.deck.contains(second) == false)

        viewModel.resetKeptForCurrentFolder()
        for _ in 0..<200 {
            if !viewModel.isScanning && viewModel.deck.count == 3 {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(viewModel.deck.contains(second) == true)
        #expect(store.keptCount(in: folder) == 0)
    }
}
