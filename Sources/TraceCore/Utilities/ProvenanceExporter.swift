import Foundation

/// Pure local-only provenance exporter (CSV, JSON, and human-readable clipboard audit summaries).
public enum ProvenanceExporter {
    public enum ExportFormat: String, Sendable {
        case csv
        case json
    }

    /// Exports tracked file records to RFC-4180 CSV data.
    public static func exportCSV(records: [FileRecord]) -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var lines: [String] = []
        lines.reserveCapacity(records.count + 1)
        lines.append([
            "filename",
            "status",
            "origin_status",
            "identity_confidence",
            "source_domain",
            "download_domain",
            "referrer_url",
            "source_url",
            "downloading_app",
            "kind",
            "extension",
            "size_bytes",
            "downloaded_at",
            "quarantined_at",
            "effective_date",
            "current_path",
            "original_path"
        ].joined(separator: ","))

        for r in records {
            let fields: [String] = [
                r.filename,
                r.status.rawValue,
                r.originStatus.rawValue,
                r.identityConfidence.rawValue,
                r.sourceDomain ?? "",
                r.downloadDomain ?? "",
                r.referrerURL ?? "",
                r.sourceURL ?? "",
                r.downloadingApp ?? "",
                r.kindCategory.rawValue,
                r.fileExtension,
                String(r.fileSize),
                r.downloadedDate.map { iso.string(from: $0) } ?? "",
                r.quarantineDate.map { iso.string(from: $0) } ?? "",
                iso.string(from: r.effectiveDate),
                r.currentPath,
                r.originalPath
            ]
            lines.append(fields.map(escapeCSVField).joined(separator: ","))
        }

        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    /// Exports tracked file records to pretty-printed ISO-8601 JSON data.
    public static func exportJSON(records: [FileRecord]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(records)
    }

    /// Generates a crisp, factual plain-text / Markdown provenance summary for clipboard sharing or notes.
    public static func provenanceSummary(for record: FileRecord, history: [FileHistoryEvent] = []) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var lines: [String] = []
        lines.append("File: \(record.filename)")
        lines.append("Status: \(record.status.label) · \(record.originStatus.label)")
        if let domain = record.displayDomain {
            lines.append("Website: \(domain)")
        }
        if let app = record.downloadingApp {
            lines.append("Downloaded By: \(app)")
        }
        if let ref = record.referrerURL, !ref.isEmpty {
            lines.append("Original Webpage: \(ref)")
        }
        if let src = record.sourceURL, !src.isEmpty, src != record.referrerURL {
            lines.append("Direct Download URL: \(src)")
        }
        lines.append("\(record.effectiveDateSourceLabel): \(iso.string(from: record.effectiveDate))")
        lines.append("Size: \(ByteCountFormatter.string(fromByteCount: record.fileSize, countStyle: .file))")
        lines.append("Current Path: \(record.currentPath)")
        if record.hasMovedOrRenamed {
            lines.append("Original Path: \(record.originalPath)")
        }
        if !history.isEmpty {
            lines.append("History:")
            for ev in history.prefix(8) {
                var entry = "  - [\(iso.string(from: ev.occurredAt))] \(ev.eventType.label)"
                if let detail = ev.detail, !detail.isEmpty {
                    entry += " — \(detail)"
                }
                lines.append(entry)
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func escapeCSVField(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r") {
            return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return raw
    }
}
