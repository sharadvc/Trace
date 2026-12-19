import Foundation

/// Outcome of reconciling scanned filesystem snapshots against persisted database records.
public struct ReconciliationResult: Sendable {
    public let recordsToSave: [FileRecord]
    public let historyEvents: [FileHistoryEvent]
    public let indexedCount: Int
    public let updatedCount: Int
    public let renamedOrMovedCount: Int
    public let atomicReplaceCount: Int
    public let missingCount: Int
    public let uncertainCount: Int

    public init(
        recordsToSave: [FileRecord],
        historyEvents: [FileHistoryEvent],
        indexedCount: Int,
        updatedCount: Int,
        renamedOrMovedCount: Int,
        atomicReplaceCount: Int,
        missingCount: Int,
        uncertainCount: Int
    ) {
        self.recordsToSave = recordsToSave
        self.historyEvents = historyEvents
        self.indexedCount = indexedCount
        self.updatedCount = updatedCount
        self.renamedOrMovedCount = renamedOrMovedCount
        self.atomicReplaceCount = atomicReplaceCount
        self.missingCount = missingCount
        self.uncertainCount = uncertainCount
    }
}

/// Deterministic, conservative reconciliation engine that tracks file identity across
/// renames, moves, atomic replacements, duplicate names, and missing files.
///
/// Design invariants:
/// 1. Never fabricates provenance: unknown origins remain `.unknown`.
/// 2. Never silently conflates distinct files (e.g. a new file reusing an old filename gets a new record).
/// 3. Heuristic matches (partial hash + size without stable inode/docID/quarantineUUID) are always
///    flagged `.uncertain` for explicit user confirmation rather than silently merged.
public enum ReconciliationEngine {

    private struct VolumeInodeKey: Hashable {
        let volumeUUID: String
        let inode: UInt64
    }

    private struct VolumeDocIdKey: Hashable {
        let volumeUUID: String
        let documentId: UInt32
    }

