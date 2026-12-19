import SwiftUI
import TraceCore

enum CommandCategory: String, CaseIterable, Identifiable {
    case fileActions = "Selected File"
    case navigation = "Navigate"
    case filters = "Quick Filters"
    case websites = "Websites"
    case apps = "Downloading Apps"
    case index = "Index & Workspace"

    var id: String { rawValue }

    var sortOrder: Int {
        switch self {
        case .fileActions: return 0
        case .navigation: return 1
        case .filters: return 2
        case .index: return 3
        case .websites: return 4
        case .apps: return 5
        }
    }
}

struct CommandItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let category: CommandCategory
    let icon: String
    let tint: Color
    let shortcut: String?
    let keywords: [String]
    let action: @MainActor () -> Void
}

struct CommandSection: Identifiable {
    let category: CommandCategory
    let items: [CommandItem]
    var id: String { category.rawValue }
}

/// Builds context-aware commands and scores fuzzy queries for the Trace Command Center.
@MainActor
enum CommandCenterEngine {

    static func buildCommands(
        viewModel: TraceViewModel,
        onOpenQuickSearch: @escaping @MainActor () -> Void,
        onOpenSettings: @escaping @MainActor () -> Void
    ) -> [CommandItem] {
        var commands: [CommandItem] = []

        // 1. Context-aware Selected File / Batch Actions
        let multiCount = viewModel.selectedRecords.count
        if multiCount > 1 {
            commands.append(CommandItem(
                id: "batch.reveal",
                title: "Reveal \(multiCount) Selected Files in Finder",
                subtitle: "Open Finder with all present selected files highlighted",
                category: .fileActions,
                icon: "folder.fill",
                tint: .blue,
                shortcut: "⌘R",
                keywords: ["finder", "batch", "show", "reveal"],
                action: { viewModel.revealSelectedInFinder() }
            ))
            commands.append(CommandItem(
                id: "batch.copyurls",
                title: "Copy Source URLs for \(multiCount) Selected Files",
                subtitle: "Copies all available source URLs separated by newlines",
                category: .fileActions,
                icon: "doc.on.doc.fill",
                tint: .indigo,
                shortcut: "⌘⇧C",
                keywords: ["copy", "urls", "links", "clipboard", "batch"],
                action: { viewModel.copySelectedSourceURLs() }
            ))
            commands.append(CommandItem(
                id: "batch.export.csv",
                title: "Export \(multiCount) Selected Files as CSV…",
                subtitle: "Save local provenance report for selected items",
                category: .fileActions,
                icon: "tablecells",
                tint: .green,
                shortcut: nil,
                keywords: ["export", "csv", "spreadsheet", "save"],
                action: { viewModel.exportRecords(viewModel.selectedRecords, format: .csv) }
            ))
            commands.append(CommandItem(
                id: "batch.clear",
                title: "Clear Multi-Selection",
                subtitle: "Return to single-file inspection",
                category: .fileActions,
                icon: "xmark.circle",
                tint: .secondary,
                shortcut: "Esc",
                keywords: ["deselect", "clear"],
                action: { viewModel.clearMultiSelection() }
            ))
        } else if let rec = viewModel.selectedRecord {
            if rec.status == .present {
                commands.append(CommandItem(
                    id: "file.quicklook",
                    title: "Quick Look \"\(rec.filename)\"",
                    subtitle: "Preview file natively without opening an app",
                    category: .fileActions,
                    icon: "eye.fill",
                    tint: .blue,
                    shortcut: "Space",
                    keywords: ["preview", "look", "inspect"],
                    action: { viewModel.quickLook(rec) }
                ))
                commands.append(CommandItem(
                    id: "file.open",
                    title: "Open \"\(rec.filename)\"",
                    subtitle: TraceFormatters.parentDirectoryDisplay(rec.currentPath),
                    category: .fileActions,
                    icon: "arrow.up.forward.square.fill",
                    tint: .teal,
                    shortcut: "⏎",
                    keywords: ["launch", "open"],
                    action: { viewModel.openFile(rec) }
                ))
            }

            commands.append(CommandItem(
                id: "file.reveal",
                title: "Reveal in Finder",
                subtitle: rec.filename,
                category: .fileActions,
                icon: "folder.fill",
                tint: .blue,
                shortcut: "⌘R",
                keywords: ["finder", "show", "folder", "path"],
                action: { viewModel.revealInFinder(rec) }
            ))

            if let url = rec.primaryCopyableURL {
                commands.append(CommandItem(
                    id: "file.copyurl",
                    title: "Copy Source URL",
                    subtitle: url,
                    category: .fileActions,
                    icon: "doc.on.doc.fill",
                    tint: .indigo,
                    shortcut: "⌘⇧C",
                    keywords: ["link", "url", "clipboard", "source"],
                    action: { viewModel.copySourceURL(rec) }
                ))
            }

            if let page = rec.reopenableWebpageURL {
                commands.append(CommandItem(
                    id: "file.reopen",
                    title: "Reopen Original Webpage",
                    subtitle: page.absoluteString,
                    category: .fileActions,
                    icon: "safari.fill",
                    tint: .blue,
                    shortcut: "⌘⇧O",
                    keywords: ["webpage", "browser", "origin", "website", "redownload"],
                    action: { viewModel.reopenOriginalWebpage(rec) }
                ))
            }

            commands.append(CommandItem(
                id: "file.copysummary",
                title: "Copy Full Provenance Summary",
                subtitle: "URLs, downloading app, timestamps, and path history",
                category: .fileActions,
                icon: "list.bullet.clipboard.fill",
                tint: .purple,
                shortcut: nil,
                keywords: ["audit", "report", "markdown", "copy", "history", "provenance"],
                action: { viewModel.copyProvenanceSummary(rec) }
            ))

            commands.append(CommandItem(
                id: "file.copypath",
                title: "Copy File Path",
                subtitle: rec.currentPath,
                category: .fileActions,
                icon: "link",
                tint: .secondary,
                shortcut: nil,
                keywords: ["path", "location", "clipboard"],
                action: { viewModel.copyText(rec.currentPath, label: "file path") }
            ))

            if let domain = rec.displayDomain {
                commands.append(CommandItem(
                    id: "file.filterdomain",
                    title: "Show All Downloads from \(domain)",
                    subtitle: "Filter library to this website",
                    category: .fileActions,
                    icon: "globe",
                    tint: .cyan,
                    shortcut: nil,
                    keywords: ["website", "domain", "same", "site"],
                    action: { viewModel.selection = .domain(domain) }
                ))
            }

            if let app = rec.downloadingApp {
                commands.append(CommandItem(
                    id: "file.filterapp",
                    title: "Show All Downloads via \(app)",
                    subtitle: "Filter library to this downloading app",
                    category: .fileActions,
                    icon: AppChipView.iconForApp(app),
                    tint: .mint,
                    shortcut: nil,
                    keywords: ["app", "browser", "agent"],
                    action: { viewModel.selection = .app(app) }
                ))
            }

            if rec.originStatus == .uncertain {
                commands.append(CommandItem(
                    id: "file.confirm",
                    title: "Confirm Uncertain Identity Match",
                    subtitle: "Transfer origin metadata to \(rec.filename)",
                    category: .fileActions,
                    icon: "checkmark.seal.fill",
                    tint: .green,
                    shortcut: nil,
                    keywords: ["confirm", "verify", "match", "uncertain"],
                    action: { viewModel.confirmUncertainMatch(rec) }
                ))
                commands.append(CommandItem(
                    id: "file.dismiss",
                    title: "Dismiss Uncertain Match",
                    subtitle: "Keep \(rec.filename) as Unknown Origin",
                    category: .fileActions,
                    icon: "xmark.circle.fill",
                    tint: .orange,
                    shortcut: nil,
                    keywords: ["dismiss", "reject", "uncertain"],
                    action: { viewModel.dismissUncertainMatch(rec) }
                ))
            }
        }

        // 2. Navigation
        commands.append(contentsOf: [
            CommandItem(
                id: "nav.timeline",
                title: "Go to Timeline",
                subtitle: "\(viewModel.stats.totalFiles) tracked downloads",
                category: .navigation,
                icon: "clock.fill",
                tint: .blue,
                shortcut: "⌘1",
                keywords: ["history", "chronological", "home"],
                action: { viewModel.selection = .timeline }
            ),
            CommandItem(
                id: "nav.all",
                title: "Go to All Downloads",
                subtitle: "\(viewModel.stats.presentFiles) present files on disk",
                category: .navigation,
                icon: "arrow.down.circle.fill",
                tint: .teal,
                shortcut: "⌘2",
                keywords: ["present", "files", "library"],
                action: { viewModel.selection = .allDownloads }
            ),
            CommandItem(
                id: "nav.week",
                title: "Go to Last 7 Days",
                subtitle: "\(viewModel.recentWeekCount) recent downloads",
                category: .navigation,
                icon: "calendar",
                tint: .indigo,
                shortcut: "⌘3",
                keywords: ["recent", "week", "new"],
                action: { viewModel.selection = .recentWeek }
            ),
            CommandItem(
                id: "nav.moved",
                title: "Go to Moved & Renamed",
                subtitle: "\(viewModel.stats.movedFiles) relocated files with preserved origin",
                category: .navigation,
                icon: "arrow.triangle.turn.up.right.diamond.fill",
                tint: .purple,
                shortcut: "⌘6",
                keywords: ["renamed", "moved", "relocated", "history"],
                action: { viewModel.selection = .movedOrRenamed }
            ),
            CommandItem(
                id: "nav.duplicates",
                title: "Go to Duplicate Downloads",
                subtitle: "\(viewModel.duplicateGroups.count) groups · \(TraceFormatters.fileSize(viewModel.totalReclaimableDuplicateBytes)) reclaimable",
                category: .navigation,
                icon: "doc.on.doc.fill",
                tint: .pink,
                shortcut: nil,
                keywords: ["duplicates", "copies", "reclaim", "space", "same"],
                action: { viewModel.selection = .duplicates }
            ),
            CommandItem(
                id: "nav.insights",
                title: "Go to Origin & Storage Insights",
                subtitle: "Top websites, downloading apps, and monthly cadence",
                category: .navigation,
                icon: "chart.bar.xaxis",
                tint: .cyan,
                shortcut: nil,
                keywords: ["analytics", "insights", "stats", "storage", "chart", "breakdown"],
                action: { viewModel.selection = .insights }
            ),
            CommandItem(
                id: "nav.missing",
                title: "Go to Missing Files",
                subtitle: "\(viewModel.stats.missingFiles) missing files with saved origin URLs",
                category: .navigation,
                icon: "exclamationmark.triangle.fill",
                tint: .orange,
                shortcut: "⌘4",
                keywords: ["deleted", "gone", "missing", "redownload"],
                action: { viewModel.selection = .missingFiles }
            ),
            CommandItem(
                id: "nav.unknown",
                title: "Go to Unknown Origin",
                subtitle: "\(viewModel.stats.unknownOriginFiles) files without download metadata",
                category: .navigation,
                icon: "questionmark.diamond.fill",
                tint: .secondary,
                shortcut: "⌘5",
                keywords: ["unknown", "local", "no origin"],
                action: { viewModel.selection = .unknownOrigin }
            ),
            CommandItem(
                id: "nav.uncertain",
                title: "Go to Uncertain Matches",
                subtitle: "\(viewModel.stats.uncertainFiles) candidates awaiting review",
                category: .navigation,
                icon: "questionmark.circle.fill",
                tint: .orange,
                shortcut: nil,
                keywords: ["uncertain", "ambiguous", "review"],
                action: { viewModel.selection = .uncertainMatches }
            )
        ])

        // 3. Quick Filters
        commands.append(contentsOf: [
            CommandItem(
                id: "filter.today",
                title: "Filter: Downloaded Today",
                subtitle: "Show only today's downloads",
                category: .filters,
                icon: "sun.max.fill",
                tint: .orange,
                shortcut: nil,
                keywords: ["today", "date", "recent"],
                action: { viewModel.datePreset = .today }
            ),
            CommandItem(
                id: "filter.month",
                title: "Filter: Last 30 Days",
                subtitle: "Narrow current view to past month",
                category: .filters,
                icon: "calendar.badge.clock",
                tint: .indigo,
                shortcut: nil,
                keywords: ["month", "30d", "date"],
                action: { viewModel.datePreset = .month }
            ),
            CommandItem(
                id: "filter.docs",
                title: "Filter by Type: Documents & PDFs",
                subtitle: "PDF, DOCX, Markdown, text files",
                category: .filters,
                icon: "doc.text.fill",
                tint: .blue,
                shortcut: nil,
                keywords: ["pdf", "document", "doc", "type"],
                action: { viewModel.kindFilter = .document }
            ),
            CommandItem(
                id: "filter.images",
                title: "Filter by Type: Images",
                subtitle: "PNG, JPG, WebP, SVG, HEIC",
                category: .filters,
                icon: "photo.fill",
                tint: .pink,
                shortcut: nil,
                keywords: ["image", "photo", "png", "jpg", "screenshot"],
                action: { viewModel.kindFilter = .image }
            ),
            CommandItem(
                id: "filter.archives",
                title: "Filter by Type: Archives",
                subtitle: "ZIP, TAR, GZ, 7Z",
                category: .filters,
                icon: "doc.zipper",
                tint: .brown,
                shortcut: nil,
                keywords: ["zip", "archive", "tar", "compressed"],
                action: { viewModel.kindFilter = .archive }
            ),
            CommandItem(
                id: "filter.dmg",
                title: "Filter by Type: Disk Images & Installers",
                subtitle: "DMG, PKG, ISO",
                category: .filters,
                icon: "externaldrive.fill",
                tint: .gray,
                shortcut: nil,
                keywords: ["dmg", "pkg", "installer", "disk"],
                action: { viewModel.kindFilter = .diskImage }
            ),
            CommandItem(
                id: "filter.verified",
                title: "Filter by Origin: Verified Website URLs Only",
                subtitle: "Files with Spotlight source or webpage URLs",
                category: .filters,
                icon: "checkmark.seal.fill",
                tint: .green,
                shortcut: nil,
                keywords: ["verified", "origin", "url", "known"],
                action: { viewModel.originFilter = .verified }
            ),
            CommandItem(
                id: "filter.largest",
                title: "Sort by Largest First",
                subtitle: "Find heavy downloads taking up disk space",
                category: .filters,
                icon: "arrow.down.to.line",
                tint: .teal,
                shortcut: nil,
                keywords: ["size", "big", "largest", "heavy", "sort"],
                action: { viewModel.sortOrder = .sizeDescending }
            )
        ])

        if viewModel.hasActiveFilters {
            commands.append(CommandItem(
                id: "filter.reset",
                title: "Reset All Search & Active Filters",
                subtitle: "Clear search text, date, type, and origin filters",
                category: .filters,
                icon: "arrow.counterclockwise",
                tint: .red,
                shortcut: nil,
                keywords: ["clear", "reset", "all"],
                action: { viewModel.clearAllFilters() }
            ))
        }

        // 4. Index & Workspace Commands
        commands.append(contentsOf: [
            CommandItem(
                id: "index.addfolder",
                title: "Add Folder to Index…",
                subtitle: "Select a folder with read-only bookmark access",
                category: .index,
                icon: "folder.badge.plus",
                tint: .accentColor,
                shortcut: "⌘⇧N",
                keywords: ["add", "watch", "folder", "index"],
                action: { viewModel.addFolderViaPanel() }
            ),
            CommandItem(
                id: "index.rescan",
                title: "Re-scan All Indexed Folders",
                subtitle: "Run bounded incremental reconciliation now",
                category: .index,
                icon: "arrow.clockwise",
                tint: .blue,
                shortcut: "⌘⇧R",
                keywords: ["refresh", "rescan", "sync", "reconcile"],
                action: { viewModel.rescanAll() }
            ),
            CommandItem(
                id: "index.quicksearch",
                title: "Open Global Quick Search HUD",
                subtitle: "Spotlight-style file finder from anywhere",
                category: .index,
                icon: "sparkle.magnifyingglass",
                tint: .cyan,
                shortcut: "⌘⇧Space",
                keywords: ["spotlight", "hud", "quick", "search"],
                action: onOpenQuickSearch
            ),
            CommandItem(
                id: "index.inspector",
                title: viewModel.showInspector ? "Hide Origin Inspector" : "Show Origin Inspector",
                subtitle: "Toggle the right-hand provenance & history pane",
                category: .index,
                icon: "sidebar.right",
                tint: .secondary,
                shortcut: "⌥⌘I",
                keywords: ["sidebar", "panel", "inspector", "toggle"],
                action: {
                    withAnimation(.easeOut(duration: 0.16)) {
                        viewModel.showInspector.toggle()
                    }
                }
            ),
            CommandItem(
                id: "index.export.csv",
                title: "Export Visible Results as CSV…",
                subtitle: "Save \(viewModel.results.count) records locally (RFC-4180 CSV)",
                category: .index,
                icon: "tablecells",
                tint: .green,
                shortcut: nil,
                keywords: ["export", "csv", "audit", "backup", "save"],
                action: { viewModel.exportRecords(viewModel.results, format: .csv) }
            ),
            CommandItem(
                id: "index.export.json",
                title: "Export Visible Results as JSON…",
                subtitle: "Save \(viewModel.results.count) records locally (JSON)",
                category: .index,
                icon: "curlybraces",
                tint: .green,
                shortcut: nil,
                keywords: ["export", "json", "data", "save"],
                action: { viewModel.exportRecords(viewModel.results, format: .json) }
            ),
            CommandItem(
                id: "index.settings",
                title: "Open Settings & Privacy…",
                subtitle: "Manage folders, exclusions, shortcuts, and index deletion",
                category: .index,
                icon: "gearshape.fill",
                tint: .secondary,
                shortcut: "⌘,",
                keywords: ["preferences", "settings", "privacy", "delete", "exclusions"],
                action: onOpenSettings
            )
        ])

        // Theme & Appearance commands
        for mode in TraceAppearanceMode.allCases {
            commands.append(CommandItem(
                id: "appearance.\(mode.rawValue)",
                title: "Appearance: \(mode.label)",
                subtitle: "Switch window appearance immediately",
                category: .index,
                icon: mode.icon,
                tint: .secondary,
                shortcut: nil,
                keywords: ["appearance", "theme", "mode", "light", "dark", "system", mode.label.lowercased()],
                action: {
                    viewModel.themeManager.appearance = mode
                    viewModel.showToast("Appearance set to \(mode.label)", icon: mode.icon)
                }
            ))
        }
        for theme in TraceColorTheme.allCases {
            commands.append(CommandItem(
                id: "theme.\(theme.rawValue)",
                title: "Theme: \(theme.label)",
                subtitle: theme.subtitle,
                category: .index,
                icon: "paintpalette.fill",
                tint: theme.swatchColor,
                shortcut: nil,
                keywords: ["theme", "color", "accent", "style", theme.label.lowercased()],
                action: {
                    viewModel.themeManager.colorTheme = theme
                    viewModel.showToast("Theme set to \(theme.label)", icon: "paintpalette.fill")
                }
            ))
        }

        // Dynamic Saved Smart Views
        for saved in viewModel.savedSearches {
            commands.append(CommandItem(
                id: "saved.\(saved.id)",
                title: "Saved View: \(saved.name)",
                subtitle: saved.queryText.isEmpty ? "Filtered smart view" : saved.queryText,
                category: .navigation,
                icon: saved.icon,
                tint: .accentColor,
                shortcut: nil,
                keywords: ["saved", "smart", "bookmark", saved.name, saved.queryText],
                action: { viewModel.selection = .savedSearch(saved.id) }
            ))
        }

        // 5. Dynamic Websites Jump Targets
        for domain in viewModel.topDomains.prefix(25) {
            commands.append(CommandItem(
                id: "domain.\(domain.name)",
                title: domain.name,
                subtitle: "\(domain.count) \(domain.count == 1 ? "download" : "downloads") · Website",
                category: .websites,
                icon: "globe",
                tint: .blue,
                shortcut: nil,
                keywords: ["website", "site", "domain", domain.name],
                action: { viewModel.selection = .domain(domain.name) }
            ))
        }

        // 6. Dynamic Downloading Apps Jump Targets
        for app in viewModel.topApps.prefix(15) {
            commands.append(CommandItem(
                id: "app.\(app.name)",
                title: app.name,
                subtitle: "\(app.count) \(app.count == 1 ? "download" : "downloads") · Downloading App",
                category: .apps,
                icon: AppChipView.iconForApp(app.name),
                tint: .teal,
                shortcut: nil,
                keywords: ["app", "browser", "via", app.name],
                action: { viewModel.selection = .app(app.name) }
            ))
        }

        return commands
    }

