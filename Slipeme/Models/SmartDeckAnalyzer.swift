import Foundation

/// Lightweight value describing a filesystem entry for pure, testable analysis.
struct FileEntry: Hashable, Sendable {
    let url: URL
    let name: String
    let fileExtension: String
    let sizeBytes: Int64
    let modifiedDate: Date
    let isDirectory: Bool
    let folderPeekItems: [String]
    let isHidden: Bool

    init(
        url: URL,
        name: String? = nil,
        fileExtension: String? = nil,
        sizeBytes: Int64,
        modifiedDate: Date,
        isDirectory: Bool = false,
        folderPeekItems: [String] = [],
        isHidden: Bool? = nil
    ) {
        let resolvedName = name ?? url.lastPathComponent
        self.url = url
        self.name = resolvedName
        self.fileExtension = (fileExtension ?? url.pathExtension).lowercased()
        self.sizeBytes = sizeBytes
        self.modifiedDate = modifiedDate
        self.isDirectory = isDirectory
        self.folderPeekItems = folderPeekItems
        self.isHidden = isHidden ?? resolvedName.hasPrefix(".")
    }
}

/// Scans a folder and ranks items by clutter likelihood for triage.
struct SmartDeckAnalyzer: Sendable {
    static let largeFileThresholdBytes: Int64 = 100 * 1024 * 1024
    static let staleFileInterval: TimeInterval = 30 * 86_400
    static let installerExtensions: Set<String> = ["dmg", "pkg"]
    static let archiveExtensions: Set<String> = ["zip", "tar", "tgz", "gz"]

    private static let maxPeekItems = 4
    private static let maxDirectoryEnumerationEntries = 10_000

    /// Reads immediate non-hidden contents of `folderURL`, inspects directory summaries, and returns a prioritized deck.
    static func analyzeFolder(at folderURL: URL, now: Date = .now) throws -> [FileItem] {
        let resourceKeys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .isHiddenKey,
            .fileSizeKey,
            .totalFileSizeKey,
            .contentModificationDateKey
        ]

