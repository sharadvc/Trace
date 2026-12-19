import Foundation

/// Sort order for search results and timeline browsing.
public enum FileSortOrder: String, Codable, Sendable, CaseIterable {
    case dateDescending = "date_desc"
    case dateAscending = "date_asc"
    case nameAscending = "name_asc"
    case sizeDescending = "size_desc"
    case relevance = "relevance"

    public var label: String {
        switch self {
        case .dateDescending: return "Newest First"
        case .dateAscending: return "Oldest First"
        case .nameAscending: return "Name (A–Z)"
        case .sizeDescending: return "Largest First"
        case .relevance: return "Best Match"
        }
    }
}

/// Structured query parsed from free-text and Spotlight-style search prefixes.
public struct SearchQuery: Equatable, Sendable {
    public var freeTextTerms: [String] = []
    public var domainFilter: String?
    public var appFilter: String?
    public var tagFilter: String?
    public var extensionFilter: String?
    public var kindFilter: FileKindCategory?
    public var folderIdFilter: String?
    public var presenceFilter: FilePresenceStatus?
    public var originFilter: OriginStatus?
    public var movedOnly: Bool = false
    public var dateFrom: Date?
    public var dateTo: Date?
    public var sortOrder: FileSortOrder = .dateDescending
    public var limit: Int = 500
    public var offset: Int = 0

    public init(
        freeTextTerms: [String] = [],
        domainFilter: String? = nil,
        appFilter: String? = nil,
        tagFilter: String? = nil,
        extensionFilter: String? = nil,
        kindFilter: FileKindCategory? = nil,
        folderIdFilter: String? = nil,
        presenceFilter: FilePresenceStatus? = nil,
        originFilter: OriginStatus? = nil,
        movedOnly: Bool = false,
        dateFrom: Date? = nil,
        dateTo: Date? = nil,
        sortOrder: FileSortOrder = .dateDescending,
        limit: Int = 500,
        offset: Int = 0
    ) {
        self.freeTextTerms = freeTextTerms
        self.domainFilter = domainFilter
        self.appFilter = appFilter
        self.tagFilter = tagFilter
        self.extensionFilter = extensionFilter
        self.kindFilter = kindFilter
        self.folderIdFilter = folderIdFilter
        self.presenceFilter = presenceFilter
        self.originFilter = originFilter
        self.movedOnly = movedOnly
        self.dateFrom = dateFrom
        self.dateTo = dateTo
        self.sortOrder = sortOrder
        self.limit = limit
        self.offset = offset
    }

    public var isEmpty: Bool {
        freeTextTerms.isEmpty
            && domainFilter == nil
            && appFilter == nil
            && tagFilter == nil
            && extensionFilter == nil
            && kindFilter == nil
            && folderIdFilter == nil
            && presenceFilter == nil
            && originFilter == nil
            && !movedOnly
            && dateFrom == nil
            && dateTo == nil
    }

    /// Parses a user query string into a structured `SearchQuery`.
    public static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> SearchQuery {
        var query = SearchQuery()
        let tokens = tokenize(raw)

        for token in tokens {
            if let colonIdx = token.firstIndex(of: ":") {
                let key = String(token[..<colonIdx]).lowercased()
                let rawValue = String(token[token.index(after: colonIdx)...])
                let value = rawValue.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                guard !value.isEmpty else { continue }

                switch key {
                case "domain", "site", "host", "from-site":
                    query.domainFilter = value.lowercased()
                case "app", "agent", "browser", "via":
                    query.appFilter = value
                case "tag", "label":
                    query.tagFilter = value
                case "ext":
                    query.extensionFilter = value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                case "type", "kind":
                    if let kind = matchKind(value) {
                        query.kindFilter = kind
                    } else {
                        query.extensionFilter = value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    }
                case "status", "is":
                    applyStatusFilter(value.lowercased(), to: &query)
                case "date", "when":
                    applyDatePreset(value.lowercased(), now: now, calendar: calendar, to: &query)
                case "from", "after", "since":
                    if let d = parseDateExpression(value, now: now, calendar: calendar) {
                        query.dateFrom = d
                    }
                case "to", "before", "until":
                    if let d = parseDateExpression(value, now: now, calendar: calendar, endOfDay: true) {
                        query.dateTo = d
                    }
                default:
                    query.freeTextTerms.append(token)
                }
            } else {
                let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !cleaned.isEmpty {
                    query.freeTextTerms.append(cleaned)
                }
            }
        }

        if !query.freeTextTerms.isEmpty {
            query.sortOrder = .relevance
        }
        return query
    }

