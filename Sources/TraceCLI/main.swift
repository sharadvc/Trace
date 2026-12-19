import Foundation
import TraceCore

@main
struct TraceCLIMain {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let subcommand = args.first else {
            printUsage()
            exit(0)
        }

        let jsonFlag = args.contains("--json")
        let rest = args.dropFirst().filter { $0 != "--json" }

        do {
            switch subcommand {
            case "inspect":
                guard let target = rest.first else {
                    fputs("Usage: trace-cli inspect <file-path> [--json]\n", stderr)
                    exit(2)
                }
                try await runInspect(path: target, json: jsonFlag)

            case "search":
                var limit = 25
                var queryParts: [String] = []
                var idx = 0
                let restArr = Array(rest)
                while idx < restArr.count {
                    if restArr[idx] == "--limit", idx + 1 < restArr.count, let n = Int(restArr[idx + 1]) {
                        limit = max(1, min(500, n))
                        idx += 2
                    } else {
                        queryParts.append(restArr[idx])
                        idx += 1
                    }
                }
                let rawQuery = queryParts.joined(separator: " ")
                try await runSearch(rawQuery: rawQuery, limit: limit, json: jsonFlag)

            case "stats":
                try await runStats(json: jsonFlag)

            case "open":
                guard let target = rest.first else {
                    fputs("Usage: trace-cli open <file-path>\n", stderr)
                    exit(2)
                }
                let absPath = URL(fileURLWithPath: target).standardizedFileURL.path
                var comps = URLComponents()
                comps.scheme = "trace"
                comps.host = "inspect"
                comps.queryItems = [URLQueryItem(name: "path", value: absPath)]
                if let url = comps.url {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                    proc.arguments = [url.absoluteString]
                    try proc.run()
                    proc.waitUntilExit()
                    exit(proc.terminationStatus)
                }

            case "-h", "--help", "help":
                printUsage()

            default:
                fputs("Unknown subcommand: \(subcommand)\n\n", stderr)
                printUsage()
                exit(2)
            }
        } catch {
            fputs("trace-cli error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func runInspect(path: String, json: Bool) async throws {
        let absPath = URL(fileURLWithPath: path).standardizedFileURL.path
        let db = try TraceDatabase()

        if let record = try await db.fetchFile(atCurrentPath: absPath) {
            let history = try await db.fetchHistory(forFileId: record.id)
            if json {
                let data = try ProvenanceExporter.exportJSON(records: [record])
                if let s = String(data: data, encoding: .utf8) { print(s) }
            } else {
                print(ProvenanceExporter.provenanceSummary(for: record, history: history))
            }
            return
        }

        // Fall back to direct read-only extraction for unindexed files
        guard FileManager.default.fileExists(atPath: absPath) else {
            fputs("Not found in Trace index or on disk: \(absPath)\n", stderr)
            exit(1)
        }
        let snap = MetadataExtractor.extract(atPath: absPath)
        let record = FileRecord(
            folderId: "unindexed",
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
            effectiveDate: snap.effectiveDate
        )
        if json {
            let data = try ProvenanceExporter.exportJSON(records: [record])
            if let s = String(data: data, encoding: .utf8) { print(s) }
        } else {
            print("(Live read-only inspection; file is outside indexed folders)")
            print(ProvenanceExporter.provenanceSummary(for: record))
        }
    }

    private static func runSearch(rawQuery: String, limit: Int, json: Bool) async throws {
        let db = try TraceDatabase()
        var query = SearchQuery.parse(rawQuery)
        query.limit = limit
        let results = try await db.search(query)

        if json {
            let data = try ProvenanceExporter.exportJSON(records: results)
            if let s = String(data: data, encoding: .utf8) { print(s) }
            return
        }

        if results.isEmpty {
            print("No matching downloads.")
            return
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withFullDate]
        for r in results {
            let dateStr = iso.string(from: r.effectiveDate)
            let origin = r.displayDomain ?? r.downloadingApp ?? r.originStatus.label
            let size = ByteCountFormatter.string(fromByteCount: r.fileSize, countStyle: .file)
            print("\(dateStr)  \(origin.padding(toLength: 24, withPad: " ", startingAt: 0))  \(size.padding(toLength: 9, withPad: " ", startingAt: 0))  \(r.filename)")
            if let url = r.reopenableWebpageURL?.absoluteString {
                print("            \(url)")
            }
        }
    }

    private static func runStats(json: Bool) async throws {
        let db = try TraceDatabase()
        let stats = try await db.fetchStats()
        let insights = try await db.fetchInsightsSnapshot()

        if json {
            struct Payload: Encodable {
                let totalFiles: Int
                let presentFiles: Int
                let missingFiles: Int
                let movedFiles: Int
                let verifiedOriginFiles: Int
                let quarantineOnlyFiles: Int
                let unknownOriginFiles: Int
                let domainCount: Int
                let appCount: Int
                let presentBytes: Int64
                let databaseBytes: Int64
            }
            let payload = Payload(
                totalFiles: stats.totalFiles,
                presentFiles: stats.presentFiles,
                missingFiles: stats.missingFiles,
                movedFiles: stats.movedFiles,
                verifiedOriginFiles: stats.verifiedOriginFiles,
                quarantineOnlyFiles: stats.quarantineOnlyFiles,
                unknownOriginFiles: stats.unknownOriginFiles,
                domainCount: stats.domainCount,
                appCount: stats.appCount,
                presentBytes: insights.presentBytes,
                databaseBytes: stats.databaseBytes
            )
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let s = String(data: try enc.encode(payload), encoding: .utf8) { print(s) }
            return
        }

        print("Trace Index Statistics")
        print("  Tracked files:     \(stats.totalFiles) (\(stats.presentFiles) present, \(stats.missingFiles) missing, \(stats.movedFiles) moved)")
        print("  Origins:           \(stats.verifiedOriginFiles) verified URL, \(stats.quarantineOnlyFiles) app-only, \(stats.unknownOriginFiles) unknown")
        print("  Websites & apps:   \(stats.domainCount) domains, \(stats.appCount) downloading apps")
        print("  Present size:      \(ByteCountFormatter.string(fromByteCount: insights.presentBytes, countStyle: .file))")
        print("  Database size:     \(ByteCountFormatter.string(fromByteCount: stats.databaseBytes, countStyle: .file))")
        print("  Database path:     \(db.databasePath)")
    }

    private static func printUsage() {
        print("""
        trace-cli - Local download provenance lookup for Trace

        Usage:
          trace-cli inspect <file-path> [--json]
          trace-cli search <query> [--limit N] [--json]
          trace-cli stats [--json]
          trace-cli open <file-path>

        Query examples:
          trace-cli search "domain:github.com type:dmg"
          trace-cli search "app:Brave date:week"
          trace-cli search "status:missing" --json
        """)
    }
}