        let childURLs = try FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsHiddenFiles]
        )

        var entries: [FileEntry] = []
        entries.reserveCapacity(childURLs.count)

        for childURL in childURLs {
            let name = childURL.lastPathComponent
            if name.hasPrefix(".") {
                continue
            }

            let values = try? childURL.resourceValues(forKeys: resourceKeys)
            if values?.isHidden == true {
                continue
            }

            let isSymlink = values?.isSymbolicLink ?? false
            let isDirectory = !isSymlink && (values?.isDirectory ?? false)
            let modifiedDate = values?.contentModificationDate ?? now

            let sizeBytes: Int64
            let peekItems: [String]

            if isDirectory {
                let summary = summarizeDirectory(at: childURL)
                sizeBytes = summary.sizeBytes
                peekItems = summary.peekItems
            } else {
                let rawSize = values?.fileSize ?? values?.totalFileSize ?? 0
                sizeBytes = Int64(max(0, rawSize))
                peekItems = []
            }

            entries.append(
                FileEntry(
                    url: childURL,
                    name: name,
                    fileExtension: childURL.pathExtension.lowercased(),
                    sizeBytes: sizeBytes,
                    modifiedDate: modifiedDate,
                    isDirectory: isDirectory,
                    folderPeekItems: peekItems,
                    isHidden: false
                )
            )
        }

        return analyze(entries: entries, now: now)
    }

    /// Evaluates clutter signals and sorts entries purely in memory without disk I/O.
    static func analyze(entries: [FileEntry], now: Date = .now) -> [FileItem] {
        let visibleEntries = entries.filter { !$0.isHidden && !$0.name.hasPrefix(".") }

        var siblingDirectoriesByLowercasedName: [String: [FileEntry]] = [:]
        for entry in visibleEntries where entry.isDirectory {
            siblingDirectoriesByLowercasedName[entry.name.lowercased(), default: []].append(entry)
        }

        let staleCutoff = now.addingTimeInterval(-staleFileInterval)

        let items = visibleEntries.map { entry -> FileItem in
            var signals: [ClutterSignal] = []
            let ext = entry.fileExtension.lowercased()
            var pairedFolderURL: URL?
            var pairedFolderName: String?

            if installerExtensions.contains(ext) {
                signals.append(.installer)
            }

            if !entry.isDirectory,
               archiveExtensions.contains(ext),
               let archiveStem = archiveExtractedFolderStem(for: entry.name, fileExtension: ext),
               let candidates = siblingDirectoriesByLowercasedName[archiveStem.lowercased()],
               let matchedFolder = candidates.first(where: { $0.name == archiveStem }) ?? candidates.first {
                signals.append(.archiveWithExtractedFolder)
                pairedFolderURL = matchedFolder.url
                pairedFolderName = matchedFolder.name
            }

            let stem = duplicateCheckStem(for: entry)
            if isDuplicateNameStem(stem) {
                signals.append(.duplicateName)
            }

            if entry.sizeBytes >= largeFileThresholdBytes {
                signals.append(.largeFile)
            }

            if entry.modifiedDate < staleCutoff {
                signals.append(.staleFile)
            }

            let score = signals.reduce(0) { $0 + $1.weight }

            return FileItem(
                url: entry.url,
                name: entry.name,
                fileExtension: ext,
                sizeBytes: entry.sizeBytes,
                modifiedDate: entry.modifiedDate,
                isDirectory: entry.isDirectory,
                folderPeekItems: Array(entry.folderPeekItems.prefix(maxPeekItems)),
                clutterSignals: signals,
                priorityScore: score,
                pairedFolderURL: pairedFolderURL,
                pairedFolderName: pairedFolderName
            )
        }

        return items.sorted { lhs, rhs in
            if lhs.priorityScore != rhs.priorityScore {
                return lhs.priorityScore > rhs.priorityScore
            }
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return lhs.name < rhs.name
        }
    }

    // MARK: - Helpers

    private static func duplicateCheckStem(for entry: FileEntry) -> String {
        if entry.isDirectory {
            return entry.name
        }
        let lowercased = entry.name.lowercased()
        if lowercased.hasSuffix(".tar.gz"), entry.name.count > 7 {
            return String(entry.name.dropLast(7))
        }
        if !entry.fileExtension.isEmpty {
            let suffix = "." + entry.fileExtension.lowercased()
            if lowercased.hasSuffix(suffix), entry.name.count > suffix.count {
                return String(entry.name.dropLast(suffix.count))
            }
        }
        return (entry.name as NSString).deletingPathExtension
    }

    private static func archiveExtractedFolderStem(for name: String, fileExtension: String) -> String? {
        let lowercased = name.lowercased()
        if lowercased.hasSuffix(".tar.gz"), name.count > 7 {
            return String(name.dropLast(7))
        }
        let suffix = "." + fileExtension.lowercased()
        if lowercased.hasSuffix(suffix), name.count > suffix.count {
            return String(name.dropLast(suffix.count))
        }
        let stripped = (name as NSString).deletingPathExtension
        return stripped.isEmpty ? nil : stripped
    }

    private static func isDuplicateNameStem(_ stem: String) -> Bool {
        if stem.range(of: #" \(\d+\)$"#, options: .regularExpression) != nil {
            return true
        }
        if stem.range(of: #" copy(\s*\d*)?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        return false
    }

    private static func summarizeDirectory(at directoryURL: URL) -> (sizeBytes: Int64, peekItems: [String]) {
        let fileManager = FileManager.default
        let immediateURLs = (try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isHiddenKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let peekItems = immediateURLs
            .map(\.lastPathComponent)
            .filter { !$0.hasPrefix(".") }
            .sorted { lhs, rhs in
                let order = lhs.localizedStandardCompare(rhs)
                if order != .orderedSame {
                    return order == .orderedAscending
                }
                return lhs < rhs
            }
            .prefix(maxPeekItems)

        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let enumerator = fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else {
            return (0, Array(peekItems))
        }

        var totalBytes: Int64 = 0
        var visitedCount = 0

        for case let fileURL as URL in enumerator {
            visitedCount += 1
            if visitedCount > maxDirectoryEnumerationEntries {
                break
            }

            if fileURL.lastPathComponent.hasPrefix(".") {
                continue
            }

            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)) else {
                continue
            }
            if values.isSymbolicLink == true {
                continue
            }
            if values.isRegularFile == true, let fileSize = values.fileSize {
                totalBytes += Int64(max(0, fileSize))
            }
        }

        return (totalBytes, Array(peekItems))
    }
}
