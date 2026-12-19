import CoreServices
import CryptoKit
import Darwin
import Foundation
import UniformTypeIdentifiers

/// Snapshot of read-only filesystem, Spotlight, and quarantine metadata extracted from a single file.
public struct ExtractedFileSnapshot: Sendable {
    public let path: String
    public let filename: String
    public let fileExtension: String
    public let uti: String?
    public let kindCategory: FileKindCategory
    public let fileSize: Int64
    public let isSymlink: Bool
    public let symlinkTarget: String?

    public let volumeUUID: String?
    public let inode: UInt64?
    public let documentId: UInt32?
    public let partialHash: String?

    public let urlOrigin: ParsedURLOrigin
    public let quarantine: QuarantineInfo?
    public let finderTags: [String]
    public let finderComment: String?
    public let downloadedDate: Date?
    public let addedDate: Date?
    public let createdDate: Date?
    public let modifiedDate: Date?

    public let readError: String?

    /// Computed origin status — strictly factual, never fabricated.
    public var originStatus: OriginStatus {
        if urlOrigin.sourceURL != nil || urlOrigin.referrerURL != nil {
            return .verified
        }
        if quarantine != nil {
            return .quarantineOnly
        }
        return .unknown
    }

    /// Best chronological timestamp from available factual timestamps.
    public var effectiveDate: Date {
        downloadedDate ?? quarantine?.timestamp ?? addedDate ?? createdDate ?? modifiedDate ?? Date()
    }
}

/// Strictly read-only macOS metadata extractor.
/// Reads POSIX `lstat`, `getattrlist` (APFS document ID), extended attributes (`XATTR_NOFOLLOW`),
/// Spotlight `MDItem` fallback, and a bounded partial content hash for uncertain-match detection.
public enum MetadataExtractor {
    private static let whereFromsAttr = "com.apple.metadata:kMDItemWhereFroms"
    private static let quarantineAttr = "com.apple.quarantine"
    private static let downloadedDateAttr = "com.apple.metadata:kMDItemDownloadedDate"
    private static let finderCommentAttr = "com.apple.metadata:kMDItemFinderComment"

    /// Maximum file size for computing a bounded 128KB (head+tail) partial content hash.
    /// Reading only head 64KB + tail 64KB is O(1) regardless of file size, and capped at 1GB for safety.
    private static let maxPartialHashFileSize: Int64 = 1_073_741_824
    private static let partialChunkBytes = 65_536

    /// Extracts all available read-only metadata for the file at `path`.
    /// Never writes to the file, never dereferences symlinks when reading xattrs or identity.
    public static func extract(
        atPath path: String,
        volumeUUIDCache: String? = nil,
        computePartialHash: Bool = true
    ) -> ExtractedFileSnapshot {
        let standardizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
        let url = URL(fileURLWithPath: standardizedPath)
        let filename = url.lastPathComponent
        let ext = url.pathExtension.lowercased()

        // 1. POSIX lstat (never follows symlinks)
        var st = stat()
        let lstatRes = lstat(standardizedPath, &st)
        if lstatRes != 0 {
            let errCode = errno
            let errText = String(cString: strerror(errCode))
            return ExtractedFileSnapshot(
                path: standardizedPath,
                filename: filename,
                fileExtension: ext,
                uti: nil,
                kindCategory: ContentClassifier.classify(uti: nil, fileExtension: ext),
                fileSize: 0,
                isSymlink: false,
                symlinkTarget: nil,
                volumeUUID: volumeUUIDCache,
                inode: nil,
                documentId: nil,
                partialHash: nil,
                urlOrigin: ParsedURLOrigin(sourceURL: nil, referrerURL: nil, whereFroms: [], sourceDomain: nil, downloadDomain: nil),
                quarantine: nil,
                finderTags: [],
                finderComment: nil,
                downloadedDate: nil,
                addedDate: nil,
                createdDate: nil,
                modifiedDate: nil,
                readError: "stat failed (\(errCode)): \(errText)"
            )
        }

        let isSymlink = (st.st_mode & S_IFMT) == S_IFLNK
        let isRegularFile = (st.st_mode & S_IFMT) == S_IFREG
        let inode = UInt64(st.st_ino)
        let fileSize = Int64(st.st_size)

        var symlinkTarget: String?
        if isSymlink {
            symlinkTarget = try? FileManager.default.destinationOfSymbolicLink(atPath: standardizedPath)
        }

        // 2. Volume UUID, Document ID (APFS/HFS+), and Resource values
        var resourceKeys: Set<URLResourceKey> = [
            .contentTypeKey,
            .creationDateKey,
            .contentModificationDateKey,
            .addedToDirectoryDateKey,
            .volumeUUIDStringKey,
            .tagNamesKey
        ]
        if !isSymlink {
            resourceKeys.insert(.documentIdentifierKey)
        }
        let resourceValues = try? url.resourceValues(forKeys: resourceKeys)
        let finderTags = (resourceValues?.tagNames ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let docId: UInt32? = {
            guard !isSymlink, let raw = resourceValues?.documentIdentifier, raw > 0 else { return nil }
            return UInt32(raw)
        }()
        let volumeUUID = volumeUUIDCache ?? resourceValues?.volumeUUIDString
        let uti = resourceValues?.contentType?.identifier
        let kindCategory = ContentClassifier.classify(uti: uti, fileExtension: ext)

        let createdDate = resourceValues?.creationDate ?? timespecToDate(st.st_birthtimespec)
        let modifiedDate = resourceValues?.contentModificationDate ?? timespecToDate(st.st_mtimespec)
        let addedDate = resourceValues?.addedToDirectoryDate

        // 4. Extended attributes (read-only, XATTR_NOFOLLOW)
        var whereFroms = readWhereFromsXattr(path: standardizedPath)
        var downloadedDate = readDownloadedDateXattr(path: standardizedPath)
        var finderComment = readFinderCommentXattr(path: standardizedPath)
        let quarantine = readQuarantineXattr(path: standardizedPath)

        // 5. Spotlight MDItem fallback (only if xattrs didn't yield whereFroms/downloadedDate/comment, and not a symlink)
        if (whereFroms.isEmpty || downloadedDate == nil || finderComment == nil) && !isSymlink {
            if let mdItem = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) {
                if whereFroms.isEmpty,
                   let cfWhere = MDItemCopyAttribute(mdItem, kMDItemWhereFroms) as? [String],
                   !cfWhere.isEmpty
                {
                    whereFroms = cfWhere
                }
                if downloadedDate == nil {
                    if let cfDate = MDItemCopyAttribute(mdItem, kMDItemDownloadedDate) as? Date {
                        downloadedDate = cfDate
                    } else if let cfDates = MDItemCopyAttribute(mdItem, kMDItemDownloadedDate) as? [Date],
                              let first = cfDates.first
                    {
                        downloadedDate = first
                    }
                }
                if finderComment == nil,
                   let cfComment = MDItemCopyAttribute(mdItem, kMDItemFinderComment) as? String
                {
                    let trimmed = cfComment.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        finderComment = trimmed
                    }
                }
            }
        }

