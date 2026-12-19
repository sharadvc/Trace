import Foundation

/// A user-selected root folder watched and indexed by Trace.
public struct IndexedFolder: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var path: String
    public var displayName: String
    public var bookmarkData: Data?
    public var volumeUUID: String?
    public var isEnabled: Bool
    public var lastEventId: UInt64
    public var lastScanAt: Date?
    public var lastError: String?
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        path: String,
        displayName: String? = nil,
        bookmarkData: Data? = nil,
        volumeUUID: String? = nil,
        isEnabled: Bool = true,
        lastEventId: UInt64 = 0,
        lastScanAt: Date? = nil,
        lastError: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.path = URL(fileURLWithPath: path).standardizedFileURL.path
        self.displayName = displayName ?? URL(fileURLWithPath: path).lastPathComponent
        self.bookmarkData = bookmarkData
        self.volumeUUID = volumeUUID
        self.isEnabled = isEnabled
        self.lastEventId = lastEventId
        self.lastScanAt = lastScanAt
        self.lastError = lastError
        self.createdAt = createdAt
    }

    public var url: URL {
        URL(fileURLWithPath: path)
    }

    public var isCurrentlyAccessible: Bool {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        return exists && isDir.boolValue && FileManager.default.isReadableFile(atPath: path)
    }
}

/// Kind of exclusion rule for skipping folders or temporary files during indexing.
public enum ExclusionRuleKind: String, Codable, Sendable, CaseIterable {
    case pathPrefix = "path_prefix"
    case folderName = "folder_name"
    case fileSuffix = "file_suffix"

    public var label: String {
        switch self {
        case .pathPrefix: return "Folder Path"
        case .folderName: return "Folder Name"
        case .fileSuffix: return "File Suffix"
        }
    }
}

/// An exclusion rule preventing specific subfolders or in-progress temp files from being indexed.
public struct ExclusionRule: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let pattern: String
    public let kind: ExclusionRuleKind
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        pattern: String,
        kind: ExclusionRuleKind,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.pattern = pattern
        self.kind = kind
        self.createdAt = createdAt
    }

    public func matches(path: String) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        switch kind {
        case .pathPrefix:
            let norm = URL(fileURLWithPath: pattern).standardizedFileURL.path
            return standardized == norm || standardized.hasPrefix(norm + "/")
        case .folderName:
            let components = URL(fileURLWithPath: standardized).pathComponents
            return components.contains(pattern)
        case .fileSuffix:
            let lower = URL(fileURLWithPath: standardized).lastPathComponent.lowercased()
            return lower.hasSuffix(pattern.lowercased())
        }
    }

    public static let defaultRules: [ExclusionRule] = [
        ExclusionRule(pattern: ".git", kind: .folderName),
        ExclusionRule(pattern: "node_modules", kind: .folderName),
        ExclusionRule(pattern: ".DS_Store", kind: .fileSuffix),
        ExclusionRule(pattern: ".crdownload", kind: .fileSuffix),
        ExclusionRule(pattern: ".part", kind: .fileSuffix),
        ExclusionRule(pattern: ".download", kind: .fileSuffix),
        ExclusionRule(pattern: ".opdownload", kind: .fileSuffix)
    ]
}

/// User-saved smart search pinned to the sidebar and Command Center.
public struct SavedSearch: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var queryText: String
    public var kindFilterRaw: String?
    public var originFilterRaw: String?
    public var datePresetRaw: String?
    public var icon: String
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        queryText: String,
        kindFilterRaw: String? = nil,
        originFilterRaw: String? = nil,
        datePresetRaw: String? = nil,
        icon: String = "bookmark.fill",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.queryText = queryText
        self.kindFilterRaw = kindFilterRaw
        self.originFilterRaw = originFilterRaw
        self.datePresetRaw = datePresetRaw
        self.icon = icon
        self.createdAt = createdAt
    }
}

/// Reason why multiple present downloads were grouped as duplicates.
public enum DuplicateMatchKind: String, Codable, Sendable {
    case sameFingerprint = "same_fingerprint"
    case sameSourceURL = "same_source_url"

    public var label: String {
        switch self {
        case .sameFingerprint: return "Identical Content & Size"
        case .sameSourceURL: return "Same Download URL"
        }
    }
}

/// Group of duplicate downloads discovered strictly read-only.
public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let matchKind: DuplicateMatchKind
    public let label: String
    public let records: [FileRecord]

    public init(id: String, matchKind: DuplicateMatchKind, label: String, records: [FileRecord]) {
        self.id = id
        self.matchKind = matchKind
        self.label = label
        self.records = records
    }

    /// Bytes occupied by extra copies beyond the first file.
    public var reclaimableBytes: Int64 {
        guard records.count > 1 else { return 0 }
        let sorted = records.sorted { $0.fileSize > $1.fileSize }
        return sorted.dropFirst().reduce(Int64(0)) { $0 + $1.fileSize }
    }
}

