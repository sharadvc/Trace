import AppKit
import Foundation
import Observation
import ServiceManagement
import TraceCore

/// Sidebar navigation selection for Trace's main browser window.
enum SidebarSelection: Hashable, Sendable {
    case timeline
    case allDownloads
    case recentWeek
    case movedOrRenamed
    case duplicates
    case insights
    case missingFiles
    case unknownOrigin
    case uncertainMatches
    case savedSearch(String)
    case domain(String)
    case app(String)
    case folder(String)

    var title: String {
        switch self {
        case .timeline: return "Timeline"
        case .allDownloads: return "All Downloads"
        case .recentWeek: return "Last 7 Days"
        case .movedOrRenamed: return "Moved & Renamed"
        case .duplicates: return "Duplicates"
        case .insights: return "Insights"
        case .missingFiles: return "Missing Files"
        case .unknownOrigin: return "Unknown Origin"
        case .uncertainMatches: return "Uncertain Matches"
        case .savedSearch: return "Saved View"
        case .domain(let d): return d
        case .app(let a): return a
        case .folder: return "Folder"
        }
    }
}

/// Minimum file size filter for Duplicate Downloads view.
enum DuplicateMinSizeFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "all"
    case kb100 = "100kb"
    case mb1 = "1mb"
    case mb10 = "10mb"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "Any Size"
        case .kb100: return "> 100 KB"
        case .mb1: return "> 1 MB"
        case .mb10: return "> 10 MB"
        }
    }

    var minBytes: Int64 {
        switch self {
        case .all: return 0
        case .kb100: return 100 * 1024
        case .mb1: return 1024 * 1024
        case .mb10: return 10 * 1024 * 1024
        }
    }
}

/// Quick date filter presets for the filter bar.
enum DateFilterPreset: String, CaseIterable, Identifiable, Sendable {
    case any = "any"
    case today = "today"
    case week = "week"
    case month = "month"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .any: return "Any Time"
        case .today: return "Today"
        case .week: return "7 Days"
        case .month: return "30 Days"
        }
    }

    var startDate: Date? {
        let cal = Calendar.current
        let now = Date()
        switch self {
        case .any: return nil
        case .today: return cal.startOfDay(for: now)
        case .week: return cal.date(byAdding: .day, value: -7, to: now)
        case .month: return cal.date(byAdding: .day, value: -30, to: now)
        }
    }
}

/// Time bucket used for chronological timeline sections.
struct TimelineSection: Identifiable {
    let id: String
    let title: String
    let records: [FileRecord]
}

@MainActor
@Observable
final class TraceViewModel {
    let database: TraceDatabase
    let indexingService: IndexingService
    let themeManager = ThemeManager()

    // Navigation & Filtering
    var selection: SidebarSelection = .timeline {
        didSet { scheduleMainSearch() }
    }
    var searchText: String = "" {
        didSet { scheduleMainSearch(debounceMs: 55) }
    }
    var kindFilter: FileKindCategory? = nil {
        didSet { scheduleMainSearch() }
    }
    var originFilter: OriginStatus? = nil {
        didSet { scheduleMainSearch() }
    }
    var datePreset: DateFilterPreset = .any {
        didSet { scheduleMainSearch() }
    }
    var sortOrder: FileSortOrder = .dateDescending {
        didSet { scheduleMainSearch() }
    }
    var showInspector: Bool = true
    var isSearchFieldFocused: Bool = false

    // Main window data
    var results: [FileRecord] = []
    var selectedFileId: String? = nil {
        didSet { loadInspectorData() }
    }
    var selectedFileIds: Set<String> = []
    var selectedHistory: [FileHistoryEvent] = []
    var uncertainCandidateRecord: FileRecord? = nil
    var archiveOriginLink: FileRecord? = nil
    var extractedArchiveChildren: [FileRecord] = []
    var duplicateGroups: [DuplicateGroup] = []
    var duplicateMinSize: DuplicateMinSizeFilter = .all
    var duplicateOriginsOnly: Bool = false
    var duplicateFolderId: String? = nil
    var insights: InsightsSnapshot = InsightsSnapshot()
    var savedSearches: [SavedSearch] = []

