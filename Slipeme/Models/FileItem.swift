import Foundation

/// Signals indicating why a file or directory may be a good candidate for cleanup.
enum ClutterSignal: String, Hashable, Identifiable, Sendable, CaseIterable {
    case installer
    case archiveWithExtractedFolder
    case duplicateName
    case largeFile
    case staleFile

    var id: String { rawValue }

    var label: String {
        switch self {
        case .installer:
            return "Installer"
        case .duplicateName:
            return "Duplicate copy"
        case .archiveWithExtractedFolder:
            return "Archive · folder exists"
        case .largeFile:
            return "Large"
        case .staleFile:
            return "Stale"
        }
    }

    var symbolName: String {
        switch self {
        case .installer:
            return "shippingbox"
        case .duplicateName:
            return "doc.on.doc"
        case .archiveWithExtractedFolder:
            return "archivebox"
        case .largeFile:
            return "externaldrive"
        case .staleFile:
            return "clock"
        }
    }

    /// Priority weight used to surface likely clutter near the top of the swipe deck.
    var weight: Int {
        switch self {
        case .installer:
            return 40
        case .archiveWithExtractedFolder:
            return 35
        case .duplicateName:
            return 30
        case .largeFile:
            return 20
        case .staleFile:
            return 10
        }
    }
}

/// Filter categories for narrowing the active swipe deck by smart clutter signal.
public enum DeckFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case installers
    case duplicates
    case archives
    case large
    case stale

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all:
            return "All"
        case .installers:
            return "Installers"
        case .duplicates:
            return "Duplicates"
        case .archives:
            return "Archives"
        case .large:
            return "Large"
        case .stale:
            return "Stale"
        }
    }

    public var symbolName: String {
        switch self {
        case .all:
            return "square.stack"
        case .installers:
            return ClutterSignal.installer.symbolName
        case .duplicates:
            return ClutterSignal.duplicateName.symbolName
        case .archives:
            return ClutterSignal.archiveWithExtractedFolder.symbolName
        case .large:
            return ClutterSignal.largeFile.symbolName
        case .stale:
            return ClutterSignal.staleFile.symbolName
        }
    }

    func matches(_ item: FileItem) -> Bool {
        switch self {
        case .all:
            return true
        case .installers:
            return item.clutterSignals.contains(.installer)
        case .duplicates:
            return item.clutterSignals.contains(.duplicateName)
        case .archives:
            return item.clutterSignals.contains(.archiveWithExtractedFolder)
        case .large:
            return item.clutterSignals.contains(.largeFile)
        case .stale:
            return item.clutterSignals.contains(.staleFile)
        }
    }
}

/// Immutable representation of a scanned file or directory in the swipe deck.
struct FileItem: Identifiable, Hashable, Sendable {
    var id: URL { url }

    let url: URL
    let name: String
    let fileExtension: String
    let sizeBytes: Int64
    let modifiedDate: Date
    let isDirectory: Bool
    let folderPeekItems: [String]
    let clutterSignals: [ClutterSignal]
    let priorityScore: Int
    let pairedFolderURL: URL?
    let pairedFolderName: String?

    init(
        url: URL,
        name: String? = nil,
        fileExtension: String? = nil,
        sizeBytes: Int64,
        modifiedDate: Date,
        isDirectory: Bool,
        folderPeekItems: [String] = [],
        clutterSignals: [ClutterSignal] = [],
        priorityScore: Int? = nil,
        pairedFolderURL: URL? = nil,
        pairedFolderName: String? = nil
    ) {
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.fileExtension = (fileExtension ?? url.pathExtension).lowercased()
        self.sizeBytes = sizeBytes
        self.modifiedDate = modifiedDate
        self.isDirectory = isDirectory
        self.folderPeekItems = folderPeekItems
        self.clutterSignals = clutterSignals
        self.priorityScore = priorityScore ?? clutterSignals.reduce(0) { $0 + $1.weight }
        self.pairedFolderURL = pairedFolderURL
        self.pairedFolderName = pairedFolderName
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, sizeBytes), countStyle: .file)
    }

    var formattedAge: String {
        formattedAge(relativeTo: .now)
    }

    /// Formats the item's age relative to an explicit reference date.
    func formattedAge(relativeTo referenceDate: Date) -> String {
        let elapsed = max(0, referenceDate.timeIntervalSince(modifiedDate))
        let days = Int(elapsed / 86_400)

        if days == 0 {
            return "Today"
        } else if days < 30 {
            return "\(days)d ago"
        } else if days < 365 {
            let months = max(1, days / 30)
            return "\(months)mo ago"
        } else {
            let years = max(1, days / 365)
            return "\(years)y ago"
        }
    }
}
