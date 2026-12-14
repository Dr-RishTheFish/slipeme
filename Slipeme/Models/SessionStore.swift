import Foundation

/// Persists kept file signatures per folder so previously kept unmodified items stay out of future decks.
final class SessionStore: @unchecked Sendable {
    private let userDefaults: UserDefaults
    private let lock = NSLock()
    private let keyPrefix = "com.slipeme.keptSignatures."
    private let recentMoveFoldersKey = "com.slipeme.recentMoveFolders"
    private let maxRecentMoveFolders = 3
    private let timestampTolerance: TimeInterval = 1e-6

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    /// Returns true if the item has a saved kept signature matching its current modification timestamp.
    func isKept(_ item: FileItem, in folderURL: URL) -> Bool {
        lock.withLock {
            let signatures = loadSignaturesLocked(for: folderURL)
            guard let savedTimestamp = signatures[itemKey(for: item)] else {
                return false
            }
            return abs(savedTimestamp - item.modifiedDate.timeIntervalSince1970) < timestampTolerance
        }
    }

    /// Records the item's path and modification timestamp as kept for the given folder.
    func markKept(_ item: FileItem, in folderURL: URL) {
        lock.withLock {
            var signatures = loadSignaturesLocked(for: folderURL)
            signatures[itemKey(for: item)] = item.modifiedDate.timeIntervalSince1970
            saveSignaturesLocked(signatures, for: folderURL)
        }
    }

    /// Removes a kept item's signature for the given folder (used when undoing a Keep action).
    func unmarkKept(_ item: FileItem, in folderURL: URL) {
        lock.withLock {
            var signatures = loadSignaturesLocked(for: folderURL)
            signatures.removeValue(forKey: itemKey(for: item))
            saveSignaturesLocked(signatures, for: folderURL)
        }
    }

    /// Clears all remembered kept signatures for the given folder.
    func resetFolder(_ folderURL: URL) {
        lock.withLock {
            userDefaults.removeObject(forKey: storageKey(for: folderURL))
        }
    }

    /// Returns the number of remembered kept signatures stored for the given folder.
    func keptCount(in folderURL: URL) -> Int {
        lock.withLock {
            loadSignaturesLocked(for: folderURL).count
        }
    }

    /// Returns up to 3 recently used custom destination folders in most-recently-used order.
    func recentMoveFolders() -> [URL] {
        lock.withLock {
            let paths = userDefaults.stringArray(forKey: recentMoveFoldersKey) ?? []
            var seen: Set<String> = []
            var urls: [URL] = []
            for path in paths {
                let standardized = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
                if seen.insert(standardized.path).inserted {
                    urls.append(standardized)
                }
                if urls.count >= maxRecentMoveFolders {
                    break
                }
            }
            return urls
        }
    }

    /// Records a custom destination folder at the front of recent moves, capped at 3 unique standardized paths.
    func recordMoveFolder(_ url: URL) {
        lock.withLock {
            let standardizedPath = url.standardizedFileURL.path
            var paths = (userDefaults.stringArray(forKey: recentMoveFoldersKey) ?? [])
                .map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL.path }
            paths.removeAll { $0 == standardizedPath }
            paths.insert(standardizedPath, at: 0)
            if paths.count > maxRecentMoveFolders {
                paths = Array(paths.prefix(maxRecentMoveFolders))
            }
            userDefaults.set(paths, forKey: recentMoveFoldersKey)
        }
    }

    // MARK: - Helpers

    private func storageKey(for folderURL: URL) -> String {
        keyPrefix + folderURL.standardizedFileURL.path
    }

    private func itemKey(for item: FileItem) -> String {
        item.url.standardizedFileURL.path
    }

    private func loadSignaturesLocked(for folderURL: URL) -> [String: TimeInterval] {
        userDefaults.dictionary(forKey: storageKey(for: folderURL)) as? [String: TimeInterval] ?? [:]
    }

    private func saveSignaturesLocked(_ signatures: [String: TimeInterval], for folderURL: URL) {
        let key = storageKey(for: folderURL)
        if signatures.isEmpty {
            userDefaults.removeObject(forKey: key)
        } else {
            userDefaults.set(signatures, forKey: key)
        }
    }
}