    /// Reconciles a complete snapshot of currently existing files inside `folderId`
    /// against all persisted records belonging to `folderId` (and optionally missing records across other folders).
    public static func reconcileFolderScan(
        folderId: String,
        snapshots: [ExtractedFileSnapshot],
        existingInFolder: [FileRecord],
        crossFolderMissingCandidates: [FileRecord] = [],
        now: Date = Date()
    ) -> ReconciliationResult {
        var existingById: [String: FileRecord] = Dictionary(uniqueKeysWithValues: existingInFolder.map { ($0.id, $0) })
        for extra in crossFolderMissingCandidates where existingById[extra.id] == nil {
            existingById[extra.id] = extra
        }

        // Index existing records by exact lookup keys
        var presentByPath: [String: FileRecord] = [:]
        var anyByPath: [String: FileRecord] = [:]
        var byVolInode: [VolumeInodeKey: [FileRecord]] = [:]
        var byVolDocId: [VolumeDocIdKey: [FileRecord]] = [:]
        var byQuarantineUUID: [String: [FileRecord]] = [:]

        for rec in existingById.values {
            if rec.status == .present || rec.status == .volumeOffline {
                presentByPath[rec.currentPath] = rec
            }
            if anyByPath[rec.currentPath] == nil || rec.status == .present {
                anyByPath[rec.currentPath] = rec
            }
            if let vol = rec.volumeUUID, let ino = rec.inode {
                byVolInode[VolumeInodeKey(volumeUUID: vol, inode: ino), default: []].append(rec)
            }
            if let vol = rec.volumeUUID, let doc = rec.documentId, doc > 0 {
                byVolDocId[VolumeDocIdKey(volumeUUID: vol, documentId: doc), default: []].append(rec)
            }
            if let q = rec.quarantineUUID, !q.isEmpty {
                byQuarantineUUID[q, default: []].append(rec)
            }
        }

        var claimedRecordIds: Set<String> = []
        var recordsToSave: [FileRecord] = []
        var historyEvents: [FileHistoryEvent] = []
        var unmatchedSnapshots: [ExtractedFileSnapshot] = []

        var indexedCount = 0
        var updatedCount = 0
        var renamedOrMovedCount = 0
        var atomicReplaceCount = 0
        var missingCount = 0
        var uncertainCount = 0

        // PASS 1: Exact path + same identity (inode or APFS documentID)
        // Ensures stationary files always keep their record before rename/move matching runs.
        var remainingAfterPass1: [ExtractedFileSnapshot] = []
        for snap in snapshots {
            if let existing = presentByPath[snap.path] ?? anyByPath[snap.path],
               !claimedRecordIds.contains(existing.id)
            {
                let sameInode = (existing.volumeUUID != nil && existing.volumeUUID == snap.volumeUUID && existing.inode != nil && existing.inode == snap.inode)
                let sameDocId = (existing.volumeUUID != nil && existing.volumeUUID == snap.volumeUUID && existing.documentId != nil && existing.documentId == snap.documentId && (snap.documentId ?? 0) > 0)

                if sameInode {
                    claimedRecordIds.insert(existing.id)
                    let wasAbsent = (existing.status == .missing || existing.status == .volumeOffline)
                    var updated = applySnapshot(snap, onto: existing, folderId: folderId, preserveProvenanceIfLost: false, now: now)
                    updated.status = snap.readError == nil ? .present : .permissionDenied
                    if existing.originStatus != .uncertain {
                        updated.identityConfidence = .exact
                    }

                    if wasAbsent {
                        historyEvents.append(FileHistoryEvent(
                            fileId: updated.id,
                            eventType: .reappeared,
                            newPath: snap.path,
                            detail: existing.status == .volumeOffline ? "Volume reconnected" : "File reappeared at original path",
                            occurredAt: now
                        ))
                    }
                    // Compare materially (ignoring lastSeenAt & sub-ms float drift) so unchanged files do 0 SQLite writes
                    if !updated.isMateriallyEqual(to: existing) || wasAbsent {
                        recordsToSave.append(updated)
                        updatedCount += 1
                    }
                    continue
                } else if sameDocId {
                    // Atomic save replacement on APFS/HFS+ (inode changed, documentID preserved!)
                    claimedRecordIds.insert(existing.id)
                    var updated = applySnapshot(snap, onto: existing, folderId: folderId, preserveProvenanceIfLost: true, now: now)
                    updated.status = snap.readError == nil ? .present : .permissionDenied
                    updated.identityConfidence = .atomicReplace
                    recordsToSave.append(updated)
                    historyEvents.append(FileHistoryEvent(
                        fileId: updated.id,
                        eventType: .replacedAtomic,
                        oldPath: existing.currentPath,
                        newPath: snap.path,
                        detail: "File atomically replaced (Document ID \(snap.documentId ?? 0) preserved; origin retained)",
                        occurredAt: now
                    ))
                    atomicReplaceCount += 1
                    continue
                }
            }
            remainingAfterPass1.append(snap)
        }

        // PASS 2: Rename / Move matching by exact identity:
        // (volumeUUID + inode), then (volumeUUID + documentId), then unique quarantineUUID
        for snap in remainingAfterPass1 {
            var matched: FileRecord?
            var matchConfidence: IdentityConfidence = .exact
            var matchReason: String?

            // 2a. Exact (volumeUUID, inode)
            if let vol = snap.volumeUUID, let ino = snap.inode,
               let candidates = byVolInode[VolumeInodeKey(volumeUUID: vol, inode: ino)]
            {
                let unclaimed = candidates.filter { !claimedRecordIds.contains($0.id) }
                if unclaimed.count == 1 {
                    matched = unclaimed[0]
                    matchConfidence = .exact
                    matchReason = "Matched by filesystem inode"
                }
            }

            // 2b. Exact (volumeUUID, documentId) — covers rename + atomic save
            if matched == nil, let vol = snap.volumeUUID, let doc = snap.documentId, doc > 0,
               let candidates = byVolDocId[VolumeDocIdKey(volumeUUID: vol, documentId: doc)]
            {
                let unclaimed = candidates.filter { !claimedRecordIds.contains($0.id) }
                if unclaimed.count == 1 {
                    matched = unclaimed[0]
                    matchConfidence = .atomicReplace
                    matchReason = "Matched by APFS Document ID \(doc)"
                }
            }

            // 2c. Unique Quarantine Event UUID (covers cross-volume moves where macOS preserves xattrs)
            if matched == nil, let qUUID = snap.quarantine?.eventUUID, !qUUID.isEmpty,
               let candidates = byQuarantineUUID[qUUID]
            {
                let unclaimed = candidates.filter { !claimedRecordIds.contains($0.id) && $0.fileSize == snap.fileSize }
                // Only match if strictly 1 unclaimed candidate has this exact quarantine UUID + size
                if unclaimed.count == 1 && candidates.count == 1 {
                    matched = unclaimed[0]
                    matchConfidence = .exact
                    matchReason = "Matched by unique Quarantine Event UUID"
                }
            }

            if let existing = matched {
                claimedRecordIds.insert(existing.id)
                let oldPath = existing.currentPath
                let oldDir = URL(fileURLWithPath: oldPath).deletingLastPathComponent().path
                let newDir = URL(fileURLWithPath: snap.path).deletingLastPathComponent().path
                let isRenameOnly = (oldDir == newDir && oldPath != snap.path)

                var updated = applySnapshot(snap, onto: existing, folderId: folderId, preserveProvenanceIfLost: true, now: now)
                updated.status = snap.readError == nil ? .present : .permissionDenied
                updated.identityConfidence = matchConfidence

                recordsToSave.append(updated)
                if oldPath != snap.path {
                    historyEvents.append(FileHistoryEvent(
                        fileId: updated.id,
                        eventType: isRenameOnly ? .renamed : .moved,
                        oldPath: oldPath,
                        newPath: snap.path,
                        detail: matchReason,
                        occurredAt: now
                    ))
                    renamedOrMovedCount += 1
                } else {
                    updatedCount += 1
                }
            } else {
                unmatchedSnapshots.append(snap)
            }
        }

        // PASS 3: Mark previously present records in this folder that were NOT claimed as `.missing`
        var newlyMissingPool: [FileRecord] = []
        for existing in existingInFolder where !claimedRecordIds.contains(existing.id) {
            if existing.status == .present || existing.status == .volumeOffline {
                var missingRec = existing
                missingRec.status = .missing
                recordsToSave.append(missingRec)
                historyEvents.append(FileHistoryEvent(
                    fileId: missingRec.id,
                    eventType: .missing,
                    oldPath: missingRec.currentPath,
                    detail: "File no longer present at tracked path",
                    occurredAt: now
                ))
                newlyMissingPool.append(missingRec)
                missingCount += 1
            } else if existing.status == .missing {
                newlyMissingPool.append(existing)
            }
        }
        for extra in crossFolderMissingCandidates where !claimedRecordIds.contains(extra.id) && extra.status == .missing {
            newlyMissingPool.append(extra)
        }

        // Build lookup for conservative uncertain-match detection:
        // Only missing records that actually HAVE provenance and a non-empty partialHash qualify as candidates.
        var missingByHashSize: [String: [FileRecord]] = [:]
        for m in newlyMissingPool where m.originStatus == .verified || m.originStatus == .quarantineOnly {
            if let hash = m.partialHash, !hash.isEmpty, m.fileSize > 0 {
                let key = "\(hash):\(m.fileSize)"
                missingByHashSize[key, default: []].append(m)
            }
        }

        // PASS 4: Insert genuinely new files (checking for uncertain content-hash candidates if origin is unknown)
        for snap in unmatchedSnapshots {
            var record = makeNewRecord(from: snap, folderId: folderId, now: now)

            if record.originStatus == .unknown,
               let hash = snap.partialHash, !hash.isEmpty, snap.fileSize > 0,
               let candidates = missingByHashSize["\(hash):\(snap.fileSize)"],
               !candidates.isEmpty
            {
                // Flag as explicitly UNCERTAIN rather than silently merging or fabricating provenance!
                let best = candidates.sorted(by: { $0.lastSeenAt > $1.lastSeenAt }).first!
                record.originStatus = .uncertain
                record.identityConfidence = .uncertain
                record.uncertainCandidateId = best.id
                let domainHint = best.displayDomain ?? best.downloadingApp ?? "unknown source"
                record.uncertainReason = "Matches content fingerprint and size of missing file \"\(best.filename)\" (origin: \(domainHint)), but filesystem identity changed."
                uncertainCount += 1

                historyEvents.append(FileHistoryEvent(
                    fileId: record.id,
                    eventType: .uncertainMatch,
                    oldPath: best.currentPath,
                    newPath: snap.path,
                    detail: record.uncertainReason,
                    occurredAt: now
                ))
            } else {
                historyEvents.append(FileHistoryEvent(
                    fileId: record.id,
                    eventType: .indexed,
                    newPath: snap.path,
                    detail: snap.originStatus == .verified
                        ? "Indexed with verified Spotlight origin (\(snap.urlOrigin.sourceDomain ?? "URL"))"
                        : (snap.originStatus == .quarantineOnly ? "Indexed with quarantine metadata only" : "Indexed with no download origin metadata"),
                    occurredAt: now
                ))
            }

            recordsToSave.append(record)
            indexedCount += 1
        }

        return ReconciliationResult(
            recordsToSave: recordsToSave,
            historyEvents: historyEvents,
            indexedCount: indexedCount,
            updatedCount: updatedCount,
            renamedOrMovedCount: renamedOrMovedCount,
            atomicReplaceCount: atomicReplaceCount,
            missingCount: missingCount,
            uncertainCount: uncertainCount
        )
    }