        let urlOrigin = URLOriginParser.parse(whereFroms: whereFroms)

        // 6. Bounded O(1) partial content hash (head 64KB + tail 64KB + size) for regular readable files
        var partialHash: String?
        if computePartialHash && isRegularFile && fileSize > 0 && fileSize <= maxPartialHashFileSize {
            partialHash = computeBoundedPartialHash(path: standardizedPath, fileSize: fileSize)
        }

        return ExtractedFileSnapshot(
            path: standardizedPath,
            filename: filename,
            fileExtension: ext,
            uti: uti,
            kindCategory: kindCategory,
            fileSize: fileSize,
            isSymlink: isSymlink,
            symlinkTarget: symlinkTarget,
            volumeUUID: volumeUUID,
            inode: inode,
            documentId: docId,
            partialHash: partialHash,
            urlOrigin: urlOrigin,
            quarantine: quarantine,
            finderTags: finderTags,
            finderComment: finderComment,
            downloadedDate: downloadedDate,
            addedDate: addedDate,
            createdDate: createdDate,
            modifiedDate: modifiedDate,
            readError: nil
        )
    }

    /// Reads the volume UUID for a folder path (cached per scan to avoid redundant syscalls).
    public static func volumeUUID(forPath path: String) -> String? {
        let url = URL(fileURLWithPath: path)
        return try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    }

    // MARK: - Low-level Read-Only Helpers

    private static func readXattrData(path: String, name: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 && size <= 1_048_576 else { return nil } // sanity cap at 1MB
        var data = Data(count: size)
        let readCount = data.withUnsafeMutableBytes { ptr in
            getxattr(path, name, ptr.baseAddress, size, 0, XATTR_NOFOLLOW)
        }
        guard readCount > 0 else { return nil }
        if readCount < size {
            data.count = readCount
        }
        return data
    }

    private static func readWhereFromsXattr(path: String) -> [String] {
        guard let data = readXattrData(path: path, name: whereFromsAttr) else { return [] }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return []
        }
        if let arr = plist as? [String] {
            return arr
        }
        if let single = plist as? String {
            return [single]
        }
        return []
    }

    private static func readDownloadedDateXattr(path: String) -> Date? {
        guard let data = readXattrData(path: path, name: downloadedDateAttr) else { return nil }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return nil
        }
        if let date = plist as? Date {
            return date
        }
        if let dates = plist as? [Date], let first = dates.first {
            return first
        }
        return nil
    }

    private static func readQuarantineXattr(path: String) -> QuarantineInfo? {
        guard let data = readXattrData(path: path, name: quarantineAttr) else { return nil }
        return QuarantineParser.parse(data: data)
    }

    private static func readFinderCommentXattr(path: String) -> String? {
        guard let data = readXattrData(path: path, name: finderCommentAttr) else { return nil }
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? String {
            let trimmed = plist.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let raw = String(data: data, encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    private static func computeBoundedPartialHash(path: String, fileSize: Int64) -> String? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var hasher = SHA256()
        var sizeLE = fileSize.littleEndian
        withUnsafeBytes(of: &sizeLE) { hasher.update(bufferPointer: $0) }

        var buffer = [UInt8](repeating: 0, count: partialChunkBytes)
        let headLen = min(Int(fileSize), partialChunkBytes)
        let headRead = buffer.withUnsafeMutableBytes { ptr in
            pread(fd, ptr.baseAddress, headLen, 0)
        }
        guard headRead > 0 else { return nil }
        hasher.update(data: buffer[0..<headRead])

        if fileSize > Int64(partialChunkBytes) {
            let tailOffset = max(0, fileSize - Int64(partialChunkBytes))
            let tailLen = Int(fileSize - tailOffset)
            let tailRead = buffer.withUnsafeMutableBytes { ptr in
                pread(fd, ptr.baseAddress, tailLen, off_t(tailOffset))
            }
            if tailRead > 0 {
                hasher.update(data: buffer[0..<tailRead])
            }
        }

        let digest = hasher.finalize()
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private static func timespecToDate(_ ts: timespec) -> Date? {
        guard ts.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ts.tv_sec) + TimeInterval(ts.tv_nsec) / 1_000_000_000.0)
    }
}
