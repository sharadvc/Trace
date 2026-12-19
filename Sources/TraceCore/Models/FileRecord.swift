import Foundation

/// Persistent tracked file record with full provenance, identity, and timestamps.
public struct FileRecord: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var folderId: String
    public var currentPath: String
    public var originalPath: String
    public var filename: String
    public var fileExtension: String
    public var uti: String?
    public var kindCategory: FileKindCategory
    public var fileSize: Int64
    public var isSymlink: Bool
    public var symlinkTarget: String?

    // Filesystem identity
    public var volumeUUID: String?
    public var inode: UInt64?
    public var documentId: UInt32?
    public var partialHash: String?

    // Status & confidence
    public var status: FilePresenceStatus
    public var originStatus: OriginStatus
    public var identityConfidence: IdentityConfidence
    public var uncertainCandidateId: String?
    public var uncertainReason: String?

    // Origin / provenance metadata
    public var sourceURL: String?
    public var referrerURL: String?
    public var whereFroms: [String]
    public var sourceDomain: String?
    public var downloadDomain: String?
    public var downloadingApp: String?
    public var quarantineUUID: String?
    public var quarantineFlags: String?
    public var quarantineDate: Date?
    public var finderTags: [String]
    public var finderComment: String?

    // Timestamps (never fabricated; each stored separately)
    public var downloadedDate: Date?
    public var addedDate: Date?
    public var createdDate: Date?
    public var modifiedDate: Date?
    public var effectiveDate: Date
    public var firstIndexedAt: Date
    public var lastSeenAt: Date
    public var lastError: String?

    public init(
        id: String = UUID().uuidString,
        folderId: String,
        currentPath: String,
        originalPath: String,
        filename: String,
        fileExtension: String = "",
        uti: String? = nil,
        kindCategory: FileKindCategory = .other,
        fileSize: Int64 = 0,
        isSymlink: Bool = false,
        symlinkTarget: String? = nil,
        volumeUUID: String? = nil,
        inode: UInt64? = nil,
        documentId: UInt32? = nil,
        partialHash: String? = nil,
        status: FilePresenceStatus = .present,
        originStatus: OriginStatus = .unknown,
        identityConfidence: IdentityConfidence = .exact,
        uncertainCandidateId: String? = nil,
        uncertainReason: String? = nil,
        sourceURL: String? = nil,
        referrerURL: String? = nil,
        whereFroms: [String] = [],
        sourceDomain: String? = nil,
        downloadDomain: String? = nil,
        downloadingApp: String? = nil,
        quarantineUUID: String? = nil,
        quarantineFlags: String? = nil,
        quarantineDate: Date? = nil,
        finderTags: [String] = [],
        finderComment: String? = nil,
        downloadedDate: Date? = nil,
        addedDate: Date? = nil,
        createdDate: Date? = nil,
        modifiedDate: Date? = nil,
        effectiveDate: Date = Date(),
        firstIndexedAt: Date = Date(),
        lastSeenAt: Date = Date(),
        lastError: String? = nil
    ) {
        self.id = id
        self.folderId = folderId
        self.currentPath = currentPath
        self.originalPath = originalPath
        self.filename = filename
        self.fileExtension = fileExtension
        self.uti = uti
        self.kindCategory = kindCategory
        self.fileSize = fileSize
        self.isSymlink = isSymlink
        self.symlinkTarget = symlinkTarget
        self.volumeUUID = volumeUUID
        self.inode = inode
        self.documentId = documentId
        self.partialHash = partialHash
        self.status = status
        self.originStatus = originStatus
        self.identityConfidence = identityConfidence
        self.uncertainCandidateId = uncertainCandidateId
        self.uncertainReason = uncertainReason
        self.sourceURL = sourceURL
        self.referrerURL = referrerURL
        self.whereFroms = whereFroms
        self.sourceDomain = sourceDomain
        self.downloadDomain = downloadDomain
        self.downloadingApp = downloadingApp
        self.quarantineUUID = quarantineUUID
        self.quarantineFlags = quarantineFlags
        self.quarantineDate = quarantineDate
        self.finderTags = finderTags
        self.finderComment = finderComment
        self.downloadedDate = downloadedDate
        self.addedDate = addedDate
        self.createdDate = createdDate
        self.modifiedDate = modifiedDate
        self.effectiveDate = effectiveDate
        self.firstIndexedAt = firstIndexedAt
        self.lastSeenAt = lastSeenAt
        self.lastError = lastError
    }

    public var reopenableWebpageURL: URL? {
        if let ref = referrerURL, let url = URL(string: ref), isWebURL(url) {
            return url
        }
        if let src = sourceURL, let url = URL(string: src), isWebURL(url) {
            return url
        }
        for raw in whereFroms {
            if let url = URL(string: raw), isWebURL(url) {
                return url
            }
        }
        return nil
    }

    public var primaryCopyableURL: String? {
        if let src = sourceURL, !src.isEmpty { return src }
        if let ref = referrerURL, !ref.isEmpty { return ref }
        return whereFroms.first(where: { !$0.isEmpty })
    }

    public var displayDomain: String? {
        if let d = sourceDomain, !d.isEmpty { return d }
        if let d = downloadDomain, !d.isEmpty { return d }
        return nil
    }

    public var fileURL: URL {
        URL(fileURLWithPath: currentPath)
    }

    public var hasMovedOrRenamed: Bool {
        currentPath != originalPath
    }

    public var effectiveDateSourceLabel: String {
        if downloadedDate != nil { return "Downloaded" }
        if quarantineDate != nil { return "Quarantined" }
        if addedDate != nil { return "Date Added" }
        if createdDate != nil { return "Created" }
        return "Modified"
    }

    /// Compares two file records for material changes, ignoring `lastSeenAt` and sub-millisecond
    /// floating-point round-trip drift from SQLite `REAL` storage.
    public func isMateriallyEqual(to other: FileRecord) -> Bool {
        func sameDate(_ a: Date?, _ b: Date?) -> Bool {
            switch (a, b) {
            case (nil, nil): return true
            case let (x?, y?): return abs(x.timeIntervalSince1970 - y.timeIntervalSince1970) < 0.001
            default: return false
            }
        }
        return id == other.id
            && folderId == other.folderId
            && currentPath == other.currentPath
            && originalPath == other.originalPath
            && filename == other.filename
            && fileExtension == other.fileExtension
            && uti == other.uti
            && kindCategory == other.kindCategory
            && fileSize == other.fileSize
            && isSymlink == other.isSymlink
            && symlinkTarget == other.symlinkTarget
            && volumeUUID == other.volumeUUID
            && inode == other.inode
            && documentId == other.documentId
            && partialHash == other.partialHash
            && status == other.status
            && originStatus == other.originStatus
            && identityConfidence == other.identityConfidence
            && uncertainCandidateId == other.uncertainCandidateId
            && uncertainReason == other.uncertainReason
            && sourceURL == other.sourceURL
            && referrerURL == other.referrerURL
            && whereFroms == other.whereFroms
            && sourceDomain == other.sourceDomain
            && downloadDomain == other.downloadDomain
            && downloadingApp == other.downloadingApp
            && quarantineUUID == other.quarantineUUID
            && quarantineFlags == other.quarantineFlags
            && finderTags == other.finderTags
            && finderComment == other.finderComment
            && sameDate(quarantineDate, other.quarantineDate)
            && sameDate(downloadedDate, other.downloadedDate)
            && sameDate(addedDate, other.addedDate)
            && sameDate(createdDate, other.createdDate)
            && sameDate(modifiedDate, other.modifiedDate)
            && lastError == other.lastError
    }

    private func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}

