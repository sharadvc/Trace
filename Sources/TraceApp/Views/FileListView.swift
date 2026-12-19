import AppKit
import SwiftUI
import TraceCore
import UniformTypeIdentifiers

struct FileListView: View {
    @Bindable var viewModel: TraceViewModel
    @FocusState private var isListFocused: Bool

    var body: some View {
        Group {
            if viewModel.folders.isEmpty && viewModel.results.isEmpty {
                onboardingEmptyState
            } else if viewModel.selection == .duplicates {
                duplicatesView
            } else if viewModel.results.isEmpty {
                noMatchesEmptyState
            } else {
                listContent
            }
        }
        .background(TraceTheme.canvasBackground)
        .focusable()
        .focused($isListFocused)
        .focusEffectDisabled()
        .onKeyPress(.upArrow) {
            viewModel.moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            viewModel.moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.space) {
            if let rec = viewModel.selectedRecord {
                viewModel.quickLook(rec)
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.return) {
            if let rec = viewModel.selectedRecord {
                viewModel.openFile(rec)
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.escape) {
            if viewModel.selectedFileIds.count > 1 {
                viewModel.clearMultiSelection()
                return .handled
            }
            return .ignored
        }
        .overlay(alignment: .bottom) {
            if viewModel.selectedFileIds.count > 1 {
                batchSelectionBar
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.16), value: viewModel.selectedFileIds.count)
    }

    @ViewBuilder
    private var batchSelectionBar: some View {
        let count = viewModel.selectedRecords.count
        let totalSize = viewModel.selectedRecords.reduce(Int64(0)) { $0 + $1.fileSize }

        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("\(count) selected")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(TraceFormatters.fileSize(totalSize))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Divider()
                .frame(height: 16)

            Button {
                viewModel.revealSelectedInFinder()
            } label: {
                Label("Reveal All", systemImage: "folder")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                viewModel.copySelectedSourceURLs()
            } label: {
                Label("Copy URLs", systemImage: "doc.on.doc")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                viewModel.exportRecords(viewModel.selectedRecords, format: .csv)
            } label: {
                Label("Export CSV", systemImage: "tablecells")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                viewModel.clearMultiSelection()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Clear multi-selection (Esc)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.85))
        .shadow(color: .black.opacity(0.22), radius: 14, y: 5)
    }

    @ViewBuilder
    private var listContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3, pinnedViews: [.sectionHeaders]) {
                    if viewModel.shouldGroupChronologically {
                        ForEach(viewModel.timelineSections) { section in
                            Section {
                                ForEach(section.records) { record in
                                    FileRowView(
                                        record: record,
                                        isSelected: viewModel.selectedFileIds.contains(record.id) || record.id == viewModel.selectedFileId,
                                        viewModel: viewModel,
                                        onSelect: {
                                            viewModel.handleRowSelection(recordId: record.id, modifiers: NSEvent.modifierFlags)
                                            isListFocused = true
                                        }
                                    )
                                    .id(record.id)
                                }
                            } header: {
                                TimelineSectionHeader(title: section.title, count: section.records.count)
                            }
                        }
                    } else {
                        ForEach(viewModel.results) { record in
                            FileRowView(
                                record: record,
                                isSelected: viewModel.selectedFileIds.contains(record.id) || record.id == viewModel.selectedFileId,
                                viewModel: viewModel,
                                onSelect: {
                                    viewModel.handleRowSelection(recordId: record.id, modifiers: NSEvent.modifierFlags)
                                    isListFocused = true
                                }
                            )
                            .id(record.id)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .onChange(of: viewModel.selectedFileId) { _, newId in
                if let newId {
                    withAnimation(.easeOut(duration: 0.14)) {
                        proxy.scrollTo(newId, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - Duplicate Downloads View (Strictly Read-Only)

    @ViewBuilder
    private var duplicatesView: some View {
        let groups = viewModel.filteredDuplicateGroups

        VStack(spacing: 0) {
            // Smarter inline duplicate filters (Min Size, Origin-only, Folder scope)
            HStack(spacing: 10) {
                Picker("Min Size", selection: $viewModel.duplicateMinSize) {
                    ForEach(DuplicateMinSizeFilter.allCases) { opt in
                        Text(opt.label).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)

                Toggle("With Origin Only", isOn: $viewModel.duplicateOriginsOnly)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5, weight: .medium))

                if viewModel.folders.count > 1 {
                    Menu {
                        Button("All Folders") { viewModel.duplicateFolderId = nil }
                        Divider()
                        ForEach(viewModel.folders) { folder in
                            Button(folder.displayName) { viewModel.duplicateFolderId = folder.id }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                                .font(.system(size: 10.5))
                            Text(
                                viewModel.duplicateFolderId
                                    .flatMap { fid in viewModel.folders.first(where: { $0.id == fid })?.displayName }
                                    ?? "All Folders"
                            )
                            .font(.system(size: 11.5, weight: .medium))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(TraceTheme.cardBackground.opacity(0.45))

            Divider()

            if groups.isEmpty {
                ContentUnavailableView(
                    "No Matching Duplicate Downloads",
                    systemImage: "checkmark.seal",
                    description: Text(
                        viewModel.duplicateGroups.isEmpty
                            ? "None of your present indexed downloads share identical content fingerprints or direct download URLs."
                            : "No duplicate groups match your current size, origin, or folder filters."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.on.doc.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.pink)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(groups.count) Duplicate \(groups.count == 1 ? "Group" : "Groups") · \(TraceFormatters.fileSize(viewModel.filteredReclaimableDuplicateBytes)) Reclaimable")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("Trace is strictly read-only. Select any extra copy and click Reveal in Finder to manage it safely.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .background(Color.pink.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.pink.opacity(0.22), lineWidth: 1)
                        )

                        ForEach(groups) { group in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Text(group.label)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    StatusBadgeView(
                                        label: group.matchKind.label,
                                        icon: group.matchKind == .sameFingerprint ? "equal.circle.fill" : "link.circle.fill",
                                        tint: group.matchKind == .sameFingerprint ? .pink : .blue
                                    )
                                    Spacer()
                                    Text("\(group.records.count) copies · \(TraceFormatters.fileSize(group.reclaimableBytes)) extra")
                                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 4)

                                VStack(spacing: 3) {
                                    ForEach(group.records) { record in
                                        FileRowView(
                                            record: record,
                                            isSelected: viewModel.selectedFileIds.contains(record.id) || record.id == viewModel.selectedFileId,
                                            viewModel: viewModel,
                                            onSelect: {
                                                viewModel.handleRowSelection(recordId: record.id, modifiers: NSEvent.modifierFlags)
                                                isListFocused = true
                                            }
                                        )
                                    }
                                }
                                .padding(6)
                                .background(TraceTheme.cardBackground.opacity(0.5), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(TraceTheme.hairlineBorder, lineWidth: 1)
                                )
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    // MARK: - Flagship Onboarding Empty State

    @ViewBuilder
    private var onboardingEmptyState: some View {
        VStack(spacing: 22) {
            // Custom Trace App Icon
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 72, height: 72)
                .shadow(color: .black.opacity(0.22), radius: 14, y: 6)

            VStack(spacing: 7) {
                Text("Find Downloads by Origin & History")
                    .font(.system(size: 20, weight: .semibold))
                    .tracking(-0.2)

                Text("Index your Downloads or project folders to search files by source website, original URL, downloading app, and full rename or move history.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .frame(maxWidth: 440)
            }

            HStack(spacing: 10) {
                Button {
                    viewModel.addFolderViaPanel()
                } label: {
                    Label("Choose Folder to Index…", systemImage: "folder.badge.plus")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }

            // Three calm capability pillars
            HStack(spacing: 12) {
                onboardingPillar(
                    icon: "magnifyingglass",
                    title: "Origin Search",
                    subtitle: "Website, URL, app & type"
                )
                onboardingPillar(
                    icon: "arrow.triangle.branch",
                    title: "Move History",
                    subtitle: "Tracks renames & edits"
                )
                onboardingPillar(
                    icon: "lock.shield",
                    title: "Private & Local",
                    subtitle: "Read-only · Zero network"
                )
            }
            .frame(maxWidth: 490)
            .padding(.top, 4)

            HStack(spacing: 6) {
                Text("Summon Quick Search anywhere with")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                KeyCapBadge(text: "⌘⇧Space")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    @ViewBuilder
    private func onboardingPillar(icon: String, title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TraceTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(TraceTheme.hairlineBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var noMatchesEmptyState: some View {
        ContentUnavailableView {
            Label(
                viewModel.hasActiveFilters ? "No Matching Downloads" : "No Files in This View",
                systemImage: viewModel.hasActiveFilters ? "magnifyingglass" : "tray"
            )
        } description: {
            if !viewModel.searchText.isEmpty {
                Text("Nothing matched \"\(viewModel.searchText)\". Try a shorter domain, app name, or reset active filters.")
            } else if viewModel.hasActiveFilters {
                Text("No tracked downloads match the current combination of filters.")
            } else {
                Text("Files matching this category will appear automatically as Trace watches your indexed folders.")
            }
        } actions: {
            if viewModel.hasActiveFilters {
                Button("Reset All Filters") {
                    viewModel.clearAllFilters()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Pinned Frosted Timeline Header

private struct TimelineSectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(Color.accentColor.opacity(0.65))
                .frame(width: 5.5, height: 5.5)

            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            Spacer()

            Text("\(count)")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Color.primary.opacity(0.05), in: Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .padding(.top, 4)
        .padding(.bottom, 2)
    }
}

// MARK: - High-Craft Interactive File Row

private struct FileRowView: View {
    let record: FileRecord
    let isSelected: Bool
    let viewModel: TraceViewModel
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            LazyFileThumbnailView(record: record, size: 36, cornerRadius: 7)

            VStack(alignment: .leading, spacing: 4) {
                // Top line: filename + state indicators + timestamp/hover actions
                HStack(spacing: 6) {
                    Text(record.filename)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(record.status == .present ? .primary : .secondary)
                        .strikethrough(record.status == .missing, color: .secondary.opacity(0.55))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if record.isSymlink {
                        StatusBadgeView(label: "Symlink", icon: "link", tint: .secondary)
                    }

                    if record.hasMovedOrRenamed {
                        Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.accentColor.opacity(0.8))
                            .help("Moved or renamed from \(record.originalPath)")
                    }

                    Spacer(minLength: 6)

                    if isHovered {
                        hoverActions
                            .transition(.opacity)
                    } else {
                        Text(TraceFormatters.compactDate(record.effectiveDate))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                // Bottom line: origin domain + downloading app + status pills + size
                HStack(spacing: 7) {
                    if let domain = record.displayDomain {
                        DomainBadgeView(domain: domain, compact: true)
                    } else if record.originStatus == .uncertain {
                        StatusBadgeView(label: "Uncertain Match", icon: "questionmark.circle.fill", tint: .orange)
                    } else if record.originStatus == .unknown {
                        Text("Unknown origin")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }

                    if let app = record.downloadingApp {
                        AppChipView(appName: app)
                    }

                    ForEach(record.finderTags.prefix(2), id: \.self) { tag in
                        HStack(spacing: 3) {
                            Circle()
                                .fill(Color.accentColor.opacity(0.75))
                                .frame(width: 5, height: 5)
                            Text(tag)
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                    }

                    if record.status == .missing {
                        StatusBadgeView(label: "Missing", icon: "exclamationmark.triangle.fill", tint: .orange)
                    } else if record.status == .volumeOffline {
                        StatusBadgeView(label: "Volume Offline", icon: "eject.fill", tint: .purple)
                    } else if record.status == .permissionDenied {
                        StatusBadgeView(label: "No Access", icon: "lock.fill", tint: .red)
                    }

                    Spacer(minLength: 6)

                    Text(TraceFormatters.fileSize(record.fileSize))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9.5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(rowBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? TraceTheme.selectionBorder : Color.clear, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture(count: 2) {
            onSelect()
            viewModel.openFile(record)
        }
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                onSelect()
            }
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.11)) {
                isHovered = hovering
            }
        }
        .onDrag {
            guard record.status == .present, FileManager.default.fileExists(atPath: record.currentPath) else {
                return NSItemProvider(object: record.filename as NSString)
            }
            return NSItemProvider(contentsOf: record.fileURL) ?? NSItemProvider(object: record.fileURL as NSURL)
        }
        .contextMenu {
            if record.status == .present {
                Button {
                    viewModel.quickLook(record)
                } label: {
                    Label("Quick Look", systemImage: "eye")
                }
                Button {
                    viewModel.openFile(record)
                } label: {
                    Label("Open File", systemImage: "arrow.up.forward.square")
                }
            }

            Button {
                viewModel.revealInFinder(record)
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }

            Divider()

            if record.primaryCopyableURL != nil {
                Button {
                    viewModel.copySourceURL(record)
                } label: {
                    Label("Copy Source URL", systemImage: "doc.on.doc")
                }
            }

            if record.reopenableWebpageURL != nil {
                Button {
                    viewModel.reopenOriginalWebpage(record)
                } label: {
                    Label("Reopen Original Webpage", systemImage: "safari")
                }
            }

            Button {
                viewModel.copyText(record.currentPath, label: "file path")
            } label: {
                Label("Copy File Path", systemImage: "link")
            }

            Button {
                viewModel.copyProvenanceSummary(record)
            } label: {
                Label("Copy Full Provenance Summary", systemImage: "list.bullet.clipboard")
            }

            if let domain = record.displayDomain {
                Divider()
                Button {
                    viewModel.selection = .domain(domain)
                } label: {
                    Label("Show All from \(domain)", systemImage: "globe")
                }
            }
        }
    }

    private var rowBackground: Color {
        if isSelected {
            return TraceTheme.selectionFill
        }
        if isHovered {
            return TraceTheme.hoverFill
        }
        return Color.clear
    }

    @ViewBuilder
    private var hoverActions: some View {
        HStack(spacing: 4) {
            if record.status == .present {
                RowHoverActionButton(icon: "eye", tooltip: "Quick Look (Space)") {
                    onSelect()
                    viewModel.quickLook(record)
                }
            }
            RowHoverActionButton(icon: "folder", tooltip: "Reveal in Finder (⌘R)") {
                onSelect()
                viewModel.revealInFinder(record)
            }
            if record.primaryCopyableURL != nil {
                RowHoverActionButton(icon: "doc.on.doc", tooltip: "Copy Source URL (⌘⇧C)") {
                    viewModel.copySourceURL(record)
                }
            }
            if record.reopenableWebpageURL != nil {
                RowHoverActionButton(icon: "safari", tooltip: "Reopen Original Webpage (⌘⇧O)", tint: Color.accentColor) {
                    viewModel.reopenOriginalWebpage(record)
                }
            }
        }
    }
}