    /// Reconciles a single changed path reported by FSEvents against the database.
    public static func reconcileSinglePath(
        path: String,
        folderId: String,
        database: TraceDatabase,
        volumeUUIDCache: String?,
        now: Date = Date()
    ) async throws {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        var st = stat()
        let exists = (lstat(standardized, &st) == 0)

        if !exists {
            // File disappeared from this path -> mark missing if currently tracked as present
            if var existing = try await database.fetchFile(atCurrentPath: standardized, status: .present) {
                existing.status = .missing
                try await database.upsertFile(
                    existing,
                    historyEvent: FileHistoryEvent(
                        fileId: existing.id,
                        eventType: .missing,
                        oldPath: existing.currentPath,
                        detail: "Removed or moved from tracked path",
                        occurredAt: now
                    )
                )
            }
            return
        }

        // Skip plain directories (except packages like .app / .rtfd which macOS treats as single user files)
        let isDir = (st.st_mode & S_IFMT) == S_IFDIR
        if isDir {
            let url = URL(fileURLWithPath: standardized)
            let isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
            if !isPackage { return }
        }

        let snap = MetadataExtractor.extract(atPath: standardized, volumeUUIDCache: volumeUUIDCache)

        // 1. Check exact path match
        if let existing = try await database.fetchFile(atCurrentPath: standardized) {
            let sameInode = (existing.volumeUUID != nil && existing.volumeUUID == snap.volumeUUID && existing.inode != nil && existing.inode == snap.inode)
            let sameDocId = (existing.volumeUUID != nil && existing.volumeUUID == snap.volumeUUID && existing.documentId != nil && existing.documentId == snap.documentId && (snap.documentId ?? 0) > 0)

            if sameInode {
                let wasAbsent = existing.status != .present
                var updated = applySnapshot(snap, onto: existing, folderId: folderId, preserveProvenanceIfLost: false, now: now)
                updated.status = snap.readError == nil ? .present : .permissionDenied
                if existing.originStatus != .uncertain {
                    updated.identityConfidence = .exact
                }
                let event = wasAbsent ? FileHistoryEvent(fileId: updated.id, eventType: .reappeared, newPath: standardized, occurredAt: now) : nil
                try await database.upsertFile(updated, historyEvent: event)
                return
            } else if sameDocId {
                var updated = applySnapshot(snap, onto: existing, folderId: folderId, preserveProvenanceIfLost: true, now: now)
                updated.status = snap.readError == nil ? .present : .permissionDenied
                updated.identityConfidence = .atomicReplace
                try await database.upsertFile(
                    updated,
                    historyEvent: FileHistoryEvent(
                        fileId: updated.id,
                        eventType: .replacedAtomic,
                        oldPath: existing.currentPath,
                        newPath: standardized,
                        detail: "Atomic save detected (Document ID \(snap.documentId ?? 0) preserved)",
                        occurredAt: now
                    )
                )
                return
            } else if existing.status == .present {
                // Distinct file replaced path without matching inode or docID: mark old one missing rather than conflating!
                var oldRec = existing
                oldRec.status = .missing
                try await database.upsertFile(
                    oldRec,
                    historyEvent: FileHistoryEvent(
                        fileId: oldRec.id,
                        eventType: .missing,
                        oldPath: oldRec.currentPath,
                        detail: "Path occupied by a different file (identity mismatch; not conflated)",
                        occurredAt: now
                    )
                )
            }
        }

        // 2. Check rename/move by inode, documentId, or unique quarantineUUID
        var movedMatch: (FileRecord, IdentityConfidence, String)?
        if let vol = snap.volumeUUID, let ino = snap.inode {
            let matches = try await database.fetchFiles(volumeUUID: vol, inode: ino)
            if matches.count == 1 {
                movedMatch = (matches[0], .exact, "Matched by filesystem inode")
            }
        }
        if movedMatch == nil, let vol = snap.volumeUUID, let doc = snap.documentId, doc > 0 {
            let matches = try await database.fetchFiles(volumeUUID: vol, documentId: doc)
            if matches.count == 1 {
                movedMatch = (matches[0], .atomicReplace, "Matched by APFS Document ID \(doc)")
            }
        }
        if movedMatch == nil, let qUUID = snap.quarantine?.eventUUID, !qUUID.isEmpty {
            let matches = try await database.fetchFiles(quarantineUUID: qUUID)
            if matches.count == 1 && matches[0].fileSize == snap.fileSize {
                movedMatch = (matches[0], .exact, "Matched by unique Quarantine Event UUID")
            }
        }

        if let (existing, confidence, detail) = movedMatch {
            let oldPath = existing.currentPath
            let oldDir = URL(fileURLWithPath: oldPath).deletingLastPathComponent().path
            let newDir = URL(fileURLWithPath: standardized).deletingLastPathComponent().path
            let eventType: HistoryEventType = (oldDir == newDir) ? .renamed : .moved

            var updated = applySnapshot(snap, onto: existing, folderId: folderId, preserveProvenanceIfLost: true, now: now)
            updated.status = snap.readError == nil ? .present : .permissionDenied
            updated.identityConfidence = confidence

            try await database.upsertFile(
                updated,
                historyEvent: FileHistoryEvent(
                    fileId: updated.id,
                    eventType: eventType,
                    oldPath: oldPath,
                    newPath: standardized,
                    detail: detail,
                    occurredAt: now
                )
            )
            return
        }

        // 3. New file — check conservative uncertain candidate match if origin is unknown
        var newRecord = makeNewRecord(from: snap, folderId: folderId, now: now)
        var event = FileHistoryEvent(
            fileId: newRecord.id,
            eventType: .indexed,
            newPath: standardized,
            detail: newRecord.originStatus == .verified ? "Indexed with verified origin" : nil,
            occurredAt: now
        )

        if newRecord.originStatus == .unknown, let hash = snap.partialHash, !hash.isEmpty, snap.fileSize > 0 {
            let candidates = try await database.fetchMissingCandidates(partialHash: hash, fileSize: snap.fileSize)
                .filter { $0.originStatus == .verified || $0.originStatus == .quarantineOnly }
            if let best = candidates.sorted(by: { $0.lastSeenAt > $1.lastSeenAt }).first {
                newRecord.originStatus = .uncertain
                newRecord.identityConfidence = .uncertain
                newRecord.uncertainCandidateId = best.id
                let domainHint = best.displayDomain ?? best.downloadingApp ?? "unknown source"
                newRecord.uncertainReason = "Matches content fingerprint and size of missing file \"\(best.filename)\" (origin: \(domainHint)), but filesystem identity changed."
                event = FileHistoryEvent(
                    fileId: newRecord.id,
                    eventType: .uncertainMatch,
                    oldPath: best.currentPath,
                    newPath: standardized,
                    detail: newRecord.uncertainReason,
                    occurredAt: now
                )
            }
        }

        try await database.upsertFile(newRecord, historyEvent: event)
    }

