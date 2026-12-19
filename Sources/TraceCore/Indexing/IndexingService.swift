import Foundation

/// Live indexing status snapshot exposed to the UI.
public struct IndexingStatus: Equatable, Sendable {
    public let isIndexing: Bool
    public let activeFolderName: String?
    public let scannedCount: Int
    public let totalEstimate: Int?
    public let lastCompletedAt: Date?
    public let lastDurationSeconds: TimeInterval?
    public let lastSummary: String?

    public init(
        isIndexing: Bool = false,
        activeFolderName: String? = nil,
        scannedCount: Int = 0,
        totalEstimate: Int? = nil,
        lastCompletedAt: Date? = nil,
        lastDurationSeconds: TimeInterval? = nil,
        lastSummary: String? = nil
    ) {
        self.isIndexing = isIndexing
        self.activeFolderName = activeFolderName
        self.scannedCount = scannedCount
        self.totalEstimate = totalEstimate
        self.lastCompletedAt = lastCompletedAt
        self.lastDurationSeconds = lastDurationSeconds
        self.lastSummary = lastSummary
    }
}

/// Metrics returned from a completed folder scan (also used by benchmarks and tests).
public struct FolderScanReport: Sendable {
    public let folderId: String
    public let discoveredFileCount: Int
    public let indexedCount: Int
    public let updatedCount: Int
    public let renamedOrMovedCount: Int
    public let atomicReplaceCount: Int
    public let missingCount: Int
    public let uncertainCount: Int
    public let skippedExcludedCount: Int
    public let durationSeconds: TimeInterval
    public let errorMessage: String?

    public init(
        folderId: String,
        discoveredFileCount: Int = 0,
        indexedCount: Int = 0,
        updatedCount: Int = 0,
        renamedOrMovedCount: Int = 0,
        atomicReplaceCount: Int = 0,
        missingCount: Int = 0,
        uncertainCount: Int = 0,
        skippedExcludedCount: Int = 0,
        durationSeconds: TimeInterval = 0,
        errorMessage: String? = nil
    ) {
        self.folderId = folderId
        self.discoveredFileCount = discoveredFileCount
        self.indexedCount = indexedCount
        self.updatedCount = updatedCount
        self.renamedOrMovedCount = renamedOrMovedCount
        self.atomicReplaceCount = atomicReplaceCount
        self.missingCount = missingCount
        self.uncertainCount = uncertainCount
        self.skippedExcludedCount = skippedExcludedCount
        self.durationSeconds = durationSeconds
        self.errorMessage = errorMessage
    }
}

