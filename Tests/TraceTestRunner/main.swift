import Darwin
import Foundation
import TraceCore

// MARK: - Minimal Zero-Dependency Test Harness (works on CommandLineTools without Xcode.app)

struct AssertionFailure: Error, CustomStringConvertible {
    let message: String
    let file: String
    let line: Int
    var description: String { "\(URL(fileURLWithPath: file).lastPathComponent):\(line): \(message)" }
}

func check(_ condition: Bool, _ message: String = "Assertion failed", file: String = #filePath, line: Int = #line) throws {
    if !condition {
        throw AssertionFailure(message: message, file: file, line: line)
    }
}

enum TestFixtures {
    static func makeTempDirectory(prefix: String = "TraceTest") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    static func createFile(
        in dir: URL,
        name: String,
        content: Data = Data("hello trace download".utf8),
        whereFroms: [String]? = nil,
        quarantine: String? = nil,
        downloadedDate: Date? = nil
    ) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url)

        if let whereFroms {
            let plistData = try PropertyListSerialization.data(fromPropertyList: whereFroms, format: .binary, options: 0)
            let res = plistData.withUnsafeBytes { ptr in
                setxattr(url.path, "com.apple.metadata:kMDItemWhereFroms", ptr.baseAddress, plistData.count, 0, 0)
            }
            try check(res == 0, "setxattr kMDItemWhereFroms failed with errno \(errno)")
        }

        if let quarantine {
            let data = Data(quarantine.utf8)
            let res = data.withUnsafeBytes { ptr in
                setxattr(url.path, "com.apple.quarantine", ptr.baseAddress, data.count, 0, 0)
            }
            try check(res == 0, "setxattr com.apple.quarantine failed with errno \(errno)")
        }

        if let downloadedDate {
            let plistData = try PropertyListSerialization.data(fromPropertyList: [downloadedDate], format: .binary, options: 0)
            let res = plistData.withUnsafeBytes { ptr in
                setxattr(url.path, "com.apple.metadata:kMDItemDownloadedDate", ptr.baseAddress, plistData.count, 0, 0)
            }
            try check(res == 0, "setxattr kMDItemDownloadedDate failed with errno \(errno)")
        }

        return url
    }

    static func residentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.resident_size) / (1024.0 * 1024.0)
    }
}

// MARK: - Test Cases

func testQuarantineParsing() throws {
    let raw = "00c3;65c0a81f;Google Chrome;8A5E1B24-0934-41E7-B8C0-1A2B3C4D5E6F"
    let parsed = QuarantineParser.parse(raw)
    try check(parsed != nil)
    try check(parsed?.flags == "00c3")
    try check(parsed?.isUserApproved == true)
    try check(parsed?.agentName == "Google Chrome")
    try check(parsed?.eventUUID == "8A5E1B24-0934-41E7-B8C0-1A2B3C4D5E6F")
    try check(parsed?.timestamp == Date(timeIntervalSince1970: 0x65c0a81f))

    let escaped = QuarantineParser.parse("0081;66100000;Brave\\x20Browser;")
    try check(escaped?.agentName == "Brave Browser")
    try check(escaped?.eventUUID == nil)
    try check(escaped?.isUserApproved == false)

    let bundleId = QuarantineParser.parse("0083;66100000;com.apple.Safari;ABC-123")
    try check(bundleId?.agentName == "Safari")
    let shortcutsId = QuarantineParser.parse("0083;66100000;com.apple.shortcuts.mac;DEF-456")
    try check(shortcutsId?.agentName == "Shortcuts")

    try check(QuarantineParser.parse("") == nil)
    try check(QuarantineParser.parse("invalid_without_semicolon") == nil)
    try check(QuarantineParser.parse("0081;00000005;Safari;")?.timestamp == nil)
}

func testURLOriginParsing() throws {
    let parsed = URLOriginParser.parse(whereFroms: [
        "https://objects.githubusercontent.com/github-production-release-asset/foo.dmg",
        "https://www.github.com/apple/swift/releases/tag/6.0"
    ])
    try check(parsed.sourceURL == "https://objects.githubusercontent.com/github-production-release-asset/foo.dmg")
    try check(parsed.referrerURL == "https://www.github.com/apple/swift/releases/tag/6.0")
    try check(parsed.sourceDomain == "github.com")
    try check(parsed.downloadDomain == "objects.githubusercontent.com")

    let empty = URLOriginParser.parse(whereFroms: ["", "   "])
    try check(empty.sourceURL == nil && empty.sourceDomain == nil)
}