    // Quick Search (Spotlight HUD) state
    var quickSearchText: String = "" {
        didSet { scheduleQuickSearch(debounceMs: 40) }
    }
    var quickSearchResults: [FileRecord] = []
    var quickSearchSelectedId: String? = nil
    var quickSearchFocusTrigger: Int = 0

    // Sidebar & Settings metadata
    var folders: [IndexedFolder] = []
    var folderFileCounts: [String: Int] = [:]
    var topDomains: [FacetCount] = []
    var topApps: [FacetCount] = []
    var exclusionRules: [ExclusionRule] = []
    var stats: IndexStats = IndexStats()
    var recentWeekCount: Int = 0
    var indexingStatus: IndexingStatus = IndexingStatus()

    // Preferences
    var launchAtLoginEnabled: Bool = false
    var launchAtLoginStatusNote: String? = nil
    var globalHotKeyEnabled: Bool {
        didSet {
            UserDefaults.standard.set(globalHotKeyEnabled, forKey: "trace.globalHotKeyEnabled")
            onHotKeyPreferenceChanged?(globalHotKeyEnabled)
        }
    }
    var onHotKeyPreferenceChanged: ((Bool) -> Void)?

    // Transient feedback toast
    var toastMessage: String? = nil
    var toastIcon: String = "checkmark.circle.fill"
    private var toastTask: Task<Void, Never>?

    // Internal task cancellation handles
    private var mainSearchTask: Task<Void, Never>?
    private var quickSearchTask: Task<Void, Never>?
    private var inspectorTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var volumeObservers: [NSObjectProtocol] = []

    init() {
        let db: TraceDatabase
        do {
            db = try TraceDatabase()
        } catch {
            db = try! TraceDatabase(path: ":memory:")
        }
        self.database = db
        self.indexingService = IndexingService(database: db)

        if UserDefaults.standard.object(forKey: "trace.globalHotKeyEnabled") == nil {
            self.globalHotKeyEnabled = true
        } else {
            self.globalHotKeyEnabled = UserDefaults.standard.bool(forKey: "trace.globalHotKeyEnabled")
        }

        refreshLaunchAtLoginStatus()
        setupObservers()
    }

    func start() async {
        await indexingService.setHandlers(
            onStatus: { [weak self] status in
                Task { @MainActor in
                    self?.indexingStatus = status
                }
            },
            onDataChanged: { [weak self] in
                Task { @MainActor in
                    self?.scheduleFullRefresh()
                }
            }
        )

        await refreshAllMetadata()
        await runMainSearch()
        await indexingService.startMonitoringAllFolders(runInitialScan: true)
    }

    func shutdown() async {
        for obs in volumeObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        volumeObservers.removeAll()
        await indexingService.stopAll()
    }

    var selectedRecord: FileRecord? {
        guard let id = selectedFileId else { return nil }
        return results.first(where: { $0.id == id })
    }

    var selectedRecords: [FileRecord] {
        if selectedFileIds.count > 1 {
            return results.filter { selectedFileIds.contains($0.id) }
        }
        if let rec = selectedRecord {
            return [rec]
        }
        return []
    }