/// Grouping summary for websites or downloading apps in the sidebar.
public struct FacetCount: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let count: Int

    public init(name: String, count: Int) {
        self.id = name
        self.name = name
        self.count = count
    }
}

/// Aggregate index statistics for status display and diagnostics.
public struct IndexStats: Equatable, Sendable {
    public let totalFiles: Int
    public let presentFiles: Int
    public let missingFiles: Int
    public let offlineFiles: Int
    public let verifiedOriginFiles: Int
    public let quarantineOnlyFiles: Int
    public let unknownOriginFiles: Int
    public let uncertainFiles: Int
    public let movedFiles: Int
    public let domainCount: Int
    public let appCount: Int
    public let databaseBytes: Int64

    public init(
        totalFiles: Int = 0,
        presentFiles: Int = 0,
        missingFiles: Int = 0,
        offlineFiles: Int = 0,
        verifiedOriginFiles: Int = 0,
        quarantineOnlyFiles: Int = 0,
        unknownOriginFiles: Int = 0,
        uncertainFiles: Int = 0,
        movedFiles: Int = 0,
        domainCount: Int = 0,
        appCount: Int = 0,
        databaseBytes: Int64 = 0
    ) {
        self.totalFiles = totalFiles
        self.presentFiles = presentFiles
        self.missingFiles = missingFiles
        self.offlineFiles = offlineFiles
        self.verifiedOriginFiles = verifiedOriginFiles
        self.quarantineOnlyFiles = quarantineOnlyFiles
        self.unknownOriginFiles = unknownOriginFiles
        self.uncertainFiles = uncertainFiles
        self.movedFiles = movedFiles
        self.domainCount = domainCount
        self.appCount = appCount
        self.databaseBytes = databaseBytes
    }
}