func testMetadataExtractionAndSymlinks() throws {
    let dir = try TestFixtures.makeTempDirectory(prefix: "TraceExtract")
    defer { try? FileManager.default.removeItem(at: dir) }

    let dlDate = Date(timeIntervalSince1970: 1_730_000_000)
    let verifiedURL = try TestFixtures.createFile(
        in: dir,
        name: "swift-release-notes.pdf",
        content: Data("PDF binary content 1234567890".utf8),
        whereFroms: [
            "https://cdn.example.org/files/swift-release-notes.pdf",
            "https://docs.example.org/releases"
        ],
        quarantine: "0083;671e0000;Safari;11111111-2222-3333-4444-555555555555",
        downloadedDate: dlDate
    )

    let snap = MetadataExtractor.extract(atPath: verifiedURL.path)
    try check(snap.readError == nil)
    try check(snap.filename == "swift-release-notes.pdf")
    try check(snap.fileExtension == "pdf")
    try check(snap.kindCategory == .document)
    try check(snap.originStatus == .verified)
    try check(snap.urlOrigin.sourceDomain == "docs.example.org")
    try check(snap.urlOrigin.downloadDomain == "cdn.example.org")
    try check(snap.quarantine?.agentName == "Safari")
    try check(snap.quarantine?.eventUUID == "11111111-2222-3333-4444-555555555555")
    try check(snap.downloadedDate != nil)
    try check(snap.inode != nil)
    try check(snap.partialHash != nil)

    // Unknown origin (never fabricated)
    let plainURL = try TestFixtures.createFile(in: dir, name: "local-notes.txt")
    let plainSnap = MetadataExtractor.extract(atPath: plainURL.path)
    try check(plainSnap.originStatus == .unknown)
    try check(plainSnap.urlOrigin.sourceURL == nil)
    try check(plainSnap.quarantine == nil)

    // Quarantine only
    let qOnlyURL = try TestFixtures.createFile(in: dir, name: "attachment.zip", quarantine: "0081;671e0000;Slack;")
    let qOnlySnap = MetadataExtractor.extract(atPath: qOnlyURL.path)
    try check(qOnlySnap.originStatus == .quarantineOnly)
    try check(qOnlySnap.quarantine?.agentName == "Slack")

    // Symlink (never dereferenced for xattrs)
    let linkURL = dir.appendingPathComponent("link-to-pdf.pdf")
    try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: verifiedURL)
    let linkSnap = MetadataExtractor.extract(atPath: linkURL.path)
    try check(linkSnap.isSymlink == true)
    try check(linkSnap.symlinkTarget == verifiedURL.path)
    try check(linkSnap.originStatus == .unknown)
}