    /// Filters and ranks commands via fast prefix + substring + subsequence/acronym fuzzy matching.
    static func filter(commands: [CommandItem], query rawQuery: String) -> [CommandSection] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let matched: [CommandItem]
        if query.isEmpty {
            // Show concise curated view (top actions + nav + filters + index; websites/apps surface immediately as you type or scroll)
            matched = commands
        } else {
            let scored: [(item: CommandItem, score: Int)] = commands.compactMap { item in
                let s = fuzzyScore(query: query, item: item)
                return s > 0 ? (item, s) : nil
            }
            matched = scored
                .sorted { lhs, rhs in
                    if lhs.score != rhs.score { return lhs.score > rhs.score }
                    return lhs.item.category.sortOrder < rhs.item.category.sortOrder
                }
                .map(\.item)
        }

        var grouped: [CommandCategory: [CommandItem]] = [:]
        for item in matched {
            grouped[item.category, default: []].append(item)
        }

        return grouped.keys
            .sorted { $0.sortOrder < $1.sortOrder }
            .compactMap { cat in
                guard let items = grouped[cat], !items.isEmpty else { return nil }
                return CommandSection(category: cat, items: items)
            }
    }

    private static func fuzzyScore(query: String, item: CommandItem) -> Int {
        let title = item.title.lowercased()
        let subtitle = (item.subtitle ?? "").lowercased()
        let cat = item.category.rawValue.lowercased()

        if title == query { return 1000 }
        if title.hasPrefix(query) { return 850 }
        if title.contains(query) { return 680 }

        // Multi-word query: every word must match somewhere in title/subtitle/keywords/category
        let words = query.split(separator: " ").map(String.init)
        if words.count > 1 {
            let haystack = ([title, subtitle, cat] + item.keywords.map { $0.lowercased() }).joined(separator: " ")
            if words.allSatisfy({ haystack.contains($0) }) {
                return 540
            }
        }

        for kw in item.keywords {
            let lkw = kw.lowercased()
            if lkw.hasPrefix(query) { return 520 }
            if lkw.contains(query) { return 420 }
        }

        if subtitle.contains(query) { return 360 }
        if cat.contains(query) { return 260 }

        // Acronym / ordered subsequence match on title (e.g. "row" -> "Reopen Original Webpage")
        if isSubsequence(query, of: title) {
            return 220
        }
        return 0
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var nIdx = needle.startIndex
        var hIdx = haystack.startIndex
        while nIdx < needle.endIndex && hIdx < haystack.endIndex {
            if needle[nIdx] == haystack[hIdx] {
                nIdx = needle.index(after: nIdx)
            }
            hIdx = haystack.index(after: hIdx)
        }
        return nIdx == needle.endIndex
    }
}