/// Storage & count breakdown for a source website in Insights.
public struct DomainStorageMetric: Identifiable, Hashable, Sendable {
    public let id: String
    public let domain: String
    public let fileCount: Int
    public let totalBytes: Int64

    public init(domain: String, fileCount: Int, totalBytes: Int64) {
        self.id = domain
        self.domain = domain
        self.fileCount = fileCount
        self.totalBytes = totalBytes
    }
}

/// Storage & count breakdown for a downloading application in Insights.
public struct AppStorageMetric: Identifiable, Hashable, Sendable {
    public let id: String
    public let appName: String
    public let fileCount: Int
    public let totalBytes: Int64

    public init(appName: String, fileCount: Int, totalBytes: Int64) {
        self.id = appName
        self.appName = appName
        self.fileCount = fileCount
        self.totalBytes = totalBytes
    }
}

/// Monthly download cadence bucket in Insights.
public struct MonthlyDownloadMetric: Identifiable, Hashable, Sendable {
    public let id: String
    public let monthKey: String // YYYY-MM
    public let label: String    // e.g. "Dec"
    public let fileCount: Int
    public let totalBytes: Int64

    public init(monthKey: String, label: String, fileCount: Int, totalBytes: Int64) {
        self.id = monthKey
        self.monthKey = monthKey
        self.label = label
        self.fileCount = fileCount
        self.totalBytes = totalBytes
    }
}

/// Aggregated local-only storage & origin analytics snapshot.
public struct InsightsSnapshot: Equatable, Sendable {
    public let totalBytes: Int64
    public let presentBytes: Int64
    public let topDomainsBySize: [DomainStorageMetric]
    public let topAppsBySize: [AppStorageMetric]
    public let monthlyActivity: [MonthlyDownloadMetric]

    public init(
        totalBytes: Int64 = 0,
        presentBytes: Int64 = 0,
        topDomainsBySize: [DomainStorageMetric] = [],
        topAppsBySize: [AppStorageMetric] = [],
        monthlyActivity: [MonthlyDownloadMetric] = []
    ) {
        self.totalBytes = totalBytes
        self.presentBytes = presentBytes
        self.topDomainsBySize = topDomainsBySize
        self.topAppsBySize = topAppsBySize
        self.monthlyActivity = monthlyActivity
    }
}