func testSearchQueryParsingAndFTS5Database() async throws {
    let fixedNow = Date(timeIntervalSince1970: 1_760_000_000)
    let q = SearchQuery.parse(#"invoice domain:stripe.com app:"Google Chrome" type:pdf status:missing after:7d"#, now: fixedNow)
    try check(q.freeTextTerms == ["invoice"])
    try check(q.domainFilter == "stripe.com")
    try check(q.appFilter == "Google Chrome")
    try check(q.extensionFilter == "pdf")
    try check(q.presenceFilter == .missing)
    try check(q.dateFrom != nil)
    try check(q.sortOrder == .relevance)

    let db = try TraceDatabase(path: ":memory:")
    let folder = IndexedFolder(path: "/tmp/trace-search-test", displayName: "Downloads")
    try await db.upsertFolder(folder)

    let now = Date()
    let oldDate = Calendar.current.date(byAdding: .day, value: -45, to: now)!

    let rec1 = FileRecord(
        folderId: folder.id,
        currentPath: "/tmp/trace-search-test/quarterly-report.pdf",
        originalPath: "/tmp/trace-search-test/quarterly-report.pdf",
        filename: "quarterly-report.pdf",
        fileExtension: "pdf",
        kindCategory: .document,
        fileSize: 420_000,
        status: .present,
        originStatus: .verified,
        sourceURL: "https://cdn.acme.io/downloads/q4-2026.pdf",
        referrerURL: "https://billing.acme.io/invoices/2026",
        whereFroms: ["https://cdn.acme.io/downloads/q4-2026.pdf", "https://billing.acme.io/invoices/2026"],
        sourceDomain: "billing.acme.io",
        downloadDomain: "cdn.acme.io",
        downloadingApp: "Safari",
        effectiveDate: now
    )

    let rec2 = FileRecord(
        folderId: folder.id,
        currentPath: "/tmp/trace-search-test/SwiftStudio-2.1.dmg",
        originalPath: "/tmp/trace-search-test/SwiftStudio-2.1.dmg",
        filename: "SwiftStudio-2.1.dmg",
        fileExtension: "dmg",
        kindCategory: .diskImage,
        fileSize: 85_000_000,
        status: .missing,
        originStatus: .verified,
        sourceURL: "https://objects.githubusercontent.com/releases/SwiftStudio-2.1.dmg",
        referrerURL: "https://github.com/swiftstudio/app/releases",
        whereFroms: ["https://objects.githubusercontent.com/releases/SwiftStudio-2.1.dmg", "https://github.com/swiftstudio/app/releases"],
        sourceDomain: "github.com",
        downloadDomain: "objects.githubusercontent.com",
        downloadingApp: "Google Chrome",
        effectiveDate: oldDate
    )

    let rec3 = FileRecord(
        folderId: folder.id,
        currentPath: "/tmp/trace-search-test/notes.txt",
        originalPath: "/tmp/trace-search-test/notes.txt",
        filename: "notes.txt",
        fileExtension: "txt",
        kindCategory: .document,
        fileSize: 1200,
        status: .present,
        originStatus: .unknown,
        effectiveDate: now
    )

    try await db.saveBatch(records: [rec1, rec2, rec3], historyEvents: [])

    try check((try await db.search(SearchQuery.parse("github"))).map(\.id) == [rec2.id])
    try check((try await db.search(SearchQuery.parse("invoices"))).map(\.id) == [rec1.id])
    try check((try await db.search(SearchQuery.parse(#"app:"Google Chrome""#))).map(\.id) == [rec2.id])
    try check((try await db.search(SearchQuery.parse("type:pdf"))).map(\.id) == [rec1.id])
    let recent = try await db.search(SearchQuery.parse("date:week"))
    try check(recent.count == 2 && !recent.contains(where: { $0.id == rec2.id }))
    try check((try await db.search(SearchQuery.parse("status:missing"))).map(\.id) == [rec2.id])
    try check((try await db.search(SearchQuery.parse("status:unknown"))).map(\.id) == [rec3.id])

    let stats = try await db.fetchStats()
    try check(stats.totalFiles == 3 && stats.missingFiles == 1 && stats.unknownOriginFiles == 1)

    try await db.deleteIndex(removeFolders: false)
    try check((try await db.fetchStats()).totalFiles == 0)
    try check((try await db.fetchFolders()).count == 1)

    try await db.deleteIndex(removeFolders: true)
    try check((try await db.fetchFolders()).isEmpty)
}

func testRenameAndMoveReconciliation() async throws {
    let dir = try TestFixtures.makeTempDirectory(prefix: "TraceMove")
    defer { try? FileManager.default.removeItem(at: dir) }

    let db = try TraceDatabase(path: ":memory:")
    let service = IndexingService(database: db)

    let originalURL = try TestFixtures.createFile(
        in: dir,
        name: "download-1.pdf",
        content: Data("Important research paper content".utf8),
        whereFroms: ["https://arxiv.org/pdf/2601.12345.pdf", "https://arxiv.org/abs/2601.12345"],
        quarantine: "0083;67200000;Safari;AAAA-BBBB-CCCC"
    )

    let folder = try await service.addFolder(url: dir)
    let initial = try await db.fetchFiles(inFolder: folder.id)
    try check(initial.count == 1)
    let fileId = initial[0].id

    // Rename
    let renamedURL = dir.appendingPathComponent("attention-paper.pdf")
    try FileManager.default.moveItem(at: originalURL, to: renamedURL)
    let renameReport = await service.scanFolder(id: folder.id)
    try check(renameReport.renamedOrMovedCount == 1 && renameReport.missingCount == 0)

    let afterRename = try await db.fetchFile(id: fileId)
    try check(afterRename?.filename == "attention-paper.pdf")
    try check(afterRename?.originalPath == originalURL.standardizedFileURL.path)
    try check(afterRename?.sourceDomain == "arxiv.org")

    // Move to subfolder
    let subdir = dir.appendingPathComponent("ReadingList", isDirectory: true)
    try FileManager.default.createDirectory(at: subdir, withIntermediateDirectories: true)
    let movedURL = subdir.appendingPathComponent("attention-paper.pdf")
    try FileManager.default.moveItem(at: renamedURL, to: movedURL)
    let moveReport = await service.scanFolder(id: folder.id)
    try check(moveReport.renamedOrMovedCount == 1)

    let afterMove = try await db.fetchFile(id: fileId)
    try check(afterMove?.currentPath == movedURL.standardizedFileURL.path)
    try check(afterMove?.originalPath == originalURL.standardizedFileURL.path)

    let history = try await db.fetchHistory(forFileId: fileId)
    let types = Set(history.map(\.eventType))
    try check(types.contains(.indexed) && types.contains(.renamed) && types.contains(.moved))

    // Verify status:moved filter and movedFiles stat
    let movedSearch = try await db.search(SearchQuery.parse("status:moved"))
    try check(movedSearch.map(\.id) == [fileId])
    let stats = try await db.fetchStats()
    try check(stats.movedFiles == 1)

    await service.stopAll()
}

func testAtomicReplacementAndNoConflation() async throws {
    let dir = try TestFixtures.makeTempDirectory(prefix: "TraceAtomic")
    defer { try? FileManager.default.removeItem(at: dir) }

    let db = try TraceDatabase(path: ":memory:")
    let service = IndexingService(database: db)

    let fileURL = try TestFixtures.createFile(
        in: dir,
        name: "spec.md",
        content: Data("# Version 1 specification".utf8),
        whereFroms: ["https://docs.swift.org/spec.md"],
        quarantine: "0083;67200000;Arc;DOC-UUID-1"
    )
    // Mark file with UF_TRACKED so APFS assigns a persistent ATTR_CMN_DOCUMENT_ID (just like NSDocument/Preview/TextEdit)
    _ = chflags(fileURL.path, UInt32(UF_TRACKED))

    let folder = try await service.addFolder(url: dir)
    let before = try await db.fetchFiles(inFolder: folder.id).first!
    try check(before.documentId != nil, "Expected APFS Document ID on UF_TRACKED file")

    // Real macOS APFS atomic replacement via replaceItemAt (place staging file outside watched dir so it's purely testing atomic replace)
    let stagingDir = try TestFixtures.makeTempDirectory(prefix: "TraceStaging")
    defer { try? FileManager.default.removeItem(at: stagingDir) }
    let stagingURL = stagingDir.appendingPathComponent("spec.md.tmp")
    try Data("# Version 2 edited locally without xattrs".utf8).write(to: stagingURL)
    _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: stagingURL)

    let report = await service.scanFolder(id: folder.id)
    let afterFiles = try await db.fetchFiles(inFolder: folder.id)
    try check(report.atomicReplaceCount == 1, "Expected atomicReplaceCount == 1, got \(report.atomicReplaceCount)")
    try check(afterFiles.count == 1)
    try check(afterFiles[0].id == before.id)
    try check(afterFiles[0].sourceDomain == "docs.swift.org")
    try check(afterFiles[0].identityConfidence == .atomicReplace)

    // Now test a standard (non-UF_TRACKED) downloaded file deleted and replaced at the same filename
    // by a completely unrelated file -> MUST NOT silently conflate into the old record!
    let plainDownload = try TestFixtures.createFile(
        in: dir,
        name: "invoice.pdf",
        content: Data("Original invoice from stripe".utf8),
        whereFroms: ["https://dashboard.stripe.com/invoices/123"],
        quarantine: "0083;67200000;Safari;STRIPE-INV-1"
    )
    _ = await service.scanFolder(id: folder.id)
    let invoiceBefore = (try await db.fetchFiles(inFolder: folder.id)).first(where: { $0.filename == "invoice.pdf" })!

    try FileManager.default.removeItem(at: plainDownload)
    _ = await service.scanFolder(id: folder.id)

    _ = try TestFixtures.createFile(in: dir, name: "invoice.pdf", content: Data("Completely unrelated new file".utf8))
    _ = await service.scanFolder(id: folder.id)

    let invoiceRecords = (try await db.fetchFiles(inFolder: folder.id)).filter { $0.filename == "invoice.pdf" }
    try check(invoiceRecords.count == 2, "Expected 2 distinct invoice.pdf records (never conflated), got \(invoiceRecords.count)")
    let missingOld = invoiceRecords.first(where: { $0.id == invoiceBefore.id })
    let newDistinct = invoiceRecords.first(where: { $0.id != invoiceBefore.id })
    try check(missingOld?.status == .missing && missingOld?.sourceDomain == "dashboard.stripe.com")
    try check(newDistinct?.status == .present && newDistinct?.originStatus == .unknown)

    await service.stopAll()
}

func testUncertainIdentityConfirmAndDismiss() async throws {
    let dir = try TestFixtures.makeTempDirectory(prefix: "TraceUncertain")
    defer { try? FileManager.default.removeItem(at: dir) }

    let db = try TraceDatabase(path: ":memory:")
    let service = IndexingService(database: db)

    let payload = Data(repeating: 0xAB, count: 4096)
    let originalURL = try TestFixtures.createFile(
        in: dir,
        name: "installer.pkg",
        content: payload,
        whereFroms: ["https://releases.example.com/installer.pkg"],
        quarantine: "0083;67200000;Firefox;Q-UNIQ-999"
    )

    let folder = try await service.addFolder(url: dir)
    let originalRec = try await db.fetchFiles(inFolder: folder.id).first!

    // Delete original and place stripped copy (different inode, no xattrs, same content hash + size)
    try FileManager.default.removeItem(at: originalURL)
    let copiedURL = try TestFixtures.createFile(in: dir, name: "installer-copy.pkg", content: payload)

    let report = await service.scanFolder(id: folder.id)
    try check(report.missingCount == 1 && report.uncertainCount == 1)

    let files = try await db.fetchFiles(inFolder: folder.id)
    let uncertainRec = files.first(where: { $0.currentPath == copiedURL.standardizedFileURL.path })
    try check(uncertainRec?.originStatus == .uncertain)
    try check(uncertainRec?.identityConfidence == .uncertain)
    try check(uncertainRec?.uncertainCandidateId == originalRec.id)
    try check(uncertainRec?.sourceURL == nil, "Must never fabricate provenance onto uncertain record before confirmation")

    // Confirm identity match
    try await db.confirmUncertainMatch(fileId: uncertainRec!.id)
    let confirmed = try await db.fetchFile(id: uncertainRec!.id)
    try check(confirmed?.originStatus == .verified)
    try check(confirmed?.sourceDomain == "releases.example.com")
    try check(confirmed?.downloadingApp == "Firefox")
    try check(try await db.fetchFile(id: originalRec.id) == nil)

    await service.stopAll()
}

func testPermissionsExclusionsAndDuplicates() async throws {
    let dir = try TestFixtures.makeTempDirectory(prefix: "TracePerms")
    defer {
        _ = chmod(dir.path, 0o755)
        try? FileManager.default.removeItem(at: dir)
    }

    let db = try TraceDatabase(path: ":memory:")
    let service = IndexingService(database: db)

    _ = try TestFixtures.createFile(in: dir, name: "a/report.pdf", content: Data("report A".utf8))
    _ = try TestFixtures.createFile(in: dir, name: "b/report.pdf", content: Data("report B".utf8))
    _ = try TestFixtures.createFile(in: dir, name: "inprogress.crdownload", content: Data("partial".utf8))
    _ = try TestFixtures.createFile(in: dir, name: "node_modules/pkg/index.js", content: Data("js".utf8))

    // Symlink cycle must not cause infinite loop
    let loopLink = dir.appendingPathComponent("a/loop-to-root")
    try FileManager.default.createSymbolicLink(at: loopLink, withDestinationURL: dir)

    let folder = try await service.addFolder(url: dir)
    let indexed = try await db.fetchFiles(inFolder: folder.id)
    // 2 report.pdfs + 1 symlink record (loopLink itself, without recursing!)
    try check(indexed.count == 3, "Expected 3 indexed items (2 files + 1 symlink), got \(indexed.count)")
    try check(indexed.filter { $0.filename == "report.pdf" }.count == 2)
    try check(indexed.filter { $0.isSymlink }.count == 1)

    // Revoke permission -> clean error, no crash, records preserved
    try check(chmod(dir.path, 0o000) == 0)
    let deniedReport = await service.scanFolder(id: folder.id)
    try check(deniedReport.errorMessage != nil, "Expected permission error message")
    try check((try await db.fetchFolder(id: folder.id))?.lastError != nil)
    try check((try await db.fetchFiles(inFolder: folder.id)).count == 3)

    // Restore permission -> clean recovery
    try check(chmod(dir.path, 0o755) == 0)
    let recovered = await service.scanFolder(id: folder.id)
    try check(recovered.errorMessage == nil)
    try check((try await db.fetchFolder(id: folder.id))?.lastError == nil)

    await service.stopAll()
}

func testLiveFSEventsReconciliation() async throws {
    let dir = try TestFixtures.makeTempDirectory(prefix: "TraceFSEvents")
    defer { try? FileManager.default.removeItem(at: dir) }

    let db = try TraceDatabase(path: ":memory:")
    let service = IndexingService(database: db)
    let folder = try await service.addFolder(url: dir)

    try await Task.sleep(nanoseconds: 450_000_000)

    let created = try TestFixtures.createFile(
        in: dir,
        name: "live-download.zip",
        content: Data("live zip payload".utf8),
        whereFroms: ["https://downloads.apple.com/live-download.zip"],
        quarantine: "0083;67200000;Safari;LIVE-UUID-1"
    )

    var found: FileRecord?
    for _ in 0..<35 {
        try await Task.sleep(nanoseconds: 100_000_000)
        if let f = (try await db.fetchFiles(inFolder: folder.id)).first(where: { $0.filename == "live-download.zip" }) {
            found = f
            break
        }
    }
    try check(found != nil, "FSEvents did not pick up created file in time")
    try check(found?.sourceDomain == "downloads.apple.com")

    let renamed = dir.appendingPathComponent("live-renamed.zip")
    try FileManager.default.moveItem(at: created, to: renamed)

    var renamedRec: FileRecord?
    for _ in 0..<35 {
        try await Task.sleep(nanoseconds: 100_000_000)
        if let f = try await db.fetchFile(id: found!.id), f.filename == "live-renamed.zip" {
            renamedRec = f
            break
        }
    }
    try check(renamedRec != nil, "FSEvents did not reconcile live rename in time")
    try check(renamedRec?.sourceDomain == "downloads.apple.com")

    await service.stopAll()
}

func testPerformanceBenchmark1000Files() async throws {
    let dir = try TestFixtures.makeTempDirectory(prefix: "TraceBench")
    let dbFile = dir.appendingPathComponent("bench.sqlite").path
    defer { try? FileManager.default.removeItem(at: dir) }

    let domains = ["github.com", "apple.com", "arxiv.org", "stripe.com", "figma.com", "notion.so", "linear.app", "cloudflare.com"]
    let apps = ["Safari", "Google Chrome", "Arc", "Firefox", "Slack"]
    let exts = ["pdf", "zip", "dmg", "png", "csv", "json", "swift"] // 7 (coprime with 8 domains & 5 apps)

    let corpusDir = dir.appendingPathComponent("Corpus", isDirectory: true)
    try FileManager.default.createDirectory(at: corpusDir, withIntermediateDirectories: true)
    let payload = Data(repeating: 0x42, count: 2048)

    for i in 0..<1000 {
        let sub = corpusDir.appendingPathComponent("batch-\(i % 10)", isDirectory: true)
        let dom = domains[i % domains.count]
        let app = apps[i % apps.count]
        let ext = exts[i % exts.count]
        let name = "download-\(String(format: "%04d", i))-\(dom.replacingOccurrences(of: ".", with: "-")).\(ext)"
        let hasOrigin = (i % 10 != 0)
        _ = try TestFixtures.createFile(
            in: sub,
            name: name,
            content: payload,
            whereFroms: hasOrigin ? ["https://cdn.\(dom)/assets/\(name)", "https://\(dom)/releases/\(i)"] : nil,
            quarantine: hasOrigin ? "0083;67200000;\(app);BENCH-\(i)" : nil
        )
    }

    let db = try TraceDatabase(path: dbFile)
    let service = IndexingService(database: db)

    let rssBefore = TestFixtures.residentMemoryMB()
    let folder = try await service.addFolder(url: corpusDir)

    // Fresh cold index measurement
    try await db.deleteIndex(removeFolders: false)
    let coldStart = CFAbsoluteTimeGetCurrent()
    let coldReport = await service.scanFolder(id: folder.id)
    let coldDuration = CFAbsoluteTimeGetCurrent() - coldStart
    let rssAfterCold = TestFixtures.residentMemoryMB()

    // Warm no-change reconciliation measurement
    let warmStart = CFAbsoluteTimeGetCurrent()
    let warmReport = await service.scanFolder(id: folder.id)
    let warmDuration = CFAbsoluteTimeGetCurrent() - warmStart

    // FTS5 latency across 20 queries
    let queries = [
        "github", "arxiv", "download-0512", "domain:stripe.com", "app:Safari",
        #"app:"Google Chrome" type:pdf"#, "type:dmg", "status:unknown",
        "figma", "cloudflare", "releases", "linear", "notion", "apple",
        "domain:github.com type:zip", "app:Arc", "batch-3", "0999", "assets", "status:verified"
    ]
    var latenciesMs: [Double] = []
    for raw in queries {
        let t0 = CFAbsoluteTimeGetCurrent()
        let res = try await db.search(SearchQuery.parse(raw))
        latenciesMs.append((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
        try check(!res.isEmpty, "Empty result for benchmark query: \(raw)")
    }
    latenciesMs.sort()
    let p50Ms = latenciesMs[latenciesMs.count / 2]
    let p95Ms = latenciesMs[Int(Double(latenciesMs.count - 1) * 0.95)]
    let maxMs = latenciesMs.last ?? 0
    let stats = try await db.fetchStats()

    let throughput = Double(coldReport.discoveredFileCount) / max(0.001, coldDuration)
    print("""
      [BENCHMARK — 1,000 REAL FILES ON DISK]
        Cold full index:      \(String(format: "%.3f s", coldDuration)) (\(String(format: "%.0f files/sec", throughput)))
        Warm reconcile:       \(String(format: "%.3f s", warmDuration)) (unchanged delta updates: \(warmReport.updatedCount))
        FTS5 query latency:   p50=\(String(format: "%.2f ms", p50Ms)), p95=\(String(format: "%.2f ms", p95Ms)), max=\(String(format: "%.2f ms", maxMs))
        SQLite DB size:       \(ByteCountFormatter.string(fromByteCount: stats.databaseBytes, countStyle: .file))
        Process RSS:          before=\(String(format: "%.1f MB", rssBefore)), after=\(String(format: "%.1f MB", rssAfterCold))
    """)

    try check(coldReport.discoveredFileCount == 1000)
    try check(stats.totalFiles == 1000)
    try check(stats.verifiedOriginFiles == 900)
    try check(stats.unknownOriginFiles == 100)
    try check(p50Ms < 50.0, "Expected sub-50ms FTS5 median latency, got \(p50Ms) ms")

    await service.stopAll()
}

func testProvenanceExporterCSVJSONAndSummary() throws {
    let rec = FileRecord(
        folderId: "f1",
        currentPath: "/Users/test/Downloads/Q4, \"Final\" Report.pdf",
        originalPath: "/Users/test/Downloads/download.pdf",
        filename: "Q4, \"Final\" Report.pdf",
        fileExtension: "pdf",
        kindCategory: .document,
        fileSize: 204_800,
        status: .present,
        originStatus: .verified,
        sourceURL: "https://cdn.example.com/report.pdf",
        referrerURL: "https://example.com/reports/q4",
        whereFroms: ["https://cdn.example.com/report.pdf", "https://example.com/reports/q4"],
        sourceDomain: "example.com",
        downloadDomain: "cdn.example.com",
        downloadingApp: "Safari"
    )

    let csvData = ProvenanceExporter.exportCSV(records: [rec])
    let csv = String(data: csvData, encoding: .utf8) ?? ""
    try check(csv.contains("\"Q4, \"\"Final\"\" Report.pdf\""), "CSV must properly escape commas and quotes")
    try check(csv.contains("https://example.com/reports/q4"))

    let jsonData = try ProvenanceExporter.exportJSON(records: [rec])
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode([FileRecord].self, from: jsonData)
    try check(decoded.count == 1 && decoded[0].filename == rec.filename && decoded[0].sourceDomain == "example.com")

    let summary = ProvenanceExporter.provenanceSummary(for: rec)
    try check(summary.contains("File: Q4, \"Final\" Report.pdf"))
    try check(summary.contains("Website: example.com"))
    try check(summary.contains("Original Path: /Users/test/Downloads/download.pdf"))
}

func testFinderTagsCommentsAndSavedSearches() async throws {
    let dir = try TestFixtures.makeTempDirectory(prefix: "TraceTags")
    defer { try? FileManager.default.removeItem(at: dir) }

    let fileURL = try TestFixtures.createFile(
        in: dir,
        name: "design-brief.pdf",
        content: Data("brief contents".utf8),
        whereFroms: ["https://figma.com/file/abc/brief.pdf"],
        quarantine: "0083;67200000;Safari;TAG-UUID-1"
    )

    // Write real macOS Finder tags & Finder comment xattrs
    let tagsPlist = try PropertyListSerialization.data(fromPropertyList: ["Design", "Urgent"], format: .binary, options: 0)
    _ = tagsPlist.withUnsafeBytes { ptr in
        setxattr(fileURL.path, "com.apple.metadata:_kMDItemUserTags", ptr.baseAddress, tagsPlist.count, 0, 0)
    }
    let commentPlist = try PropertyListSerialization.data(fromPropertyList: "Approved for Q1 launch", format: .binary, options: 0)
    _ = commentPlist.withUnsafeBytes { ptr in
        setxattr(fileURL.path, "com.apple.metadata:kMDItemFinderComment", ptr.baseAddress, commentPlist.count, 0, 0)
    }

    let db = try TraceDatabase(path: ":memory:")
    let service = IndexingService(database: db)
    _ = try await service.addFolder(url: dir)

    // Search by tag filter and comment FTS5 text
    let byTag = try await db.search(SearchQuery.parse("tag:Design"))
    try check(byTag.count == 1 && byTag[0].finderTags.contains("Design"), "Expected tag:Design match")
    try check(byTag[0].finderComment == "Approved for Q1 launch")

    let byComment = try await db.search(SearchQuery.parse("Approved"))
    try check(byComment.count == 1 && byComment[0].filename == "design-brief.pdf")

    // Saved smart search CRUD
    let saved = SavedSearch(name: "Design PDFs", queryText: "tag:Design", kindFilterRaw: FileKindCategory.document.rawValue)
    try await db.upsertSavedSearch(saved)
    let allSaved = try await db.fetchSavedSearches()
    try check(allSaved.count == 1 && allSaved[0].name == "Design PDFs")
    try await db.removeSavedSearch(id: saved.id)
    try check((try await db.fetchSavedSearches()).isEmpty)

    await service.stopAll()
}

func testArchiveLineageAndDuplicateDetection() async throws {
    let dir = try TestFixtures.makeTempDirectory(prefix: "TraceLineageDup")
    defer { try? FileManager.default.removeItem(at: dir) }

    let sharedQUUID = "ARCHIVE-EVENT-UUID-777"
    _ = try TestFixtures.createFile(
        in: dir,
        name: "release-v2.zip",
        content: Data(repeating: 0x11, count: 2048),
        whereFroms: ["https://github.com/org/repo/releases/download/v2/release-v2.zip", "https://github.com/org/repo/releases"],
        quarantine: "0083;67200000;Safari;\(sharedQUUID)"
    )
    // Extracted child inherits macOS quarantine UUID without kMDItemWhereFroms
    _ = try TestFixtures.createFile(
        in: dir,
        name: "unpacked/manual.pdf",
        content: Data(repeating: 0x22, count: 1024),
        quarantine: "0083;67200000;Safari;\(sharedQUUID)"
    )

    // Duplicate downloads: two identical copies (same content fingerprint & size)
    let dupPayload = Data(repeating: 0x55, count: 8192)
    _ = try TestFixtures.createFile(in: dir, name: "invoice.pdf", content: dupPayload)
    _ = try TestFixtures.createFile(in: dir, name: "invoice (1).pdf", content: dupPayload)

    let db = try TraceDatabase(path: ":memory:")
    let service = IndexingService(database: db)
    let folder = try await service.addFolder(url: dir)

    let files = try await db.fetchFiles(inFolder: folder.id)
    let archive = files.first(where: { $0.filename == "release-v2.zip" })!
    let extracted = files.first(where: { $0.filename == "manual.pdf" })!

    // Extracted child stays honestly .quarantineOnly, yet links cleanly to parent archive
    try check(extracted.originStatus == .quarantineOnly)
    let linkedArchive = try await db.fetchArchiveOriginLink(for: extracted)
    try check(linkedArchive?.id == archive.id, "Expected archive origin link to release-v2.zip")
    let children = try await db.fetchExtractedChildren(forArchive: archive)
    try check(children.map(\.id) == [extracted.id])

    // Duplicate detection finds invoice.pdf + invoice (1).pdf with 8192 reclaimable bytes
    let dupGroups = try await db.fetchDuplicateGroups()
    try check(dupGroups.count == 1)
    try check(dupGroups[0].matchKind == .sameFingerprint)
    try check(dupGroups[0].records.count == 2)
    try check(dupGroups[0].reclaimableBytes == 8192)

    await service.stopAll()
}

func testSchemaV1ToV2Migration() async throws {
    let dir = try TestFixtures.makeTempDirectory(prefix: "TraceMigrate")
    defer { try? FileManager.default.removeItem(at: dir) }
    let dbPath = dir.appendingPathComponent("legacy.sqlite").path

    // Construct an exact v1 schema database with 1 tracked record
    do {
        let conn = try SQLiteConnection(path: dbPath)
        try conn.execute("""
        CREATE TABLE schema_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        INSERT INTO schema_meta VALUES ('schema_version', '1');
        CREATE TABLE indexed_folders (
            id TEXT PRIMARY KEY, path TEXT NOT NULL UNIQUE, display_name TEXT NOT NULL,
            bookmark_data BLOB, volume_uuid TEXT, is_enabled INTEGER NOT NULL DEFAULT 1,
            last_event_id INTEGER NOT NULL DEFAULT 0, last_scan_at REAL, last_error TEXT, created_at REAL NOT NULL
        );
        CREATE TABLE exclusion_rules (id TEXT PRIMARY KEY, pattern TEXT NOT NULL UNIQUE, kind TEXT NOT NULL, created_at REAL NOT NULL);
        CREATE TABLE files (
            id TEXT PRIMARY KEY, folder_id TEXT NOT NULL, current_path TEXT NOT NULL, original_path TEXT NOT NULL,
            filename TEXT NOT NULL, file_extension TEXT NOT NULL DEFAULT '', uti TEXT, kind_category TEXT NOT NULL DEFAULT 'other',
            file_size INTEGER NOT NULL DEFAULT 0, is_symlink INTEGER NOT NULL DEFAULT 0, symlink_target TEXT,
            volume_uuid TEXT, inode INTEGER, document_id INTEGER, partial_hash TEXT,
            status TEXT NOT NULL, origin_status TEXT NOT NULL, identity_confidence TEXT NOT NULL DEFAULT 'exact',
            uncertain_candidate_id TEXT, uncertain_reason TEXT,
            source_url TEXT, referrer_url TEXT, where_froms_json TEXT NOT NULL DEFAULT '[]',
            source_domain TEXT, download_domain TEXT, downloading_app TEXT,
            quarantine_uuid TEXT, quarantine_flags TEXT, quarantine_date REAL,
            downloaded_date REAL, added_date REAL, created_date REAL, modified_date REAL,
            effective_date REAL NOT NULL, first_indexed_at REAL NOT NULL, last_seen_at REAL NOT NULL, last_error TEXT
        );
        CREATE TABLE file_history (id INTEGER PRIMARY KEY AUTOINCREMENT, file_id TEXT NOT NULL, event_type TEXT NOT NULL, old_path TEXT, new_path TEXT, detail TEXT, occurred_at REAL NOT NULL);
        CREATE VIRTUAL TABLE files_fts USING fts5(file_id UNINDEXED, filename, source_domain, download_domain, source_url, referrer_url, downloading_app, file_extension, kind_category, current_path, original_path);
        INSERT INTO indexed_folders VALUES ('f1', '/tmp/legacy', 'Downloads', NULL, NULL, 1, 0, NULL, NULL, 1700000000);
        INSERT INTO files(id, folder_id, current_path, original_path, filename, file_extension, kind_category, file_size, status, origin_status, source_domain, effective_date, first_indexed_at, last_seen_at)
        VALUES ('rec1', 'f1', '/tmp/legacy/old.pdf', '/tmp/legacy/old.pdf', 'old.pdf', 'pdf', 'document', 500, 'present', 'verified', 'example.com', 1700000000, 1700000000, 1700000000);
        """)
        conn.close()
    }

    // Reopen with TraceDatabase -> triggers v1 -> v2 migration seamlessly
    let migrated = try TraceDatabase(path: dbPath)
    let results = try await migrated.search(SearchQuery.parse("example"))
    try check(results.count == 1 && results[0].id == "rec1" && results[0].filename == "old.pdf")
    try check((try await migrated.fetchSavedSearches()).isEmpty)
}

func testInsightsAggregation() async throws {
    let db = try TraceDatabase(path: ":memory:")
    let folder = IndexedFolder(path: "/tmp/insights-test", displayName: "Downloads")
    try await db.upsertFolder(folder)

    let now = Date()
    let r1 = FileRecord(
        folderId: folder.id,
        currentPath: "/tmp/insights-test/a.dmg",
        originalPath: "/tmp/insights-test/a.dmg",
        filename: "a.dmg",
        fileExtension: "dmg",
        kindCategory: .diskImage,
        fileSize: 10_000_000,
        status: .present,
        originStatus: .verified,
        sourceDomain: "github.com",
        downloadingApp: "Safari",
        effectiveDate: now
    )
    let r2 = FileRecord(
        folderId: folder.id,
        currentPath: "/tmp/insights-test/b.pdf",
        originalPath: "/tmp/insights-test/b.pdf",
        filename: "b.pdf",
        fileExtension: "pdf",
        kindCategory: .document,
        fileSize: 2_000_000,
        status: .present,
        originStatus: .verified,
        sourceDomain: "arxiv.org",
        downloadingApp: "Safari",
        effectiveDate: now
    )
    try await db.saveBatch(records: [r1, r2], historyEvents: [])

    let insights = try await db.fetchInsightsSnapshot()
    try check(insights.presentBytes == 12_000_000)
    try check(insights.topDomainsBySize.first?.domain == "github.com")
    try check(insights.topAppsBySize.first?.appName == "Safari" && insights.topAppsBySize.first?.fileCount == 2)
    try check(!insights.monthlyActivity.isEmpty)
}

// MARK: - Main Entry Point

@main
struct TraceTestMain {
    static func main() async {
        let tests: [(String, () async throws -> Void)] = [
            ("QuarantineParser", { try testQuarantineParsing() }),
            ("URLOriginParser", { try testURLOriginParsing() }),
            ("MetadataExtractor & Symlinks", { try testMetadataExtractionAndSymlinks() }),
            ("SearchQuery & SQLite FTS5 Database", testSearchQueryParsingAndFTS5Database),
            ("Rename & Move Reconciliation", testRenameAndMoveReconciliation),
            ("Atomic Replacement & No Silent Conflation", testAtomicReplacementAndNoConflation),
            ("Uncertain Identity Confirm & Dismiss", testUncertainIdentityConfirmAndDismiss),
            ("Permissions, Exclusions, Symlink Cycle & Duplicates", testPermissionsExclusionsAndDuplicates),
            ("Live FSEvents Monitoring & Reconciliation", testLiveFSEventsReconciliation),
            ("Provenance Exporter (CSV, JSON, Summary)", { try testProvenanceExporterCSVJSONAndSummary() }),
            ("Finder Tags, Comments & Saved Smart Searches", testFinderTagsCommentsAndSavedSearches),
            ("Archive Lineage & Duplicate Detection", testArchiveLineageAndDuplicateDetection),
            ("Non-Destructive Schema v1 -> v2 Migration", testSchemaV1ToV2Migration),
            ("Local Insights Aggregation", testInsightsAggregation),
            ("Performance Benchmark (1,000 Real Files)", testPerformanceBenchmark1000Files)
        ]

        var passed = 0
        var failed = 0
        print("Running Trace Test Suite (\(tests.count) suites)...")
        for (name, fn) in tests {
            let t0 = CFAbsoluteTimeGetCurrent()
            do {
                try await fn()
                let dt = CFAbsoluteTimeGetCurrent() - t0
                print("  PASS  \(name) (\(String(format: "%.2fs", dt)))")
                passed += 1
            } catch {
                print("  FAIL  \(name): \(error)")
                failed += 1
            }
        }

        print("\nSummary: \(passed) passed, \(failed) failed.")
        if failed > 0 {
            exit(1)
        }
    }
}
