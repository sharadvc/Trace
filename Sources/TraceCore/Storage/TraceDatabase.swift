import Foundation

/// Actor-isolated persistent SQLite + FTS5 database for Trace.
/// Handles indexed folders, exclusion rules, file provenance records, full-text search,
/// lifecycle history, statistics, and complete index deletion.
public actor TraceDatabase {
    private let conn: SQLiteConnection
    public nonisolated let databasePath: String

    public init(path: String? = nil) throws {
        let resolvedPath = path ?? Self.defaultDatabasePath()
        self.databasePath = resolvedPath
        self.conn = try SQLiteConnection(path: resolvedPath)
        try Self.initializeSchema(on: conn)
    }

    public static func defaultDatabasePath() -> String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport
            .appendingPathComponent("Trace", isDirectory: true)
            .appendingPathComponent("trace.sqlite")
            .path
    }

    // MARK: - Schema

    private static func initializeSchema(on conn: SQLiteConnection) throws {
        try conn.execute("""
        CREATE TABLE IF NOT EXISTS schema_meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS indexed_folders (
            id TEXT PRIMARY KEY,
            path TEXT NOT NULL UNIQUE,
            display_name TEXT NOT NULL,
            bookmark_data BLOB,
            volume_uuid TEXT,
            is_enabled INTEGER NOT NULL DEFAULT 1,
            last_event_id INTEGER NOT NULL DEFAULT 0,
            last_scan_at REAL,
            last_error TEXT,
            created_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS exclusion_rules (
            id TEXT PRIMARY KEY,
            pattern TEXT NOT NULL UNIQUE,
            kind TEXT NOT NULL,
            created_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS saved_searches (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            query_text TEXT NOT NULL,
            kind_filter TEXT,
            origin_filter TEXT,
            date_preset TEXT,
            icon TEXT NOT NULL DEFAULT 'bookmark.fill',
            created_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS files (
            id TEXT PRIMARY KEY,
            folder_id TEXT NOT NULL REFERENCES indexed_folders(id) ON DELETE CASCADE,
            current_path TEXT NOT NULL,
            original_path TEXT NOT NULL,
            filename TEXT NOT NULL,
            file_extension TEXT NOT NULL DEFAULT '',
            uti TEXT,
            kind_category TEXT NOT NULL DEFAULT 'other',
            file_size INTEGER NOT NULL DEFAULT 0,
            is_symlink INTEGER NOT NULL DEFAULT 0,
            symlink_target TEXT,
            volume_uuid TEXT,
            inode INTEGER,
            document_id INTEGER,
            partial_hash TEXT,
            status TEXT NOT NULL,
            origin_status TEXT NOT NULL,
            identity_confidence TEXT NOT NULL DEFAULT 'exact',
            uncertain_candidate_id TEXT,
            uncertain_reason TEXT,
            source_url TEXT,
            referrer_url TEXT,
            where_froms_json TEXT NOT NULL DEFAULT '[]',
            source_domain TEXT,
            download_domain TEXT,
            downloading_app TEXT,
            quarantine_uuid TEXT,
            quarantine_flags TEXT,
            quarantine_date REAL,
            finder_tags_json TEXT NOT NULL DEFAULT '[]',
            finder_comment TEXT,
            downloaded_date REAL,
            added_date REAL,
            created_date REAL,
            modified_date REAL,
            effective_date REAL NOT NULL,
            first_indexed_at REAL NOT NULL,
            last_seen_at REAL NOT NULL,
            last_error TEXT
        );

        CREATE TABLE IF NOT EXISTS file_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            file_id TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
            event_type TEXT NOT NULL,
            old_path TEXT,
            new_path TEXT,
            detail TEXT,
            occurred_at REAL NOT NULL
        );

        CREATE VIRTUAL TABLE IF NOT EXISTS files_fts USING fts5(
            file_id UNINDEXED,
            filename,
            source_domain,
            download_domain,
            source_url,
            referrer_url,
            downloading_app,
            file_extension,
            kind_category,
            current_path,
            original_path,
            finder_tags,
            finder_comment,
            tokenize = 'unicode61 remove_diacritics 2'
        );

        CREATE INDEX IF NOT EXISTS idx_files_current_path ON files(current_path);
        CREATE INDEX IF NOT EXISTS idx_files_folder_status ON files(folder_id, status);
        CREATE INDEX IF NOT EXISTS idx_files_volume_inode ON files(volume_uuid, inode);
        CREATE INDEX IF NOT EXISTS idx_files_volume_docid ON files(volume_uuid, document_id);
        CREATE INDEX IF NOT EXISTS idx_files_quarantine_uuid ON files(quarantine_uuid);
        CREATE INDEX IF NOT EXISTS idx_files_partial_hash ON files(partial_hash, file_size);
        CREATE INDEX IF NOT EXISTS idx_files_effective_date ON files(effective_date DESC);
        CREATE INDEX IF NOT EXISTS idx_files_source_domain ON files(source_domain);
        CREATE INDEX IF NOT EXISTS idx_files_downloading_app ON files(downloading_app);
        CREATE INDEX IF NOT EXISTS idx_files_origin_status ON files(origin_status);
        CREATE INDEX IF NOT EXISTS idx_history_file_id ON file_history(file_id, occurred_at DESC);
        """)

        // Seed or migrate schema cleanly without losing existing indexed records
        let versionRows = try conn.query("SELECT value FROM schema_meta WHERE key = 'schema_version';") { $0.string(0) }
        if versionRows.isEmpty {
            try conn.run("INSERT INTO schema_meta(key, value) VALUES ('schema_version', '2');")
            for rule in ExclusionRule.defaultRules {
                try conn.run(
                    "INSERT OR IGNORE INTO exclusion_rules(id, pattern, kind, created_at) VALUES (?, ?, ?, ?);",
                    bindings: [
                        .text(rule.id),
                        .text(rule.pattern),
                        .text(rule.kind.rawValue),
                        .double(rule.createdAt.timeIntervalSince1970)
                    ]
                )
            }
        } else if versionRows.first == "1" {
            // Non-destructive v1 -> v2 migration: add Finder tags/comments columns and rebuild FTS5 table
            try conn.inTransaction {
                let cols = try conn.query("PRAGMA table_info(files);") { $0.string(1) }
                if !cols.contains("finder_tags_json") {
                    try conn.execute("ALTER TABLE files ADD COLUMN finder_tags_json TEXT NOT NULL DEFAULT '[]';")
                }
                if !cols.contains("finder_comment") {
                    try conn.execute("ALTER TABLE files ADD COLUMN finder_comment TEXT;")
                }
                try conn.execute("DROP TABLE IF EXISTS files_fts;")
                try conn.execute("""
                CREATE VIRTUAL TABLE files_fts USING fts5(
                    file_id UNINDEXED,
                    filename,
                    source_domain,
                    download_domain,
                    source_url,
                    referrer_url,
                    downloading_app,
                    file_extension,
                    kind_category,
                    current_path,
                    original_path,
                    finder_tags,
                    finder_comment,
                    tokenize = 'unicode61 remove_diacritics 2'
                );
                """)
                try conn.execute("""
                INSERT INTO files_fts(
                    file_id, filename, source_domain, download_domain, source_url,
                    referrer_url, downloading_app, file_extension, kind_category,
                    current_path, original_path, finder_tags, finder_comment
                )
                SELECT
                    id, filename, COALESCE(source_domain, ''), COALESCE(download_domain, ''),
                    COALESCE(source_url, ''), COALESCE(referrer_url, ''), COALESCE(downloading_app, ''),
                    file_extension, kind_category, current_path, original_path,
                    '', COALESCE(finder_comment, '')
                FROM files;
                """)
                try conn.run("UPDATE schema_meta SET value = '2' WHERE key = 'schema_version';")
            }
        }
    }

    // MARK: - Indexed Folders

    public func upsertFolder(_ folder: IndexedFolder) throws {
        try conn.run(
            """
            INSERT INTO indexed_folders(
                id, path, display_name, bookmark_data, volume_uuid,
                is_enabled, last_event_id, last_scan_at, last_error, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(path) DO UPDATE SET
                display_name = excluded.display_name,
                bookmark_data = COALESCE(excluded.bookmark_data, indexed_folders.bookmark_data),
                volume_uuid = COALESCE(excluded.volume_uuid, indexed_folders.volume_uuid),
                is_enabled = excluded.is_enabled,
                last_event_id = excluded.last_event_id,
                last_scan_at = excluded.last_scan_at,
                last_error = excluded.last_error;
            """,
            bindings: [
                .text(folder.id),
                .text(folder.path),
                .text(folder.displayName),
                folder.bookmarkData.map { .blob($0) } ?? .null,
                folder.volumeUUID.map { .text($0) } ?? .null,
                .integer(folder.isEnabled ? 1 : 0),
                .integer(Int64(bitPattern: folder.lastEventId)),
                folder.lastScanAt.map { .double($0.timeIntervalSince1970) } ?? .null,
                folder.lastError.map { .text($0) } ?? .null,
                .double(folder.createdAt.timeIntervalSince1970)
            ]
        )
    }

    public func fetchFolders() throws -> [IndexedFolder] {
        try conn.query(
            """
            SELECT id, path, display_name, bookmark_data, volume_uuid,
                   is_enabled, last_event_id, last_scan_at, last_error, created_at
            FROM indexed_folders
            ORDER BY created_at ASC;
            """
        ) { row in
            IndexedFolder(
                id: row.string(0),
                path: row.string(1),
                displayName: row.string(2),
                bookmarkData: row.optionalData(3),
                volumeUUID: row.optionalString(4),
                isEnabled: row.int64(5) != 0,
                lastEventId: UInt64(bitPattern: row.int64(6)),
                lastScanAt: row.optionalDate(7),
                lastError: row.optionalString(8),
                createdAt: row.date(9)
            )
        }
    }

    public func fetchFolder(id: String) throws -> IndexedFolder? {
        try conn.query(
            """
            SELECT id, path, display_name, bookmark_data, volume_uuid,
                   is_enabled, last_event_id, last_scan_at, last_error, created_at
            FROM indexed_folders WHERE id = ? LIMIT 1;
            """,
            bindings: [.text(id)]
        ) { row in
            IndexedFolder(
                id: row.string(0),
                path: row.string(1),
                displayName: row.string(2),
                bookmarkData: row.optionalData(3),
                volumeUUID: row.optionalString(4),
                isEnabled: row.int64(5) != 0,
                lastEventId: UInt64(bitPattern: row.int64(6)),
                lastScanAt: row.optionalDate(7),
                lastError: row.optionalString(8),
                createdAt: row.date(9)
            )
        }.first
    }

    public func updateFolderScanState(
        folderId: String,
        lastEventId: UInt64? = nil,
        lastScanAt: Date? = nil,
        lastError: String?,
        volumeUUID: String? = nil
    ) throws {
        var sets: [String] = ["last_error = ?"]
        var bindings: [SQLiteValue] = [lastError.map { .text($0) } ?? .null]

        if let lastEventId {
            sets.append("last_event_id = ?")
            bindings.append(.integer(Int64(bitPattern: lastEventId)))
        }
        if let lastScanAt {
            sets.append("last_scan_at = ?")
            bindings.append(.double(lastScanAt.timeIntervalSince1970))
        }
        if let volumeUUID {
            sets.append("volume_uuid = ?")
            bindings.append(.text(volumeUUID))
        }
        bindings.append(.text(folderId))

        try conn.run(
            "UPDATE indexed_folders SET \(sets.joined(separator: ", ")) WHERE id = ?;",
            bindings: bindings
        )
    }

    public func removeFolder(id: String) throws {
        try conn.inTransaction {
            try conn.run(
                "DELETE FROM files_fts WHERE file_id IN (SELECT id FROM files WHERE folder_id = ?);",
                bindings: [.text(id)]
            )
            try conn.run("DELETE FROM indexed_folders WHERE id = ?;", bindings: [.text(id)])
        }
    }

    // MARK: - Exclusion Rules

    public func fetchExclusionRules() throws -> [ExclusionRule] {
        try conn.query(
            "SELECT id, pattern, kind, created_at FROM exclusion_rules ORDER BY kind, pattern;"
        ) { row in
            ExclusionRule(
                id: row.string(0),
                pattern: row.string(1),
                kind: ExclusionRuleKind(rawValue: row.string(2)) ?? .folderName,
                createdAt: row.date(3)
            )
        }
    }

    public func addExclusionRule(_ rule: ExclusionRule) throws {
        try conn.run(
            "INSERT OR REPLACE INTO exclusion_rules(id, pattern, kind, created_at) VALUES (?, ?, ?, ?);",
            bindings: [
                .text(rule.id),
                .text(rule.pattern),
                .text(rule.kind.rawValue),
                .double(rule.createdAt.timeIntervalSince1970)
            ]
        )
    }

    public func removeExclusionRule(id: String) throws {
        try conn.run("DELETE FROM exclusion_rules WHERE id = ?;", bindings: [.text(id)])
    }

    // MARK: - Saved Smart Searches

    public func fetchSavedSearches() throws -> [SavedSearch] {
        try conn.query(
            """
            SELECT id, name, query_text, kind_filter, origin_filter, date_preset, icon, created_at
            FROM saved_searches
            ORDER BY created_at ASC;
            """
        ) { row in
            SavedSearch(
                id: row.string(0),
                name: row.string(1),
                queryText: row.string(2),
                kindFilterRaw: row.optionalString(3),
                originFilterRaw: row.optionalString(4),
                datePresetRaw: row.optionalString(5),
                icon: row.string(6),
                createdAt: row.date(7)
            )
        }
    }

    public func upsertSavedSearch(_ search: SavedSearch) throws {
        try conn.run(
            """
            INSERT INTO saved_searches(id, name, query_text, kind_filter, origin_filter, date_preset, icon, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                name = excluded.name,
                query_text = excluded.query_text,
                kind_filter = excluded.kind_filter,
                origin_filter = excluded.origin_filter,
                date_preset = excluded.date_preset,
                icon = excluded.icon;
            """,
            bindings: [
                .text(search.id),
                .text(search.name),
                .text(search.queryText),
                search.kindFilterRaw.map { .text($0) } ?? .null,
                search.originFilterRaw.map { .text($0) } ?? .null,
                search.datePresetRaw.map { .text($0) } ?? .null,
                .text(search.icon),
                .double(search.createdAt.timeIntervalSince1970)
            ]
        )
    }

    public func removeSavedSearch(id: String) throws {
        try conn.run("DELETE FROM saved_searches WHERE id = ?;", bindings: [.text(id)])
    }

    // MARK: - File CRUD & Batch Transactions

    public func saveBatch(records: [FileRecord], historyEvents: [FileHistoryEvent]) throws {
        guard !records.isEmpty || !historyEvents.isEmpty else { return }
        try conn.inTransaction {
            for record in records {
                try upsertFileInTransaction(record)
            }
            for event in historyEvents {
                try insertHistoryInTransaction(event)
            }
        }
    }

    public func upsertFile(_ record: FileRecord, historyEvent: FileHistoryEvent? = nil) throws {
        try conn.inTransaction {
            try upsertFileInTransaction(record)
            if let historyEvent {
                try insertHistoryInTransaction(historyEvent)
            }
        }
    }

    private func upsertFileInTransaction(_ record: FileRecord) throws {
        let whereFromsJSON: String
        if let data = try? JSONEncoder().encode(record.whereFroms),
           let json = String(data: data, encoding: .utf8)
        {
            whereFromsJSON = json
        } else {
            whereFromsJSON = "[]"
        }

        let finderTagsJSON: String
        if let data = try? JSONEncoder().encode(record.finderTags),
           let json = String(data: data, encoding: .utf8)
        {
            finderTagsJSON = json
        } else {
            finderTagsJSON = "[]"
        }

        try conn.run(
            """
            INSERT INTO files(
                id, folder_id, current_path, original_path, filename, file_extension,
                uti, kind_category, file_size, is_symlink, symlink_target,
                volume_uuid, inode, document_id, partial_hash,
                status, origin_status, identity_confidence, uncertain_candidate_id, uncertain_reason,
                source_url, referrer_url, where_froms_json, source_domain, download_domain,
                downloading_app, quarantine_uuid, quarantine_flags, quarantine_date,
                finder_tags_json, finder_comment,
                downloaded_date, added_date, created_date, modified_date,
                effective_date, first_indexed_at, last_seen_at, last_error
            ) VALUES (
                ?, ?, ?, ?, ?, ?,
                ?, ?, ?, ?, ?,
                ?, ?, ?, ?,
                ?, ?, ?, ?, ?,
                ?, ?, ?, ?, ?,
                ?, ?, ?, ?,
                ?, ?,
                ?, ?, ?, ?,
                ?, ?, ?, ?
            )
            ON CONFLICT(id) DO UPDATE SET
                folder_id = excluded.folder_id,
                current_path = excluded.current_path,
                original_path = excluded.original_path,
                filename = excluded.filename,
                file_extension = excluded.file_extension,
                uti = excluded.uti,
                kind_category = excluded.kind_category,
                file_size = excluded.file_size,
                is_symlink = excluded.is_symlink,
                symlink_target = excluded.symlink_target,
                volume_uuid = excluded.volume_uuid,
                inode = excluded.inode,
                document_id = excluded.document_id,
                partial_hash = excluded.partial_hash,
                status = excluded.status,
                origin_status = excluded.origin_status,
                identity_confidence = excluded.identity_confidence,
                uncertain_candidate_id = excluded.uncertain_candidate_id,
                uncertain_reason = excluded.uncertain_reason,
                source_url = excluded.source_url,
                referrer_url = excluded.referrer_url,
                where_froms_json = excluded.where_froms_json,
                source_domain = excluded.source_domain,
                download_domain = excluded.download_domain,
                downloading_app = excluded.downloading_app,
                quarantine_uuid = excluded.quarantine_uuid,
                quarantine_flags = excluded.quarantine_flags,
                quarantine_date = excluded.quarantine_date,
                finder_tags_json = excluded.finder_tags_json,
                finder_comment = excluded.finder_comment,
                downloaded_date = excluded.downloaded_date,
                added_date = excluded.added_date,
                created_date = excluded.created_date,
                modified_date = excluded.modified_date,
                effective_date = excluded.effective_date,
                last_seen_at = excluded.last_seen_at,
                last_error = excluded.last_error;
            """,
            bindings: [
                .text(record.id),
                .text(record.folderId),
                .text(record.currentPath),
                .text(record.originalPath),
                .text(record.filename),
                .text(record.fileExtension),
                record.uti.map { .text($0) } ?? .null,
                .text(record.kindCategory.rawValue),
                .integer(record.fileSize),
                .integer(record.isSymlink ? 1 : 0),
                record.symlinkTarget.map { .text($0) } ?? .null,
                record.volumeUUID.map { .text($0) } ?? .null,
                record.inode.map { .integer(Int64(bitPattern: $0)) } ?? .null,
                record.documentId.map { .integer(Int64($0)) } ?? .null,
                record.partialHash.map { .text($0) } ?? .null,
                .text(record.status.rawValue),
                .text(record.originStatus.rawValue),
                .text(record.identityConfidence.rawValue),
                record.uncertainCandidateId.map { .text($0) } ?? .null,
                record.uncertainReason.map { .text($0) } ?? .null,
                record.sourceURL.map { .text($0) } ?? .null,
                record.referrerURL.map { .text($0) } ?? .null,
                .text(whereFromsJSON),
                record.sourceDomain.map { .text($0) } ?? .null,
                record.downloadDomain.map { .text($0) } ?? .null,
                record.downloadingApp.map { .text($0) } ?? .null,
                record.quarantineUUID.map { .text($0) } ?? .null,
                record.quarantineFlags.map { .text($0) } ?? .null,
                record.quarantineDate.map { .double($0.timeIntervalSince1970) } ?? .null,
                .text(finderTagsJSON),
                record.finderComment.map { .text($0) } ?? .null,
                record.downloadedDate.map { .double($0.timeIntervalSince1970) } ?? .null,
                record.addedDate.map { .double($0.timeIntervalSince1970) } ?? .null,
                record.createdDate.map { .double($0.timeIntervalSince1970) } ?? .null,
                record.modifiedDate.map { .double($0.timeIntervalSince1970) } ?? .null,
                .double(record.effectiveDate.timeIntervalSince1970),
                .double(record.firstIndexedAt.timeIntervalSince1970),
                .double(record.lastSeenAt.timeIntervalSince1970),
                record.lastError.map { .text($0) } ?? .null
            ]
        )

        // Keep FTS5 synchronized transactionally
        try conn.run("DELETE FROM files_fts WHERE file_id = ?;", bindings: [.text(record.id)])
        try conn.run(
            """
            INSERT INTO files_fts(
                file_id, filename, source_domain, download_domain, source_url,
                referrer_url, downloading_app, file_extension, kind_category,
                current_path, original_path, finder_tags, finder_comment
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(record.id),
                .text(record.filename),
                .text(record.sourceDomain ?? ""),
                .text(record.downloadDomain ?? ""),
                .text(record.sourceURL ?? ""),
                .text(record.referrerURL ?? ""),
                .text(record.downloadingApp ?? ""),
                .text(record.fileExtension),
                .text(record.kindCategory.label),
                .text(record.currentPath),
                .text(record.originalPath),
                .text(record.finderTags.joined(separator: " ")),
                .text(record.finderComment ?? "")
            ]
        )
    }

    private func insertHistoryInTransaction(_ event: FileHistoryEvent) throws {
        try conn.run(
            """
            INSERT INTO file_history(file_id, event_type, old_path, new_path, detail, occurred_at)
            VALUES (?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(event.fileId),
                .text(event.eventType.rawValue),
                event.oldPath.map { .text($0) } ?? .null,
                event.newPath.map { .text($0) } ?? .null,
                event.detail.map { .text($0) } ?? .null,
                .double(event.occurredAt.timeIntervalSince1970)
            ]
        )
    }

    public func deleteFileRecord(id: String) throws {
        try conn.inTransaction {
            try conn.run("DELETE FROM files_fts WHERE file_id = ?;", bindings: [.text(id)])
            try conn.run("DELETE FROM files WHERE id = ?;", bindings: [.text(id)])
        }
    }

    // MARK: - Lookup Helpers for Reconciliation

    public func fetchFiles(inFolder folderId: String) throws -> [FileRecord] {
        try conn.query(
            "\(Self.fileSelectColumns) FROM files WHERE folder_id = ?;",
            bindings: [.text(folderId)],
            map: Self.mapFileRow
        )
    }

    public func fetchFile(id: String) throws -> FileRecord? {
        try conn.query(
            "\(Self.fileSelectColumns) FROM files WHERE id = ? LIMIT 1;",
            bindings: [.text(id)],
            map: Self.mapFileRow
        ).first
    }

    public func fetchFile(atCurrentPath path: String, status: FilePresenceStatus? = nil) throws -> FileRecord? {
        if let status {
            return try conn.query(
                "\(Self.fileSelectColumns) FROM files WHERE current_path = ? AND status = ? ORDER BY last_seen_at DESC LIMIT 1;",
                bindings: [.text(path), .text(status.rawValue)],
                map: Self.mapFileRow
            ).first
        }
        return try conn.query(
            "\(Self.fileSelectColumns) FROM files WHERE current_path = ? ORDER BY CASE status WHEN 'present' THEN 0 ELSE 1 END, last_seen_at DESC LIMIT 1;",
            bindings: [.text(path)],
            map: Self.mapFileRow
        ).first
    }

    public func fetchFiles(volumeUUID: String, inode: UInt64) throws -> [FileRecord] {
        try conn.query(
            "\(Self.fileSelectColumns) FROM files WHERE volume_uuid = ? AND inode = ?;",
            bindings: [.text(volumeUUID), .integer(Int64(bitPattern: inode))],
            map: Self.mapFileRow
        )
    }

    public func fetchFiles(volumeUUID: String, documentId: UInt32) throws -> [FileRecord] {
        try conn.query(
            "\(Self.fileSelectColumns) FROM files WHERE volume_uuid = ? AND document_id = ?;",
            bindings: [.text(volumeUUID), .integer(Int64(documentId))],
            map: Self.mapFileRow
        )
    }

    public func fetchFiles(quarantineUUID: String) throws -> [FileRecord] {
        try conn.query(
            "\(Self.fileSelectColumns) FROM files WHERE quarantine_uuid = ?;",
            bindings: [.text(quarantineUUID)],
            map: Self.mapFileRow
        )
    }

    public func fetchMissingCandidates(partialHash: String, fileSize: Int64) throws -> [FileRecord] {
        try conn.query(
            "\(Self.fileSelectColumns) FROM files WHERE status = 'missing' AND partial_hash = ? AND file_size = ?;",
            bindings: [.text(partialHash), .integer(fileSize)],
            map: Self.mapFileRow
        )
    }

    public func fetchHistory(forFileId fileId: String) throws -> [FileHistoryEvent] {
        try conn.query(
            """
            SELECT id, file_id, event_type, old_path, new_path, detail, occurred_at
            FROM file_history
            WHERE file_id = ?
            ORDER BY occurred_at DESC, id DESC;
            """,
            bindings: [.text(fileId)]
        ) { row in
            FileHistoryEvent(
                id: row.int64(0),
                fileId: row.string(1),
                eventType: HistoryEventType(rawValue: row.string(2)) ?? .indexed,
                oldPath: row.optionalString(3),
                newPath: row.optionalString(4),
                detail: row.optionalString(5),
                occurredAt: row.date(6)
            )
        }
    }

    /// Marks all present files in a folder on a disconnected volume as `volume_offline`.
    public func markFolderVolumeOffline(folderId: String, now: Date = Date()) throws {
        try conn.inTransaction {
            let presentIds = try conn.query(
                "SELECT id, current_path FROM files WHERE folder_id = ? AND status = 'present';",
                bindings: [.text(folderId)]
            ) { ($0.string(0), $0.string(1)) }

            try conn.run(
                "UPDATE files SET status = 'volume_offline' WHERE folder_id = ? AND status = 'present';",
                bindings: [.text(folderId)]
            )

            for (fileId, path) in presentIds {
                try insertHistoryInTransaction(
                    FileHistoryEvent(
                        fileId: fileId,
                        eventType: .volumeOffline,
                        oldPath: path,
                        detail: "Volume disconnected",
                        occurredAt: now
                    )
                )
            }
        }
    }

    /// User explicitly confirms an uncertain identity match, transferring provenance from the missing candidate.
    public func confirmUncertainMatch(fileId: String) throws {
        guard var current = try fetchFile(id: fileId),
              let candidateId = current.uncertainCandidateId,
              let candidate = try fetchFile(id: candidateId)
        else { return }

        let now = Date()
        try conn.inTransaction {
            current.sourceURL = candidate.sourceURL
            current.referrerURL = candidate.referrerURL
            current.whereFroms = candidate.whereFroms
            current.sourceDomain = candidate.sourceDomain
            current.downloadDomain = candidate.downloadDomain
            current.downloadingApp = candidate.downloadingApp
            current.quarantineUUID = candidate.quarantineUUID
            current.quarantineFlags = candidate.quarantineFlags
            current.quarantineDate = candidate.quarantineDate
            current.downloadedDate = candidate.downloadedDate ?? current.downloadedDate
            current.originalPath = candidate.originalPath
            current.originStatus = candidate.originStatus
            current.identityConfidence = .exact
            current.uncertainCandidateId = nil
            current.uncertainReason = nil

            try upsertFileInTransaction(current)
            try insertHistoryInTransaction(
                FileHistoryEvent(
                    fileId: current.id,
                    eventType: .confirmedIdentity,
                    oldPath: candidate.currentPath,
                    newPath: current.currentPath,
                    detail: "User confirmed identity match with missing file \(candidate.filename)",
                    occurredAt: now
                )
            )
            // Remove superseded missing record to keep history clean
            try conn.run("DELETE FROM files_fts WHERE file_id = ?;", bindings: [.text(candidate.id)])
            try conn.run("DELETE FROM files WHERE id = ?;", bindings: [.text(candidate.id)])
        }
    }

    /// User dismisses an uncertain identity match, keeping the file as explicitly Unknown Origin.
    public func dismissUncertainMatch(fileId: String) throws {
        guard var current = try fetchFile(id: fileId) else { return }
        let now = Date()
        try conn.inTransaction {
            current.originStatus = .unknown
            current.identityConfidence = .exact
            current.uncertainCandidateId = nil
            current.uncertainReason = nil
            try upsertFileInTransaction(current)
            try insertHistoryInTransaction(
                FileHistoryEvent(
                    fileId: current.id,
                    eventType: .dismissedMatch,
                    newPath: current.currentPath,
                    detail: "User dismissed uncertain origin candidate",
                    occurredAt: now
                )
            )
        }
    }

    // MARK: - Search (SQLite FTS5 + Structured Filters)

    public func search(_ query: SearchQuery) throws -> [FileRecord] {
        var joins = ""
        var whereClauses: [String] = []
        var bindings: [SQLiteValue] = []
        let hasFTS = !query.freeTextTerms.isEmpty

        if hasFTS {
            let ftsExpr = Self.buildFTS5Expression(terms: query.freeTextTerms)
            if !ftsExpr.isEmpty {
                joins = "INNER JOIN files_fts ON files_fts.file_id = files.id"
                whereClauses.append("files_fts MATCH ?")
                bindings.append(.text(ftsExpr))
            }
        }

        if let domain = query.domainFilter, !domain.isEmpty {
            whereClauses.append("(LOWER(files.source_domain) LIKE ? OR LOWER(files.download_domain) LIKE ? OR LOWER(files.source_url) LIKE ? OR LOWER(files.referrer_url) LIKE ?)")
            let pattern = "%\(domain.lowercased())%"
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
        }

        if let app = query.appFilter, !app.isEmpty {
            whereClauses.append("LOWER(files.downloading_app) LIKE ?")
            bindings.append(.text("%\(app.lowercased())%"))
        }

        if let tag = query.tagFilter, !tag.isEmpty {
            whereClauses.append("LOWER(files.finder_tags_json) LIKE ?")
            bindings.append(.text("%\"\(tag.lowercased())\"%"))
        }

        if let ext = query.extensionFilter, !ext.isEmpty {
            whereClauses.append("LOWER(files.file_extension) = ?")
            bindings.append(.text(ext.lowercased()))
        }

        if let kind = query.kindFilter {
            whereClauses.append("files.kind_category = ?")
            bindings.append(.text(kind.rawValue))
        }

        if let folderId = query.folderIdFilter {
            whereClauses.append("files.folder_id = ?")
            bindings.append(.text(folderId))
        }

        if let presence = query.presenceFilter {
            whereClauses.append("files.status = ?")
            bindings.append(.text(presence.rawValue))
        }

        if let origin = query.originFilter {
            whereClauses.append("files.origin_status = ?")
            bindings.append(.text(origin.rawValue))
        }

        if query.movedOnly {
            whereClauses.append("files.current_path != files.original_path")
        }

        if let from = query.dateFrom {
            whereClauses.append("files.effective_date >= ?")
            bindings.append(.double(from.timeIntervalSince1970))
        }

        if let to = query.dateTo {
            whereClauses.append("files.effective_date <= ?")
            bindings.append(.double(to.timeIntervalSince1970))
        }

        let whereSQL = whereClauses.isEmpty ? "" : "WHERE " + whereClauses.joined(separator: " AND ")

        let orderSQL: String
        switch query.sortOrder {
        case .dateDescending:
            orderSQL = "ORDER BY files.effective_date DESC, files.filename ASC"
        case .dateAscending:
            orderSQL = "ORDER BY files.effective_date ASC, files.filename ASC"
        case .nameAscending:
            orderSQL = "ORDER BY LOWER(files.filename) ASC"
        case .sizeDescending:
            orderSQL = "ORDER BY files.file_size DESC, files.effective_date DESC"
        case .relevance:
            if hasFTS && !joins.isEmpty {
                // Boost filename & source_domain matches using BM25 column weights
                orderSQL = "ORDER BY bm25(files_fts, 0.0, 10.0, 8.0, 6.0, 4.0, 4.0, 6.0, 5.0, 3.0, 2.0, 1.0, 5.0, 3.0), files.effective_date DESC"
            } else {
                orderSQL = "ORDER BY files.effective_date DESC"
            }
        }

        let sql = """
        \(Self.fileSelectColumns)
        FROM files
        \(joins)
        \(whereSQL)
        \(orderSQL)
        LIMIT ? OFFSET ?;
        """
        bindings.append(.integer(Int64(query.limit)))
        bindings.append(.integer(Int64(query.offset)))

        return try conn.query(sql, bindings: bindings, map: Self.mapFileRow)
    }

    /// Converts free-text user terms into a safe, injection-proof FTS5 prefix query.
    public static func buildFTS5Expression(terms: [String]) -> String {
        var clauses: [String] = []
        for term in terms {
            // Split on non-alphanumeric separators so URLs like "github.com/apple" match cleanly in unicode61
            let subtokens = term
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
            for sub in subtokens {
                let escaped = sub.replacingOccurrences(of: "\"", with: "")
                if !escaped.isEmpty {
                    clauses.append("\"\(escaped)\"*")
                }
            }
        }
        return clauses.joined(separator: " AND ")
    }

    // MARK: - Duplicate Detection & Archive Lineage (Read-Only)

    /// Finds groups of present duplicate downloads matching identical `(partial_hash, file_size)`
    /// or identical `source_url`, sorted by reclaimable bytes descending.
    public func fetchDuplicateGroups() throws -> [DuplicateGroup] {
        var groups: [DuplicateGroup] = []
        var groupedRecordIds: Set<String> = []

        // 1. Exact content fingerprint + size duplicates (non-empty present files)
        let hashKeys = try conn.query(
            """
            SELECT partial_hash, file_size
            FROM files
            WHERE status = 'present' AND partial_hash IS NOT NULL AND partial_hash != '' AND file_size > 0
            GROUP BY partial_hash, file_size
            HAVING COUNT(*) > 1;
            """
        ) { ($0.string(0), $0.int64(1)) }

        for (hash, size) in hashKeys {
            let members = try conn.query(
                """
                \(Self.fileSelectColumns)
                FROM files
                WHERE status = 'present' AND partial_hash = ? AND file_size = ?
                ORDER BY effective_date DESC;
                """,
                bindings: [.text(hash), .integer(size)],
                map: Self.mapFileRow
            )
            if members.count > 1 {
                for m in members { groupedRecordIds.insert(m.id) }
                let label = members.first?.filename ?? "Identical Files"
                groups.append(DuplicateGroup(
                    id: "fp:\(hash):\(size)",
                    matchKind: .sameFingerprint,
                    label: label,
                    records: members
                ))
            }
        }

        // 2. Same direct download URL duplicates (for files not already fully covered by fingerprint groups)
        let urlKeys = try conn.query(
            """
            SELECT source_url
            FROM files
            WHERE status = 'present' AND source_url IS NOT NULL AND source_url != ''
            GROUP BY source_url
            HAVING COUNT(*) > 1;
            """
        ) { $0.string(0) }

        for srcURL in urlKeys {
            let members = try conn.query(
                """
                \(Self.fileSelectColumns)
                FROM files
                WHERE status = 'present' AND source_url = ?
                ORDER BY effective_date DESC;
                """,
                bindings: [.text(srcURL)],
                map: Self.mapFileRow
            )
            let ungroupedCount = members.filter { !groupedRecordIds.contains($0.id) }.count
            if members.count > 1 && ungroupedCount > 0 {
                let label = members.first?.displayDomain ?? members.first?.filename ?? srcURL
                groups.append(DuplicateGroup(
                    id: "url:\(srcURL)",
                    matchKind: .sameSourceURL,
                    label: label,
                    records: members
                ))
            }
        }

        return groups.sorted { lhs, rhs in
            if lhs.reclaimableBytes != rhs.reclaimableBytes {
                return lhs.reclaimableBytes > rhs.reclaimableBytes
            }
            return lhs.records.count > rhs.records.count
        }
    }

    /// Finds an archive or disk image that shares the exact same `quarantine_uuid` as `record`
    /// and holds verified web origin metadata (honest archive-to-extracted provenance linking).
    public func fetchArchiveOriginLink(for record: FileRecord) throws -> FileRecord? {
        guard let qUUID = record.quarantineUUID, !qUUID.isEmpty else { return nil }
        guard record.kindCategory != .archive && record.kindCategory != .diskImage else { return nil }

        return try conn.query(
            """
            \(Self.fileSelectColumns)
            FROM files
            WHERE quarantine_uuid = ?
              AND id != ?
              AND kind_category IN ('archive', 'disk_image')
              AND origin_status = 'verified'
            ORDER BY first_indexed_at ASC
            LIMIT 1;
            """,
            bindings: [.text(qUUID), .text(record.id)],
            map: Self.mapFileRow
        ).first
    }

    /// Finds tracked non-archive files sharing an archive/disk image's exact `quarantine_uuid`.
    public func fetchExtractedChildren(forArchive record: FileRecord) throws -> [FileRecord] {
        guard let qUUID = record.quarantineUUID, !qUUID.isEmpty else { return [] }
        guard record.kindCategory == .archive || record.kindCategory == .diskImage else { return [] }

        return try conn.query(
            """
            \(Self.fileSelectColumns)
            FROM files
            WHERE quarantine_uuid = ?
              AND id != ?
              AND kind_category NOT IN ('archive', 'disk_image')
            ORDER BY filename ASC
            LIMIT 50;
            """,
            bindings: [.text(qUUID), .text(record.id)],
            map: Self.mapFileRow
        )
    }

    // MARK: - Facets & Stats

    public func fetchTopDomains(limit: Int = 40) throws -> [FacetCount] {
        try conn.query(
            """
            SELECT COALESCE(NULLIF(source_domain, ''), download_domain) AS dom, COUNT(*) AS cnt
            FROM files
            WHERE COALESCE(NULLIF(source_domain, ''), download_domain) IS NOT NULL
            GROUP BY dom
            ORDER BY cnt DESC, dom ASC
            LIMIT ?;
            """,
            bindings: [.integer(Int64(limit))]
        ) { row in
            FacetCount(name: row.string(0), count: Int(row.int64(1)))
        }
    }

    public func fetchTopApps(limit: Int = 30) throws -> [FacetCount] {
        try conn.query(
            """
            SELECT downloading_app, COUNT(*) AS cnt
            FROM files
            WHERE downloading_app IS NOT NULL AND downloading_app != ''
            GROUP BY downloading_app
            ORDER BY cnt DESC, downloading_app ASC
            LIMIT ?;
            """,
            bindings: [.integer(Int64(limit))]
        ) { row in
            FacetCount(name: row.string(0), count: Int(row.int64(1)))
        }
    }

    public func fetchFolderFileCounts() throws -> [String: Int] {
        let rows = try conn.query(
            "SELECT folder_id, COUNT(*) FROM files GROUP BY folder_id;"
        ) { ($0.string(0), Int($0.int64(1))) }
        return Dictionary(uniqueKeysWithValues: rows)
    }

    public func fetchStats() throws -> IndexStats {
        let row = try conn.query(
            """
            SELECT
                COUNT(*),
                SUM(CASE WHEN status = 'present' THEN 1 ELSE 0 END),
                SUM(CASE WHEN status = 'missing' THEN 1 ELSE 0 END),
                SUM(CASE WHEN status = 'volume_offline' THEN 1 ELSE 0 END),
                SUM(CASE WHEN origin_status = 'verified' THEN 1 ELSE 0 END),
                SUM(CASE WHEN origin_status = 'quarantine_only' THEN 1 ELSE 0 END),
                SUM(CASE WHEN origin_status = 'unknown' THEN 1 ELSE 0 END),
                SUM(CASE WHEN origin_status = 'uncertain' THEN 1 ELSE 0 END),
                SUM(CASE WHEN current_path != original_path THEN 1 ELSE 0 END),
                COUNT(DISTINCT COALESCE(NULLIF(source_domain, ''), download_domain)),
                COUNT(DISTINCT NULLIF(downloading_app, ''))
            FROM files;
            """
        ) { r in
            (
                Int(r.int64(0)),
                Int(r.optionalInt64(1) ?? 0),
                Int(r.optionalInt64(2) ?? 0),
                Int(r.optionalInt64(3) ?? 0),
                Int(r.optionalInt64(4) ?? 0),
                Int(r.optionalInt64(5) ?? 0),
                Int(r.optionalInt64(6) ?? 0),
                Int(r.optionalInt64(7) ?? 0),
                Int(r.optionalInt64(8) ?? 0),
                Int(r.optionalInt64(9) ?? 0),
                Int(r.optionalInt64(10) ?? 0)
            )
        }.first

        var dbBytes: Int64 = 0
        if databasePath != ":memory:" {
            let base = (try? FileManager.default.attributesOfItem(atPath: databasePath)[.size] as? Int64) ?? 0
            let wal = (try? FileManager.default.attributesOfItem(atPath: databasePath + "-wal")[.size] as? Int64) ?? 0
            dbBytes = base + wal
        }

        guard let r = row else { return IndexStats(databaseBytes: dbBytes) }
        return IndexStats(
            totalFiles: r.0,
            presentFiles: r.1,
            missingFiles: r.2,
            offlineFiles: r.3,
            verifiedOriginFiles: r.4,
            quarantineOnlyFiles: r.5,
            unknownOriginFiles: r.6,
            uncertainFiles: r.7,
            movedFiles: r.8,
            domainCount: r.9,
            appCount: r.10,
            databaseBytes: dbBytes
        )
    }

    /// Computes local-only storage and origin analytics from SQLite in a few milliseconds.
    public func fetchInsightsSnapshot() throws -> InsightsSnapshot {
        let totals = try conn.query(
            """
            SELECT
                COALESCE(SUM(file_size), 0),
                COALESCE(SUM(CASE WHEN status = 'present' THEN file_size ELSE 0 END), 0)
            FROM files;
            """
        ) { ($0.int64(0), $0.int64(1)) }.first ?? (0, 0)

        let domains = try conn.query(
            """
            SELECT
                COALESCE(NULLIF(source_domain, ''), download_domain) AS dom,
                COUNT(*) AS cnt,
                COALESCE(SUM(file_size), 0) AS bytes
            FROM files
            WHERE COALESCE(NULLIF(source_domain, ''), download_domain) IS NOT NULL
            GROUP BY dom
            ORDER BY bytes DESC, cnt DESC
            LIMIT 10;
            """
        ) { row in
            DomainStorageMetric(
                domain: row.string(0),
                fileCount: Int(row.int64(1)),
                totalBytes: row.int64(2)
            )
        }

        let apps = try conn.query(
            """
            SELECT
                downloading_app,
                COUNT(*) AS cnt,
                COALESCE(SUM(file_size), 0) AS bytes
            FROM files
            WHERE downloading_app IS NOT NULL AND downloading_app != ''
            GROUP BY downloading_app
            ORDER BY cnt DESC, bytes DESC
            LIMIT 8;
            """
        ) { row in
            AppStorageMetric(
                appName: row.string(0),
                fileCount: Int(row.int64(1)),
                totalBytes: row.int64(2)
            )
        }

        let monthsRaw = try conn.query(
            """
            SELECT
                strftime('%Y-%m', effective_date, 'unixepoch', 'localtime') AS ym,
                COUNT(*) AS cnt,
                COALESCE(SUM(file_size), 0) AS bytes
            FROM files
            WHERE ym IS NOT NULL
            GROUP BY ym
            ORDER BY ym DESC
            LIMIT 12;
            """
        ) { ($0.string(0), Int($0.int64(1)), $0.int64(2)) }.reversed()

        let inFmt = DateFormatter()
        inFmt.dateFormat = "yyyy-MM"
        let outFmt = DateFormatter()
        outFmt.dateFormat = "MMM"

        let monthly: [MonthlyDownloadMetric] = monthsRaw.map { ym, cnt, bytes in
            let label = inFmt.date(from: ym).map { outFmt.string(from: $0) } ?? ym
            return MonthlyDownloadMetric(monthKey: ym, label: label, fileCount: cnt, totalBytes: bytes)
        }

        return InsightsSnapshot(
            totalBytes: totals.0,
            presentBytes: totals.1,
            topDomainsBySize: domains,
            topAppsBySize: apps,
            monthlyActivity: monthly
        )
    }

    // MARK: - Privacy: Delete Index

    /// Completely wipes all indexed file metadata and history. Optionally removes watched folders as well.
    public func deleteIndex(removeFolders: Bool = false) throws {
        try conn.inTransaction {
            try conn.run("DELETE FROM files_fts;")
            try conn.run("DELETE FROM file_history;")
            try conn.run("DELETE FROM files;")
            if removeFolders {
                try conn.run("DELETE FROM indexed_folders;")
            } else {
                try conn.run("UPDATE indexed_folders SET last_event_id = 0, last_scan_at = NULL, last_error = NULL;")
            }
        }
        try conn.execute("VACUUM;")
    }

    // MARK: - Row Mapping

    private static let fileSelectColumns = """
    SELECT
        files.id, files.folder_id, files.current_path, files.original_path, files.filename, files.file_extension,
        files.uti, files.kind_category, files.file_size, files.is_symlink, files.symlink_target,
        files.volume_uuid, files.inode, files.document_id, files.partial_hash,
        files.status, files.origin_status, files.identity_confidence, files.uncertain_candidate_id, files.uncertain_reason,
        files.source_url, files.referrer_url, files.where_froms_json, files.source_domain, files.download_domain,
        files.downloading_app, files.quarantine_uuid, files.quarantine_flags, files.quarantine_date,
        files.finder_tags_json, files.finder_comment,
        files.downloaded_date, files.added_date, files.created_date, files.modified_date,
        files.effective_date, files.first_indexed_at, files.last_seen_at, files.last_error
    """

    private static func mapFileRow(_ row: SQLiteRow) -> FileRecord {
        let whereFromsJSON = row.string(22)
        let whereFroms: [String] = (try? JSONDecoder().decode([String].self, from: Data(whereFromsJSON.utf8))) ?? []
        let finderTagsJSON = row.string(29)
        let finderTags: [String] = (try? JSONDecoder().decode([String].self, from: Data(finderTagsJSON.utf8))) ?? []

        return FileRecord(
            id: row.string(0),
            folderId: row.string(1),
            currentPath: row.string(2),
            originalPath: row.string(3),
            filename: row.string(4),
            fileExtension: row.string(5),
            uti: row.optionalString(6),
            kindCategory: FileKindCategory(rawValue: row.string(7)) ?? .other,
            fileSize: row.int64(8),
            isSymlink: row.int64(9) != 0,
            symlinkTarget: row.optionalString(10),
            volumeUUID: row.optionalString(11),
            inode: row.optionalInt64(12).map { UInt64(bitPattern: $0) },
            documentId: row.optionalInt64(13).map { UInt32($0) },
            partialHash: row.optionalString(14),
            status: FilePresenceStatus(rawValue: row.string(15)) ?? .present,
            originStatus: OriginStatus(rawValue: row.string(16)) ?? .unknown,
            identityConfidence: IdentityConfidence(rawValue: row.string(17)) ?? .exact,
            uncertainCandidateId: row.optionalString(18),
            uncertainReason: row.optionalString(19),
            sourceURL: row.optionalString(20),
            referrerURL: row.optionalString(21),
            whereFroms: whereFroms,
            sourceDomain: row.optionalString(23),
            downloadDomain: row.optionalString(24),
            downloadingApp: row.optionalString(25),
            quarantineUUID: row.optionalString(26),
            quarantineFlags: row.optionalString(27),
            quarantineDate: row.optionalDate(28),
            finderTags: finderTags,
            finderComment: row.optionalString(30),
            downloadedDate: row.optionalDate(31),
            addedDate: row.optionalDate(32),
            createdDate: row.optionalDate(33),
            modifiedDate: row.optionalDate(34),
            effectiveDate: row.date(35),
            firstIndexedAt: row.date(36),
            lastSeenAt: row.date(37),
            lastError: row.optionalString(38)
        )
    }
}