    // MARK: - Record Builders

    private static func makeNewRecord(from snap: ExtractedFileSnapshot, folderId: String, now: Date) -> FileRecord {
        FileRecord(
            folderId: folderId,
            currentPath: snap.path,
            originalPath: snap.path,
            filename: snap.filename,
            fileExtension: snap.fileExtension,
            uti: snap.uti,
            kindCategory: snap.kindCategory,
            fileSize: snap.fileSize,
            isSymlink: snap.isSymlink,
            symlinkTarget: snap.symlinkTarget,
            volumeUUID: snap.volumeUUID,
            inode: snap.inode,
            documentId: snap.documentId,
            partialHash: snap.partialHash,
            status: snap.readError == nil ? .present : .permissionDenied,
            originStatus: snap.originStatus,
            identityConfidence: snap.inode != nil ? .exact : .unverified,
            sourceURL: snap.urlOrigin.sourceURL,
            referrerURL: snap.urlOrigin.referrerURL,
            whereFroms: snap.urlOrigin.whereFroms,
            sourceDomain: snap.urlOrigin.sourceDomain,
            downloadDomain: snap.urlOrigin.downloadDomain,
            downloadingApp: snap.quarantine?.agentName,
            quarantineUUID: snap.quarantine?.eventUUID,
            quarantineFlags: snap.quarantine?.flags,
            quarantineDate: snap.quarantine?.timestamp,
            finderTags: snap.finderTags,
            finderComment: snap.finderComment,
            downloadedDate: snap.downloadedDate,
            addedDate: snap.addedDate,
            createdDate: snap.createdDate,
            modifiedDate: snap.modifiedDate,
            effectiveDate: snap.effectiveDate,
            firstIndexedAt: now,
            lastSeenAt: now,
            lastError: snap.readError
        )
    }

