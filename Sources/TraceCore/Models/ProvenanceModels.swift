import Foundation

/// Presence state of a tracked file on disk.
public enum FilePresenceStatus: String, Codable, Sendable, CaseIterable {
    case present = "present"
    case missing = "missing"
    case volumeOffline = "volume_offline"
    case permissionDenied = "permission_denied"

    public var label: String {
        switch self {
        case .present: return "Present"
        case .missing: return "Missing"
        case .volumeOffline: return "Volume Offline"
        case .permissionDenied: return "Permission Denied"
        }
    }
}

/// Truthfulness classification of a file's download origin.
/// Trace never fabricates provenance: unknown origins remain explicitly unknown,
/// and heuristic identity matches remain explicitly uncertain.
public enum OriginStatus: String, Codable, Sendable, CaseIterable {
    case verified = "verified"             // Has kMDItemWhereFroms URL (with or without quarantine)
    case quarantineOnly = "quarantine_only" // Has com.apple.quarantine (e.g. app + timestamp) but no URL
    case unknown = "unknown"               // No Spotlight source URL or quarantine metadata found
    case uncertain = "uncertain"           // Heuristic match to a prior missing file; awaiting confirmation

    public var label: String {
        switch self {
        case .verified: return "Verified Origin"
        case .quarantineOnly: return "App Only"
        case .unknown: return "Unknown Origin"
        case .uncertain: return "Uncertain Match"
        }
    }
}

/// Confidence level of file-identity tracking across renames, moves, and atomic replacements.
public enum IdentityConfidence: String, Codable, Sendable, CaseIterable {
    case exact = "exact"                   // Exact volume+inode or unique quarantine UUID match
    case atomicReplace = "atomic_replace"  // Matched via APFS/HFS+ document ID across atomic save
    case uncertain = "uncertain"           // Matched via content hash/size heuristic; never silently merged
    case unverified = "unverified"         // No stable filesystem identity available

    public var label: String {
        switch self {
        case .exact: return "Exact Identity"
        case .atomicReplace: return "Atomic Replace"
        case .uncertain: return "Uncertain Identity"
        case .unverified: return "Unverified"
        }
    }
}

/// High-level semantic file kind category derived from UTType / extension.
public enum FileKindCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case document = "document"
    case image = "image"
    case archive = "archive"
    case video = "video"
    case audio = "audio"
    case code = "code"
    case application = "application"
    case diskImage = "disk_image"
    case spreadsheet = "spreadsheet"
    case presentation = "presentation"
    case font = "font"
    case other = "other"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .document: return "Document"
        case .image: return "Image"
        case .archive: return "Archive"
        case .video: return "Video"
        case .audio: return "Audio"
        case .code: return "Code"
        case .application: return "App"
        case .diskImage: return "Disk Image"
        case .spreadsheet: return "Spreadsheet"
        case .presentation: return "Presentation"
        case .font: return "Font"
        case .other: return "Other"
        }
    }

    public var systemImage: String {
        switch self {
        case .document: return "doc.text"
        case .image: return "photo"
        case .archive: return "doc.zipper"
        case .video: return "film"
        case .audio: return "waveform"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .application: return "app.badge"
        case .diskImage: return "externaldrive"
        case .spreadsheet: return "tablecells"
        case .presentation: return "rectangle.on.rectangle"
        case .font: return "textformat"
        case .other: return "doc"
        }
    }
}

/// Lifecycle history event types recorded for persistent provenance tracking.
public enum HistoryEventType: String, Codable, Sendable, CaseIterable {
    case indexed = "indexed"
    case renamed = "renamed"
    case moved = "moved"
    case replacedAtomic = "replaced_atomic"
    case missing = "missing"
    case reappeared = "reappeared"
    case volumeOffline = "volume_offline"
    case uncertainMatch = "uncertain_match"
    case confirmedIdentity = "confirmed_identity"
    case dismissedMatch = "dismissed_match"

    public var label: String {
        switch self {
        case .indexed: return "Indexed"
        case .renamed: return "Renamed"
        case .moved: return "Moved"
        case .replacedAtomic: return "Atomically Replaced"
        case .missing: return "Missing"
        case .reappeared: return "Reappeared"
        case .volumeOffline: return "Volume Offline"
        case .uncertainMatch: return "Uncertain Candidate"
        case .confirmedIdentity: return "Identity Confirmed"
        case .dismissedMatch: return "Match Dismissed"
        }
    }

    public var systemImage: String {
        switch self {
        case .indexed: return "plus.circle"
        case .renamed: return "pencil"
        case .moved: return "folder"
        case .replacedAtomic: return "arrow.triangle.2.circlepath"
        case .missing: return "exclamationmark.triangle"
        case .reappeared: return "arrow.uturn.backward.circle"
        case .volumeOffline: return "eject"
        case .uncertainMatch: return "questionmark.circle"
        case .confirmedIdentity: return "checkmark.seal"
        case .dismissedMatch: return "xmark.circle"
        }
    }
}

/// A single recorded lifecycle event for a tracked file.
public struct FileHistoryEvent: Identifiable, Hashable, Codable, Sendable {
    public let id: Int64
    public let fileId: String
    public let eventType: HistoryEventType
    public let oldPath: String?
    public let newPath: String?
    public let detail: String?
    public let occurredAt: Date

    public init(
        id: Int64 = 0,
        fileId: String,
        eventType: HistoryEventType,
        oldPath: String? = nil,
        newPath: String? = nil,
        detail: String? = nil,
        occurredAt: Date = Date()
    ) {
        self.id = id
        self.fileId = fileId
        self.eventType = eventType
        self.oldPath = oldPath
        self.newPath = newPath
        self.detail = detail
        self.occurredAt = occurredAt
    }
}

/// Parsed macOS com.apple.quarantine extended attribute.
public struct QuarantineInfo: Equatable, Hashable, Codable, Sendable {
    public let flags: String
    public let timestamp: Date?
    public let agentName: String?
    public let eventUUID: String?
    public let rawValue: String

    public init(
        flags: String,
        timestamp: Date?,
        agentName: String?,
        eventUUID: String?,
        rawValue: String
    ) {
        self.flags = flags
        self.timestamp = timestamp
        self.agentName = agentName
        self.eventUUID = eventUUID
        self.rawValue = rawValue
    }

    public var isUserApproved: Bool {
        guard let numeric = UInt32(flags, radix: 16) else { return false }
        return (numeric & 0x0040) != 0
    }
}