/// Bounded asynchronous indexing & FSEvents coordinator.
/// - Limits parallel file extraction workers (`maxConcurrency`) to protect system responsiveness.
/// - Supports explicit cancellation of in-flight scans.
/// - Handles disconnected volumes, permission denials, symlink safety, exclusions, and FSEvent loss.
public actor IndexingService {
    public let database: TraceDatabase
    public let bookmarkStore: FolderBookmarkStore
    public let maxConcurrency: Int

    private var monitors: [String: FSEventsMonitor] = [:]
    private var activeScanTasks: [String: Task<FolderScanReport, Never>] = [:]
    private var statusHandler: (@Sendable (IndexingStatus) -> Void)?
    private var changeHandler: (@Sendable () -> Void)?
    private var currentStatus = IndexingStatus()

    public init(
        database: TraceDatabase,
        bookmarkStore: FolderBookmarkStore = FolderBookmarkStore(),
        maxConcurrency: Int? = nil
    ) {
        self.database = database
        self.bookmarkStore = bookmarkStore
        let cores = ProcessInfo.processInfo.activeProcessorCount
        self.maxConcurrency = maxConcurrency ?? max(2, min(4, cores / 2))
    }

    public func setHandlers(
        onStatus: @escaping @Sendable (IndexingStatus) -> Void,
        onDataChanged: @escaping @Sendable () -> Void
    ) {
        self.statusHandler = onStatus
        self.changeHandler = onDataChanged
        onStatus(currentStatus)
    }

    // MARK: - Folder Lifecycle

    /// Adds a user-selected folder, persists a security-scoped bookmark, starts FSEvents watching,
    /// and runs an initial bounded scan.
    @discardableResult
    public func addFolder(url: URL) async throws -> IndexedFolder {
        let standardized = url.standardizedFileURL
        let bookmark = FolderBookmarkStore.createBookmark(for: standardized)
        let volUUID = MetadataExtractor.volumeUUID(forPath: standardized.path)

        let existingFolders = try await database.fetchFolders()
        if let existing = existingFolders.first(where: { $0.path == standardized.path }) {
            var updated = existing
            updated.bookmarkData = bookmark ?? existing.bookmarkData
            updated.volumeUUID = volUUID ?? existing.volumeUUID
            updated.isEnabled = true
            updated.lastError = nil
            try await database.upsertFolder(updated)
            startWatcher(for: updated)
            _ = await scanFolder(id: updated.id)
            return updated
        }

        let folder = IndexedFolder(
            path: standardized.path,
            displayName: standardized.lastPathComponent,
            bookmarkData: bookmark,
            volumeUUID: volUUID,
            isEnabled: true
        )
        try await database.upsertFolder(folder)
        startWatcher(for: folder)
        _ = await scanFolder(id: folder.id)
        notifyDataChanged()
        return folder
    }

    /// Removes an indexed folder, stops its FSEvents stream, cancels any running scan, and releases its bookmark.
    public func removeFolder(id: String) async throws {
        activeScanTasks[id]?.cancel()
        activeScanTasks.removeValue(forKey: id)
        monitors[id]?.stop()
        monitors.removeValue(forKey: id)
        await bookmarkStore.endAccess(folderId: id)
        try await database.removeFolder(id: id)
        notifyDataChanged()
    }

    /// Starts watchers for all enabled folders and runs an incremental reconciliation scan.
    public func startMonitoringAllFolders(runInitialScan: Bool = true) async {
        guard let folders = try? await database.fetchFolders() else { return }
        for folder in folders where folder.isEnabled {
            _ = await bookmarkStore.beginAccess(for: folder)
            startWatcher(for: folder)
        }
        if runInitialScan {
            for folder in folders where folder.isEnabled {
                _ = await scanFolder(id: folder.id)
            }
        }
    }

    /// Stops all watchers, cancels active scans, and releases all security-scoped resources.
    public func stopAll() async {
        for (_, task) in activeScanTasks {
            task.cancel()
        }
        activeScanTasks.removeAll()
        for (_, monitor) in monitors {
            monitor.stop()
        }
        monitors.removeAll()
        await bookmarkStore.endAllAccess()
        publishStatus(IndexingStatus(isIndexing: false, lastCompletedAt: currentStatus.lastCompletedAt))
    }

    /// Cancels currently running scans without tearing down watchers.
    public func cancelActiveScans() {
        for (_, task) in activeScanTasks {
            task.cancel()
        }
        activeScanTasks.removeAll()
        publishStatus(IndexingStatus(isIndexing: false, lastCompletedAt: currentStatus.lastCompletedAt, lastSummary: "Scan canceled"))
    }

    /// Handles macOS volume mount/unmount notifications.
    public func handleVolumeChange() async {
        guard let folders = try? await database.fetchFolders() else { return }
        for folder in folders where folder.isEnabled {
            let exists = FileManager.default.fileExists(atPath: folder.path)
            if !exists {
                try? await database.markFolderVolumeOffline(folderId: folder.id)
                try? await database.updateFolderScanState(
                    folderId: folder.id,
                    lastError: "Volume disconnected or folder unavailable"
                )
                notifyDataChanged()
            } else if folder.lastError != nil {
                // Volume or folder returned -> reconcile
                _ = await scanFolder(id: folder.id)
            }
        }
    }

    /// Scans all enabled folders sequentially with bounded per-folder worker concurrency.
    @discardableResult
    public func scanAllFolders() async -> [FolderScanReport] {
        guard let folders = try? await database.fetchFolders() else { return [] }
        var reports: [FolderScanReport] = []
        for folder in folders where folder.isEnabled {
            if Task.isCancelled { break }
            reports.append(await scanFolder(id: folder.id))
        }
        return reports
    }

    /// Scans and reconciles a single folder asynchronously with bounded concurrency and cancellation.
    @discardableResult
    public func scanFolder(id folderId: String) async -> FolderScanReport {
        // Cancel any previous in-flight scan of this same folder
        activeScanTasks[folderId]?.cancel()

        let task = Task<FolderScanReport, Never> { [weak self] in
            guard let self else { return FolderScanReport(folderId: folderId) }
            return await self.performScan(folderId: folderId)
        }
        activeScanTasks[folderId] = task
        let report = await task.value
        activeScanTasks.removeValue(forKey: folderId)
        return report
    }

    /// Deletes the entire index (optionally removing watched folders too) cleanly.
    public func deleteIndex(removeFolders: Bool = false) async throws {
        cancelActiveScans()
        if removeFolders {
            await stopAll()
        }
        try await database.deleteIndex(removeFolders: removeFolders)
        publishStatus(IndexingStatus(isIndexing: false, lastSummary: "Index deleted"))
        notifyDataChanged()
    }

    // MARK: - Internal Scan Implementation

    private func performScan(folderId: String) async -> FolderScanReport {
        let startTime = CFAbsoluteTimeGetCurrent()
        guard let folder = try? await database.fetchFolder(id: folderId) else {
            return FolderScanReport(folderId: folderId, errorMessage: "Folder not found")
        }

        publishStatus(IndexingStatus(
            isIndexing: true,
            activeFolderName: folder.displayName,
            scannedCount: 0,
            totalEstimate: nil
        ))

        let access = await bookmarkStore.beginAccess(for: folder)
        if let refreshed = access.refreshedBookmark {
            var updatedFolder = folder
            updatedFolder.bookmarkData = refreshed
            try? await database.upsertFolder(updatedFolder)
        }

        let rootURL = access.url
        let rootPath = rootURL.standardizedFileURL.path

        // Check volume mount & readability explicitly
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: rootPath, isDirectory: &isDir)
        if !exists {
            // If parent volume path is under /Volumes/..., distinguish disconnected volume from deleted folder
            if rootPath.hasPrefix("/Volumes/") {
                try? await database.markFolderVolumeOffline(folderId: folder.id)
                let msg = "Volume is currently disconnected"
                try? await database.updateFolderScanState(folderId: folder.id, lastError: msg)
                finishStatus(duration: CFAbsoluteTimeGetCurrent() - startTime, summary: msg)
                notifyDataChanged()
                return FolderScanReport(folderId: folder.id, errorMessage: msg)
            } else {
                let msg = "Folder does not exist at \(rootPath)"
                try? await database.updateFolderScanState(folderId: folder.id, lastError: msg)
                finishStatus(duration: CFAbsoluteTimeGetCurrent() - startTime, summary: msg)
                notifyDataChanged()
                return FolderScanReport(folderId: folder.id, errorMessage: msg)
            }
        }

        // Verify actual read permission via contentsOfDirectory (more accurate than isReadableFile under macOS TCC)
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: rootPath)
        } catch {
            let nsErr = error as NSError
            let msg: String
            if nsErr.domain == NSCocoaErrorDomain && (nsErr.code == NSFileReadNoPermissionError || nsErr.code == 257)
                || nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == Int(EPERM) || nsErr.code == Int(EACCES))
            {
                msg = "Permission denied for \(folder.displayName). Re-select the folder to grant read access."
            } else {
                msg = "Cannot read \(folder.displayName): \(error.localizedDescription)"
            }
            try? await database.updateFolderScanState(folderId: folder.id, lastError: msg)
            finishStatus(duration: CFAbsoluteTimeGetCurrent() - startTime, summary: msg)
            notifyDataChanged()
            return FolderScanReport(folderId: folder.id, errorMessage: msg)
        }

        let rules = (try? await database.fetchExclusionRules()) ?? []
        let volUUID = MetadataExtractor.volumeUUID(forPath: rootPath) ?? folder.volumeUUID

        // Enumerate files safely without following symlinks and skipping package interiors
        let enumeration = enumerateFilesSafely(rootURL: rootURL, exclusionRules: rules)
        if Task.isCancelled {
            return FolderScanReport(folderId: folder.id, errorMessage: "Canceled")
        }

        let filePaths = enumeration.paths
        let totalCount = filePaths.count
        let workerLimit = maxConcurrency

        publishStatus(IndexingStatus(
            isIndexing: true,
            activeFolderName: folder.displayName,
            scannedCount: 0,
            totalEstimate: totalCount
        ))

        // Bounded parallel metadata extraction
        var snapshots: [ExtractedFileSnapshot] = []
        snapshots.reserveCapacity(totalCount)

        await withTaskGroup(of: ExtractedFileSnapshot?.self) { group in
            var nextIndex = 0
            var completed = 0

            while nextIndex < min(workerLimit, totalCount) {
                let path = filePaths[nextIndex]
                nextIndex += 1
                group.addTask(priority: .utility) {
                    guard !Task.isCancelled else { return nil }
                    return MetadataExtractor.extract(atPath: path, volumeUUIDCache: volUUID)
                }
            }

            for await snap in group {
                if let snap {
                    snapshots.append(snap)
                }
                completed += 1
                if completed % 50 == 0 || completed == totalCount {
                    self.publishStatus(IndexingStatus(
                        isIndexing: true,
                        activeFolderName: folder.displayName,
                        scannedCount: completed,
                        totalEstimate: totalCount
                    ))
                }
                if !Task.isCancelled && nextIndex < totalCount {
                    let path = filePaths[nextIndex]
                    nextIndex += 1
                    group.addTask(priority: .utility) {
                        guard !Task.isCancelled else { return nil }
                        return MetadataExtractor.extract(atPath: path, volumeUUIDCache: volUUID)
                    }
                }
            }
        }

        if Task.isCancelled {
            return FolderScanReport(folderId: folder.id, errorMessage: "Canceled")
        }

        // Reconcile against existing records in this folder
        let existingInFolder = (try? await database.fetchFiles(inFolder: folder.id)) ?? []
        let result = ReconciliationEngine.reconcileFolderScan(
            folderId: folder.id,
            snapshots: snapshots,
            existingInFolder: existingInFolder
        )

        // Persist in bounded transaction chunks (250 rows per commit for optimal WAL throughput & responsiveness)
        let batchSize = 250
        var offset = 0
        while offset < result.recordsToSave.count {
            let end = min(offset + batchSize, result.recordsToSave.count)
            let chunk = Array(result.recordsToSave[offset..<end])
            try? await database.saveBatch(records: chunk, historyEvents: [])
            offset = end
        }
        if !result.historyEvents.isEmpty {
            try? await database.saveBatch(records: [], historyEvents: result.historyEvents)
        }

        let currentEventId = UInt64(FSEventsGetCurrentEventId())
        let duration = CFAbsoluteTimeGetCurrent() - startTime
        try? await database.updateFolderScanState(
            folderId: folder.id,
            lastEventId: currentEventId,
            lastScanAt: Date(),
            lastError: nil,
            volumeUUID: volUUID
        )

        let summary = "Indexed \(totalCount) files in \(String(format: "%.2fs", duration))"
        finishStatus(duration: duration, summary: summary)
        notifyDataChanged()

        return FolderScanReport(
            folderId: folder.id,
            discoveredFileCount: totalCount,
            indexedCount: result.indexedCount,
            updatedCount: result.updatedCount,
            renamedOrMovedCount: result.renamedOrMovedCount,
            atomicReplaceCount: result.atomicReplaceCount,
            missingCount: result.missingCount,
            uncertainCount: result.uncertainCount,
            skippedExcludedCount: enumeration.excludedCount,
            durationSeconds: duration,
            errorMessage: nil
        )
    }

    /// Safely walks `rootURL` without following symlinks and treating macOS packages (`.app`, `.rtfd`, etc.) as atomic items.
    private nonisolated func enumerateFilesSafely(
        rootURL: URL,
        exclusionRules: [ExclusionRule]
    ) -> (paths: [String], excludedCount: Int) {
        var paths: [String] = []
        var excludedCount = 0

        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isPackageKey,
            .isSymbolicLinkKey,
            .isHiddenKey
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true } // Continue past unreadable individual subdirectories
        ) else {
            return ([], 0)
        }

        while let itemURL = enumerator.nextObject() as? URL {
            if Task.isCancelled { break }
            let itemPath = itemURL.standardizedFileURL.path

            let values = try? itemURL.resourceValues(forKeys: Set(keys))
            let isSymlink = values?.isSymbolicLink ?? false
            let isDirectory = values?.isDirectory ?? false
            let isPackage = values?.isPackage ?? false

            if exclusionRules.contains(where: { $0.matches(path: itemPath) }) {
                excludedCount += 1
                // IMPORTANT: In NSDirectoryEnumerator, skipDescendants() must ONLY be called on directories;
                // calling it on a regular file skips the remaining siblings in the parent directory!
                if isDirectory && !isSymlink {
                    enumerator.skipDescendants()
                }
                continue
            }

            if isSymlink {
                // Record the symlink itself as a tracked item, NEVER descend into symlinked directories
                paths.append(itemPath)
                if isDirectory {
                    enumerator.skipDescendants()
                }
                continue
            }

            if isDirectory && !isPackage {
                // Plain directory: keep walking into it, don't index directories themselves as downloaded files
                continue
            }

            // Regular file or macOS bundle package (.app, .rtfd, .pages, .key, etc.)
            paths.append(itemPath)
        }

        return (paths, excludedCount)
    }

    // MARK: - FSEvents Handling

    private func startWatcher(for folder: IndexedFolder) {
        monitors[folder.id]?.stop()
        let monitor = FSEventsMonitor(folderId: folder.id, rootPath: folder.path) { [weak self] batch in
            guard let self else { return }
            Task {
                await self.handleFSEventBatch(batch)
            }
        }
        monitor.start(sinceEventId: folder.lastEventId)
        monitors[folder.id] = monitor
    }

    private func handleFSEventBatch(_ batch: FSEventBatch) async {
        guard let folder = try? await database.fetchFolder(id: batch.folderId), folder.isEnabled else {
            return
        }

        if batch.requiresFullRescan || batch.paths.count > 120 {
            // Event loss, volume mount/unmount, or bulk filesystem operation -> bounded full folder reconciliation
            _ = await scanFolder(id: folder.id)
            return
        }

        let rules = (try? await database.fetchExclusionRules()) ?? []
        let volUUID = folder.volumeUUID ?? MetadataExtractor.volumeUUID(forPath: folder.path)
        var didChange = false

        // Sort so existing files are processed AFTER disappeared paths? Actually:
        // Processing existing paths FIRST lets inode/docID matching see the old record before it's marked missing,
        // OR if we check existing files when old path isn't yet marked missing, ReconciliationEngine matches by inode directly!
        let existingPaths = batch.paths.filter { path in
            var st = stat()
            return lstat(path, &st) == 0
        }
        let gonePaths = batch.paths.filter { path in
            var st = stat()
            return lstat(path, &st) != 0
        }

        for path in existingPaths + gonePaths {
            if rules.contains(where: { $0.matches(path: path) }) { continue }
            do {
                try await ReconciliationEngine.reconcileSinglePath(
                    path: path,
                    folderId: folder.id,
                    database: database,
                    volumeUUIDCache: volUUID
                )
                didChange = true
            } catch {
                // Keep processing remaining events resiliently
            }
        }

        if batch.latestEventId > folder.lastEventId {
            try? await database.updateFolderScanState(
                folderId: folder.id,
                lastEventId: batch.latestEventId,
                lastError: nil
            )
        }

        if didChange {
            notifyDataChanged()
        }
    }

    private func publishStatus(_ status: IndexingStatus) {
        currentStatus = status
        statusHandler?(status)
    }

    private func finishStatus(duration: TimeInterval, summary: String) {
        publishStatus(IndexingStatus(
            isIndexing: false,
            activeFolderName: nil,
            scannedCount: 0,
            totalEstimate: nil,
            lastCompletedAt: Date(),
            lastDurationSeconds: duration,
            lastSummary: summary
        ))
    }

    private func notifyDataChanged() {
        changeHandler?()
    }
}