    func handleRowSelection(recordId: String, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.command) {
            if selectedFileIds.isEmpty, let primary = selectedFileId {
                selectedFileIds.insert(primary)
            }
            if selectedFileIds.contains(recordId) {
                selectedFileIds.remove(recordId)
                if selectedFileId == recordId {
                    selectedFileId = selectedFileIds.first
                }
            } else {
                selectedFileIds.insert(recordId)
                selectedFileId = recordId
            }
        } else if modifiers.contains(.shift),
                  let anchorId = selectedFileId,
                  let startIdx = results.firstIndex(where: { $0.id == anchorId }),
                  let endIdx = results.firstIndex(where: { $0.id == recordId })
        {
            let lo = min(startIdx, endIdx)
            let hi = max(startIdx, endIdx)
            selectedFileIds = Set(results[lo...hi].map(\.id))
            selectedFileId = recordId
        } else {
            selectedFileIds = [recordId]
            selectedFileId = recordId
        }
    }

    func selectAllVisible() {
        guard !results.isEmpty else { return }
        selectedFileIds = Set(results.map(\.id))
        if selectedFileId == nil {
            selectedFileId = results.first?.id
        }
    }

    func clearMultiSelection() {
        if let primary = selectedFileId {
            selectedFileIds = [primary]
        } else {
            selectedFileIds.removeAll()
        }
    }

    var quickSearchSelectedRecord: FileRecord? {
        guard let id = quickSearchSelectedId else { return quickSearchResults.first }
        return quickSearchResults.first(where: { $0.id == id }) ?? quickSearchResults.first
    }

    var currentHeaderTitle: String {
        switch selection {
        case .folder(let id):
            return folders.first(where: { $0.id == id })?.displayName ?? "Folder"
        case .savedSearch(let id):
            return savedSearches.first(where: { $0.id == id })?.name ?? "Saved View"
        default:
            return selection.title
        }
    }

    var filteredDuplicateGroups: [DuplicateGroup] {
        let minBytes = duplicateMinSize.minBytes
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return duplicateGroups.compactMap { group -> DuplicateGroup? in
            let members = group.records.filter { rec in
                if rec.fileSize < minBytes { return false }
                if duplicateOriginsOnly && rec.originStatus == .unknown { return false }
                if let fid = duplicateFolderId, rec.folderId != fid { return false }
                if !query.isEmpty {
                    let matchesText = rec.filename.lowercased().contains(query)
                        || (rec.displayDomain?.lowercased().contains(query) ?? false)
                        || (rec.downloadingApp?.lowercased().contains(query) ?? false)
                    if !matchesText { return false }
                }
                return true
            }
            guard members.count > 1 else { return nil }
            return DuplicateGroup(id: group.id, matchKind: group.matchKind, label: group.label, records: members)
        }
    }

    var duplicateFileCount: Int {
        duplicateGroups.reduce(0) { $0 + $1.records.count }
    }

    var totalReclaimableDuplicateBytes: Int64 {
        duplicateGroups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
    }

    var filteredReclaimableDuplicateBytes: Int64 {
        filteredDuplicateGroups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
    }

    var currentFolderWithError: IndexedFolder? {
        if case .folder(let id) = selection {
            if let f = folders.first(where: { $0.id == id }), f.lastError != nil {
                return f
            }
            return nil
        }
        return folders.first(where: { $0.lastError != nil })
    }

    var hasActiveFilters: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || kindFilter != nil
            || originFilter != nil
            || datePreset != .any
    }

    func clearAllFilters() {
        searchText = ""
        kindFilter = nil
        originFilter = nil
        datePreset = .any
    }

    var shouldGroupChronologically: Bool {
        sortOrder == .dateDescending || sortOrder == .dateAscending
    }

    var timelineSections: [TimelineSection] {
        guard !results.isEmpty else { return [] }
        let cal = Calendar.current
        let now = Date()
        let startOfToday = cal.startOfDay(for: now)
        let startOfYesterday = cal.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        let startOfWeek = cal.date(byAdding: .day, value: -7, to: startOfToday) ?? startOfToday
        let startOfMonth = cal.date(byAdding: .day, value: -30, to: startOfToday) ?? startOfToday

        var buckets: [(id: String, title: String, items: [FileRecord])] = []
        var bucketIndex: [String: Int] = [:]

        let monthFormatter = DateFormatter()
        monthFormatter.dateFormat = "MMMM yyyy"

        for record in results {
            let d = record.effectiveDate
            let key: String
            let title: String
            if d >= startOfToday {
                key = "today"; title = "Today"
            } else if d >= startOfYesterday {
                key = "yesterday"; title = "Yesterday"
            } else if d >= startOfWeek {
                key = "week"; title = "Previous 7 Days"
            } else if d >= startOfMonth {
                key = "month"; title = "Previous 30 Days"
            } else {
                let comps = cal.dateComponents([.year, .month], from: d)
                key = "\(comps.year ?? 0)-\(comps.month ?? 0)"
                title = monthFormatter.string(from: d)
            }

            if let idx = bucketIndex[key] {
                buckets[idx].items.append(record)
            } else {
                bucketIndex[key] = buckets.count
                buckets.append((id: key, title: title, items: [record]))
            }
        }

        return buckets.map { TimelineSection(id: $0.id, title: $0.title, records: $0.items) }
    }

    // MARK: - Search & Refresh

    private func setupObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        let mountObs = nc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { await self?.indexingService.handleVolumeChange() }
        }
        let unmountObs = nc.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { await self?.indexingService.handleVolumeChange() }
        }
        volumeObservers = [mountObs, unmountObs]
    }

    private func scheduleFullRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.refreshAllMetadata()
            await self.runMainSearch()
            if !self.quickSearchText.isEmpty || !self.quickSearchResults.isEmpty {
                await self.runQuickSearch()
            }
        }
    }

    func refreshAllMetadata() async {
        do {
            async let f = database.fetchFolders()
            async let counts = database.fetchFolderFileCounts()
            async let domains = database.fetchTopDomains(limit: 40)
            async let apps = database.fetchTopApps(limit: 30)
            async let rules = database.fetchExclusionRules()
            async let saved = database.fetchSavedSearches()
            async let dups = database.fetchDuplicateGroups()
            async let ins = database.fetchInsightsSnapshot()
            async let st = database.fetchStats()

            var recentQuery = SearchQuery(limit: 1000)
            recentQuery.dateFrom = Calendar.current.date(byAdding: .day, value: -7, to: Date())
            async let recentItems = database.search(recentQuery)

            self.folders = try await f
            self.folderFileCounts = try await counts
            self.topDomains = try await domains
            self.topApps = try await apps
            self.exclusionRules = try await rules
            self.savedSearches = try await saved
            self.duplicateGroups = try await dups
            self.insights = try await ins
            self.stats = try await st
            self.recentWeekCount = (try? await recentItems.count) ?? 0
        } catch {
            showToast("Failed to refresh index metadata", icon: "exclamationmark.triangle.fill")
        }
    }

    func scheduleMainSearch(debounceMs: UInt64 = 0) {
        mainSearchTask?.cancel()
        mainSearchTask = Task { [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            await self.runMainSearch()
        }
    }

    func runMainSearch() async {
        var query = SearchQuery.parse(searchText)

        switch selection {
        case .timeline:
            // Full chronological provenance stream (including missing files with preserved origin)
            break
        case .allDownloads:
            // Active files present on disk (unless user typed an explicit `status:` filter)
            if query.presenceFilter == nil {
                query.presenceFilter = .present
            }
        case .recentWeek:
            if query.dateFrom == nil {
                query.dateFrom = Calendar.current.date(byAdding: .day, value: -7, to: Date())
            }
        case .movedOrRenamed:
            query.movedOnly = true
        case .duplicates:
            let flattened = filteredDuplicateGroups.flatMap(\.records)
            self.results = flattened
            let validIds = Set(flattened.map(\.id))
            self.selectedFileIds = self.selectedFileIds.intersection(validIds)
            if let sel = selectedFileId, !validIds.contains(sel) {
                self.selectedFileId = flattened.first?.id
            } else if selectedFileId == nil {
                self.selectedFileId = flattened.first?.id
            } else {
                loadInspectorData()
            }
            return
        case .insights:
            return
        case .savedSearch(let sid):
            if let saved = savedSearches.first(where: { $0.id == sid }) {
                var base = SearchQuery.parse(saved.queryText)
                if let k = saved.kindFilterRaw, let kind = FileKindCategory(rawValue: k) {
                    base.kindFilter = kind
                }
                if let o = saved.originFilterRaw, let orig = OriginStatus(rawValue: o) {
                    base.originFilter = orig
                }
                if let d = saved.datePresetRaw, let preset = DateFilterPreset(rawValue: d), let start = preset.startDate {
                    base.dateFrom = start
                }
                // Merge any additional ad-hoc search text typed by user on top of saved view
                if !query.freeTextTerms.isEmpty {
                    base.freeTextTerms.append(contentsOf: query.freeTextTerms)
                }
                query = base
            }
        case .missingFiles:
            query.presenceFilter = .missing
        case .unknownOrigin:
            query.originFilter = .unknown
        case .uncertainMatches:
            query.originFilter = .uncertain
        case .domain(let d):
            query.domainFilter = d
        case .app(let a):
            query.appFilter = a
        case .folder(let fid):
            query.folderIdFilter = fid
        }

        if let kindFilter, query.kindFilter == nil {
            query.kindFilter = kindFilter
        }
        if let originFilter, query.originFilter == nil {
            query.originFilter = originFilter
        }
        if let presetStart = datePreset.startDate, query.dateFrom == nil {
            query.dateFrom = presetStart
        }

        if query.freeTextTerms.isEmpty {
            query.sortOrder = sortOrder
        } else if sortOrder != .dateDescending {
            query.sortOrder = sortOrder
        }

        do {
            let fetched = try await database.search(query)
            guard !Task.isCancelled else { return }
            self.results = fetched
            let validIds = Set(fetched.map(\.id))
            self.selectedFileIds = self.selectedFileIds.intersection(validIds)
            if let sel = selectedFileId, !validIds.contains(sel) {
                self.selectedFileId = fetched.first?.id
                if let first = fetched.first?.id { self.selectedFileIds = [first] }
            } else if selectedFileId == nil {
                self.selectedFileId = fetched.first?.id
                if let first = fetched.first?.id { self.selectedFileIds = [first] }
            } else {
                loadInspectorData()
            }
        } catch {
            showToast("Search error: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
        }
    }

    // MARK: - Quick Search (Spotlight HUD)

    func prepareQuickSearch() {
        quickSearchFocusTrigger += 1
        scheduleQuickSearch(debounceMs: 0)
    }

    func scheduleQuickSearch(debounceMs: UInt64 = 40) {
        quickSearchTask?.cancel()
        quickSearchTask = Task { [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            await self.runQuickSearch()
        }
    }

    func runQuickSearch() async {
        var query = SearchQuery.parse(quickSearchText)
        query.limit = 40
        do {
            let fetched = try await database.search(query)
            guard !Task.isCancelled else { return }
            self.quickSearchResults = fetched
            if let sel = quickSearchSelectedId, !fetched.contains(where: { $0.id == sel }) {
                self.quickSearchSelectedId = fetched.first?.id
            } else if quickSearchSelectedId == nil {
                self.quickSearchSelectedId = fetched.first?.id
            }
        } catch {}
    }

    func moveSelection(by delta: Int, inQuickSearch: Bool = false) {
        let list = inQuickSearch ? quickSearchResults : results
        guard !list.isEmpty else { return }
        let currentId = inQuickSearch ? quickSearchSelectedId : selectedFileId
        let currentIndex = list.firstIndex(where: { $0.id == currentId }) ?? 0
        let nextIndex = max(0, min(list.count - 1, currentIndex + delta))
        if inQuickSearch {
            quickSearchSelectedId = list[nextIndex].id
        } else {
            let nextId = list[nextIndex].id
            selectedFileId = nextId
            selectedFileIds = [nextId]
            if let url = list[nextIndex].status == .present ? list[nextIndex].fileURL : nil {
                QuickLookController.shared.updateIfVisible(for: url)
            }
        }
    }

    // MARK: - Inspector Data

    private func loadInspectorData() {
        inspectorTask?.cancel()
        guard let record = selectedRecord else {
            selectedHistory = []
            uncertainCandidateRecord = nil
            archiveOriginLink = nil
            extractedArchiveChildren = []
            return
        }
        let fileId = record.id
        let candidateId = record.uncertainCandidateId

        inspectorTask = Task { [weak self] in
            guard let self else { return }
            let history = (try? await self.database.fetchHistory(forFileId: fileId)) ?? []
            var candidate: FileRecord? = nil
            if let cid = candidateId {
                candidate = try? await self.database.fetchFile(id: cid)
            }
            let parentArchive = try? await self.database.fetchArchiveOriginLink(for: record)
            let children = (try? await self.database.fetchExtractedChildren(forArchive: record)) ?? []
            guard !Task.isCancelled else { return }
            self.selectedHistory = history
            self.uncertainCandidateRecord = candidate
            self.archiveOriginLink = parentArchive
            self.extractedArchiveChildren = children
        }
    }

    // MARK: - Saved Smart Searches & Launch at Login

    func saveCurrentSearch(name rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let saved = SavedSearch(
            name: name,
            queryText: searchText.trimmingCharacters(in: .whitespacesAndNewlines),
            kindFilterRaw: kindFilter?.rawValue,
            originFilterRaw: originFilter?.rawValue,
            datePresetRaw: datePreset == .any ? nil : datePreset.rawValue
        )
        Task {
            try? await database.upsertSavedSearch(saved)
            await refreshAllMetadata()
            self.selection = .savedSearch(saved.id)
            showToast("Saved view \"\(name)\"", icon: "bookmark.fill")
        }
    }

    func removeSavedSearch(id: String) {
        Task {
            try? await database.removeSavedSearch(id: id)
            if case .savedSearch(let current) = selection, current == id {
                selection = .timeline
            }
            await refreshAllMetadata()
            showToast("Removed saved view", icon: "bookmark.slash")
        }
    }

    func jumpToFile(id: String) {
        selection = .timeline
        clearAllFilters()
        Task {
            await runMainSearch()
            self.selectedFileId = id
            self.selectedFileIds = [id]
        }
    }

    /// Handles `trace://` deep links (`trace://inspect?path=...`, `trace://search?q=...`, `trace://insights`, `trace://duplicates`).
    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "trace" else { return }
        let host = (url.host ?? "").lowercased()
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = comps?.queryItems ?? []

        switch host {
        case "inspect":
            if let path = queryItems.first(where: { $0.name == "path" })?.value {
                let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
                Task {
                    if let record = try? await database.fetchFile(atCurrentPath: standardized) {
                        self.selection = .timeline
                        self.clearAllFilters()
                        await self.runMainSearch()
                        self.selectedFileId = record.id
                        self.selectedFileIds = [record.id]
                        self.showInspector = true
                    } else {
                        self.showToast("File is not in Trace index", icon: "questionmark.circle")
                    }
                }
            }
        case "search":
            let q = queryItems.first(where: { $0.name == "q" })?.value ?? ""
            self.selection = .timeline
            self.searchText = q
            self.isSearchFieldFocused = true
        case "insights":
            self.selection = .insights
        case "duplicates":
            self.selection = .duplicates
        default:
            break
        }
    }

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        switch status {
        case .enabled:
            launchAtLoginEnabled = true
            launchAtLoginStatusNote = "Trace launches automatically when you sign in."
        case .requiresApproval:
            launchAtLoginEnabled = true
            launchAtLoginStatusNote = "Approve Trace in System Settings → General → Login Items."
        case .notRegistered:
            launchAtLoginEnabled = false
            launchAtLoginStatusNote = nil
        case .notFound:
            launchAtLoginEnabled = false
            launchAtLoginStatusNote = "Move Trace.app to /Applications to enable Launch at Login."
        @unknown default:
            launchAtLoginEnabled = false
            launchAtLoginStatusNote = nil
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLaunchAtLoginStatus()
            showToast(enabled ? "Launch at Login enabled" : "Launch at Login disabled", icon: "power")
        } catch {
            refreshLaunchAtLoginStatus()
            showToast("Could not update Launch at Login: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
        }
    }

    // MARK: - File Actions

    func openFile(_ record: FileRecord) {
        guard record.status == .present, FileManager.default.fileExists(atPath: record.currentPath) else {
            showToast("File is not available on disk", icon: "exclamationmark.triangle.fill")
            return
        }
        NSWorkspace.shared.open(record.fileURL)
    }

    func revealInFinder(_ record: FileRecord) {
        if FileManager.default.fileExists(atPath: record.currentPath) {
            NSWorkspace.shared.activateFileViewerSelecting([record.fileURL])
        } else {
            let parent = record.fileURL.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: parent.path) {
                NSWorkspace.shared.open(parent)
                showToast("File missing — opened containing folder", icon: "folder")
            } else {
                showToast("Neither file nor parent folder exists", icon: "exclamationmark.triangle.fill")
            }
        }
    }

    func quickLook(_ record: FileRecord) {
        guard record.status == .present, FileManager.default.fileExists(atPath: record.currentPath) else {
            showToast("Cannot Quick Look a missing file", icon: "eye.slash")
            return
        }
        QuickLookController.shared.togglePreview(for: record.fileURL)
    }

    func copySourceURL(_ record: FileRecord) {
        guard let urlStr = record.primaryCopyableURL else {
            showToast("No source URL recorded for this file", icon: "link")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlStr, forType: .string)
        showToast("Copied source URL", icon: "doc.on.doc.fill")
    }

    func copyText(_ text: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("Copied \(label)", icon: "doc.on.doc.fill")
    }

    func reopenOriginalWebpage(_ record: FileRecord) {
        guard let url = record.reopenableWebpageURL else {
            showToast("No webpage URL recorded for this file", icon: "safari")
            return
        }
        NSWorkspace.shared.open(url)
    }

    func copyProvenanceSummary(_ record: FileRecord) {
        let history = (record.id == selectedFileId) ? selectedHistory : []
        let summary = ProvenanceExporter.provenanceSummary(for: record, history: history)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(summary, forType: .string)
        showToast("Copied provenance summary", icon: "list.bullet.clipboard.fill")
    }

    func revealSelectedInFinder() {
        let presentURLs = selectedRecords
            .filter { $0.status == .present && FileManager.default.fileExists(atPath: $0.currentPath) }
            .map(\.fileURL)
        guard !presentURLs.isEmpty else {
            showToast("No present files in selection to reveal", icon: "exclamationmark.triangle.fill")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting(presentURLs)
    }

    func copySelectedSourceURLs() {
        let urls = selectedRecords.compactMap(\.primaryCopyableURL)
        guard !urls.isEmpty else {
            showToast("No source URLs recorded in selection", icon: "link")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.joined(separator: "\n"), forType: .string)
        showToast("Copied \(urls.count) source \(urls.count == 1 ? "URL" : "URLs")", icon: "doc.on.doc.fill")
    }

    func exportRecords(_ records: [FileRecord], format: ProvenanceExporter.ExportFormat) {
        guard !records.isEmpty else {
            showToast("No records to export", icon: "exclamationmark.triangle.fill")
            return
        }
        let panel = NSSavePanel()
        panel.title = format == .csv ? "Export Provenance as CSV" : "Export Provenance as JSON"
        panel.nameFieldStringValue = "trace-downloads.\(format.rawValue)"
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            let data: Data
            switch format {
            case .csv:
                data = ProvenanceExporter.exportCSV(records: records)
            case .json:
                data = try ProvenanceExporter.exportJSON(records: records)
            }
            try data.write(to: dest, options: .atomic)
            showToast("Exported \(records.count) records to \(dest.lastPathComponent)", icon: "checkmark.circle.fill")
        } catch {
            showToast("Export failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
        }
    }

    func confirmUncertainMatch(_ record: FileRecord) {
        Task {
            do {
                try await database.confirmUncertainMatch(fileId: record.id)
                await refreshAllMetadata()
                await runMainSearch()
                showToast("Origin identity confirmed", icon: "checkmark.seal.fill")
            } catch {
                showToast("Could not confirm identity: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
            }
        }
    }

    func dismissUncertainMatch(_ record: FileRecord) {
        Task {
            do {
                try await database.dismissUncertainMatch(fileId: record.id)
                await refreshAllMetadata()
                await runMainSearch()
                showToast("Uncertain match dismissed", icon: "xmark.circle.fill")
            } catch {
                showToast("Could not dismiss match: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
            }
        }
    }

    // MARK: - Folder & Index Management

    func addFolderViaPanel(initialDirectory: URL? = nil) {
        let panel = NSOpenPanel()
        panel.title = "Choose Folder to Index"
        panel.message = "Trace requests read-only access to index download origin metadata."
        panel.prompt = "Index Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.directoryURL = initialDirectory ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first

        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task {
            for url in urls {
                do {
                    _ = try await indexingService.addFolder(url: url)
                } catch {
                    showToast("Failed to add \(url.lastPathComponent): \(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
                }
            }
            await refreshAllMetadata()
            await runMainSearch()
        }
    }

    func reauthorizeFolder(_ folder: IndexedFolder) {
        addFolderViaPanel(initialDirectory: folder.url)
    }

    func addExcludedFolderViaPanel() {
        let panel = NSOpenPanel()
        panel.title = "Choose Folder to Exclude"
        panel.prompt = "Exclude"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false

        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task {
            for url in urls {
                let rule = ExclusionRule(pattern: url.standardizedFileURL.path, kind: .pathPrefix)
                try? await database.addExclusionRule(rule)
            }
            await refreshAllMetadata()
            showToast("Added folder exclusion", icon: "eye.slash.fill")
        }
    }

    func addExclusionRule(pattern: String, kind: ExclusionRuleKind) {
        let cleaned = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        Task {
            try? await database.addExclusionRule(ExclusionRule(pattern: cleaned, kind: kind))
            await refreshAllMetadata()
            showToast("Added exclusion rule", icon: "eye.slash.fill")
        }
    }

    func removeExclusionRule(id: String) {
        Task {
            try? await database.removeExclusionRule(id: id)
            await refreshAllMetadata()
        }
    }

    func removeFolder(id: String) {
        Task {
            try? await indexingService.removeFolder(id: id)
            if case .folder(let currentId) = selection, currentId == id {
                selection = .timeline
            }
            await refreshAllMetadata()
            await runMainSearch()
            showToast("Removed folder from index", icon: "folder.badge.minus")
        }
    }

    func rescanFolder(id: String) {
        Task {
            _ = await indexingService.scanFolder(id: id)
            await refreshAllMetadata()
            await runMainSearch()
        }
    }

    func rescanAll() {
        Task {
            _ = await indexingService.scanAllFolders()
            await refreshAllMetadata()
            await runMainSearch()
        }
    }

    func cancelIndexing() {
        Task {
            await indexingService.cancelActiveScans()
        }
    }

    func deleteIndex(removeFolders: Bool) {
        Task {
            do {
                try await indexingService.deleteIndex(removeFolders: removeFolders)
                ThumbnailLoader.shared.clearCache()
                await refreshAllMetadata()
                await runMainSearch()
                showToast(removeFolders ? "Deleted index and removed all folders" : "Deleted index data", icon: "trash.fill")
            } catch {
                showToast("Failed to delete index: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
            }
        }
    }

    func showToast(_ message: String, icon: String = "checkmark.circle.fill") {
        toastTask?.cancel()
        toastIcon = icon
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}