    private static func tokenize(_ input: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false

        for ch in input {
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if ch.isWhitespace && !inQuotes {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }

    private static func matchKind(_ raw: String) -> FileKindCategory? {
        switch raw.lowercased() {
        case "doc", "docs", "document", "documents": return .document
        case "img", "image", "images", "photo", "photos": return .image
        case "archive", "archives", "zip", "compressed": return .archive
        case "video", "videos", "movie", "movies": return .video
        case "audio", "music", "sound": return .audio
        case "code", "source", "script": return .code
        case "app", "apps", "application", "applications": return .application
        case "dmg", "disk", "diskimage", "disk_image", "installer": return .diskImage
        case "sheet", "sheets", "spreadsheet", "spreadsheets": return .spreadsheet
        case "deck", "slides", "presentation", "presentations": return .presentation
        case "font", "fonts": return .font
        case "other": return .other
        default: return nil
        }
    }

    private static func applyStatusFilter(_ value: String, to query: inout SearchQuery) {
        switch value {
        case "present", "available": query.presenceFilter = .present
        case "missing", "deleted", "gone": query.presenceFilter = .missing
        case "offline", "unmounted": query.presenceFilter = .volumeOffline
        case "denied", "permission": query.presenceFilter = .permissionDenied
        case "verified", "known": query.originFilter = .verified
        case "quarantine", "apponly", "app_only": query.originFilter = .quarantineOnly
        case "unknown": query.originFilter = .unknown
        case "uncertain", "ambiguous": query.originFilter = .uncertain
        case "moved", "renamed", "relocated": query.movedOnly = true
        default: break
        }
    }

    private static func applyDatePreset(_ value: String, now: Date, calendar: Calendar, to query: inout SearchQuery) {
        switch value {
        case "today":
            query.dateFrom = calendar.startOfDay(for: now)
        case "yesterday":
            if let start = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) {
                query.dateFrom = start
                query.dateTo = calendar.startOfDay(for: now)
            }
        case "week", "7d":
            query.dateFrom = calendar.date(byAdding: .day, value: -7, to: now)
        case "month", "30d":
            query.dateFrom = calendar.date(byAdding: .day, value: -30, to: now)
        case "year", "365d":
            query.dateFrom = calendar.date(byAdding: .year, value: -1, to: now)
        default:
            if let d = parseDateExpression(value, now: now, calendar: calendar) {
                query.dateFrom = d
                query.dateTo = calendar.date(byAdding: .day, value: 1, to: d)
            }
        }
    }

    private static func parseDateExpression(
        _ raw: String,
        now: Date,
        calendar: Calendar,
        endOfDay: Bool = false
    ) -> Date? {
        let lower = raw.lowercased()
        if lower.count >= 2, let unit = lower.last, let num = Int(lower.dropLast()), num > 0 {
            switch unit {
            case "h": return calendar.date(byAdding: .hour, value: -num, to: now)
            case "d": return calendar.date(byAdding: .day, value: -num, to: now)
            case "w": return calendar.date(byAdding: .day, value: -(num * 7), to: now)
            case "m": return calendar.date(byAdding: .month, value: -num, to: now)
            case "y": return calendar.date(byAdding: .year, value: -num, to: now)
            default: break
            }
        }

        let parts = lower.split(separator: "-").compactMap { Int($0) }
        if parts.count == 3 {
            var comps = DateComponents()
            comps.year = parts[0]
            comps.month = parts[1]
            comps.day = parts[2]
            if endOfDay {
                comps.hour = 23; comps.minute = 59; comps.second = 59
            }
            return calendar.date(from: comps)
        } else if parts.count == 2 {
            var comps = DateComponents()
            comps.year = parts[0]
            comps.month = parts[1]
            comps.day = 1
            if let start = calendar.date(from: comps) {
                if endOfDay {
                    return calendar.date(byAdding: DateComponents(month: 1, second: -1), to: start)
                }
                return start
            }
        }
        return nil
    }
}