    private static func applySnapshot(
        _ snap: ExtractedFileSnapshot,
        onto existing: FileRecord,
        folderId: String,
        preserveProvenanceIfLost: Bool,
        now: Date
    ) -> FileRecord {
        var r = existing
        r.folderId = folderId
        r.currentPath = snap.path
        r.filename = snap.filename
        r.fileExtension = snap.fileExtension
        r.uti = snap.uti ?? existing.uti
        r.kindCategory = snap.kindCategory
        r.fileSize = snap.fileSize
        r.isSymlink = snap.isSymlink
        r.symlinkTarget = snap.symlinkTarget
        r.volumeUUID = snap.volumeUUID ?? existing.volumeUUID
        r.inode = snap.inode ?? existing.inode
        r.documentId = snap.documentId ?? existing.documentId
        r.partialHash = snap.partialHash ?? existing.partialHash
        r.lastSeenAt = now
        r.lastError = snap.readError

        // Update provenance if present on disk, or preserve historical provenance across moves/atomic saves
        if snap.originStatus == .verified {
            r.sourceURL = snap.urlOrigin.sourceURL
            r.referrerURL = snap.urlOrigin.referrerURL
            r.whereFroms = snap.urlOrigin.whereFroms
            r.sourceDomain = snap.urlOrigin.sourceDomain
            r.downloadDomain = snap.urlOrigin.downloadDomain
            r.originStatus = .verified
        } else if !preserveProvenanceIfLost && existing.originStatus == .unknown {
            r.originStatus = snap.originStatus
        }

        if let q = snap.quarantine {
            r.downloadingApp = q.agentName ?? existing.downloadingApp
            r.quarantineUUID = q.eventUUID ?? existing.quarantineUUID
            r.quarantineFlags = q.flags
            r.quarantineDate = q.timestamp ?? existing.quarantineDate
            if r.originStatus == .unknown {
                r.originStatus = .quarantineOnly
            }
        }

        r.finderTags = snap.finderTags
        r.finderComment = snap.finderComment
        r.downloadedDate = snap.downloadedDate ?? existing.downloadedDate
        r.addedDate = snap.addedDate ?? existing.addedDate
        r.createdDate = snap.createdDate ?? existing.createdDate
        r.modifiedDate = snap.modifiedDate ?? existing.modifiedDate
        r.effectiveDate = r.downloadedDate ?? r.quarantineDate ?? r.addedDate ?? r.createdDate ?? r.modifiedDate ?? existing.effectiveDate

        return r
    }
}
