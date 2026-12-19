import SwiftUI
import TraceCore

struct FileInspectorView: View {
    @Bindable var viewModel: TraceViewModel
    @State private var showIdentityDetails = false
    @State private var isPreviewHovered = false

    var body: some View {
        Group {
            if viewModel.selectedRecords.count > 1 {
                multiSelectionInspector(records: viewModel.selectedRecords)
            } else if let record = viewModel.selectedRecord {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        heroPreviewHeader(record)
                        actionStrip(record)

                        if record.originStatus == .uncertain {
                            uncertainBanner(record)
                        }
                        if record.status != .present {
                            absenceBanner(record)
                        }
                        if let archive = viewModel.archiveOriginLink {
                            archiveOriginBanner(archive)
                        }

                        originSection(record)
                        if !viewModel.extractedArchiveChildren.isEmpty {
                            extractedChildrenSection(viewModel.extractedArchiveChildren)
                        }
                        if !record.finderTags.isEmpty || (record.finderComment != nil && !record.finderComment!.isEmpty) {
                            finderMetadataSection(record)
                        }
                        timestampsSection(record)
                        locationSection(record)
                        historySection
                        identityDisclosure(record)

                        Button {
                            viewModel.copyProvenanceSummary(record)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "list.bullet.clipboard")
                                    .font(.system(size: 11.5))
                                Text("Copy Full Provenance Summary")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(TraceTheme.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .strokeBorder(TraceTheme.hairlineBorder, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("No Download Selected")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Select any item to inspect its source URL, downloading app, and full path history.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 230)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            }
        }
        .background(TraceTheme.inspectorBackground)
    }

    // MARK: - Multi-Selection Batch Inspector

    @ViewBuilder
    private func multiSelectionInspector(records: [FileRecord]) -> some View {
        let totalSize = records.reduce(Int64(0)) { $0 + $1.fileSize }
        let presentCount = records.filter { $0.status == .present }.count
        let verifiedCount = records.filter { $0.originStatus == .verified }.count
        let domains = Array(Set(records.compactMap(\.displayDomain))).sorted()
        let apps = Array(Set(records.compactMap(\.downloadingApp))).sorted()

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.doc.fill")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Color.accentColor)
                    Text("\(records.count) Downloads Selected")
                        .font(.system(size: 15.5, weight: .semibold))
                    Text("\(TraceFormatters.fileSize(totalSize)) total · \(presentCount) present · \(verifiedCount) verified origins")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(TraceTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(TraceTheme.hairlineBorder, lineWidth: 1)
                )

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        TactileActionTile(title: "Reveal All", icon: "folder", shortcutHint: "⌘R", disabled: presentCount == 0) {
                            viewModel.revealSelectedInFinder()
                        }
                        TactileActionTile(title: "Copy URLs", icon: "doc.on.doc", shortcutHint: "⌘⇧C", disabled: records.compactMap(\.primaryCopyableURL).isEmpty) {
                            viewModel.copySelectedSourceURLs()
                        }
                    }
                    HStack(spacing: 8) {
                        TactileActionTile(title: "Export CSV", icon: "tablecells", shortcutHint: nil, prominent: true) {
                            viewModel.exportRecords(records, format: .csv)
                        }
                        TactileActionTile(title: "Export JSON", icon: "curlybraces", shortcutHint: nil) {
                            viewModel.exportRecords(records, format: .json)
                        }
                    }
                }

                if !domains.isEmpty {
                    InspectorSectionCard(title: "Websites in Selection", icon: "globe") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(domains.prefix(8), id: \.self) { dom in
                                DomainBadgeView(domain: dom, compact: true)
                            }
                            if domains.count > 8 {
                                Text("+\(domains.count - 8) more domains")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }

                if !apps.isEmpty {
                    InspectorSectionCard(title: "Downloading Apps", icon: "arrow.down.app") {
                        HStack(spacing: 6) {
                            ForEach(apps.prefix(5), id: \.self) { app in
                                AppChipView(appName: app)
                            }
                        }
                    }
                }

                Button("Clear Multi-Selection") {
                    viewModel.clearMultiSelection()
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
            }
            .padding(16)
        }
    }

    // MARK: - Rich Hero Preview Stage

    @ViewBuilder
    private func heroPreviewHeader(_ record: FileRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                HStack {
                    Spacer()
                    LazyFileThumbnailView(record: record, size: 96, cornerRadius: 11)
                        .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
                        .padding(.vertical, 18)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .background(
                    LinearGradient(
                        colors: [
                            Color.primary.opacity(0.055),
                            Color.primary.opacity(0.02)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(TraceTheme.hairlineBorder, lineWidth: 1)
                )
                .onDrag {
                    guard record.status == .present else {
                        return NSItemProvider(object: record.filename as NSString)
                    }
                    return NSItemProvider(contentsOf: record.fileURL) ?? NSItemProvider(object: record.fileURL as NSURL)
                }
                .onTapGesture(count: 2) {
                    if record.status == .present {
                        viewModel.quickLook(record)
                    }
                }

                if record.status == .present && isPreviewHovered {
                    HStack(spacing: 4) {
                        Image(systemName: "hand.draw")
                            .font(.system(size: 9.5))
                        Text("Drag out · Double-click to preview")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(.regularMaterial, in: Capsule())
                    .padding(8)
                    .transition(.opacity)
                }
            }
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isPreviewHovered = hovering
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(record.filename)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(3)
                    .textSelection(.enabled)

                HStack(spacing: 6) {
                    Label(record.kindCategory.label, systemImage: record.kindCategory.systemImage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(TraceFormatters.fileSize(record.fileSize))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    if !record.fileExtension.isEmpty {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(record.fileExtension.uppercased())
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }

                HStack(spacing: 6) {
                    originStatusBadge(record.originStatus)
                    if record.status != .present {
                        StatusBadgeView(
                            label: record.status.label,
                            icon: record.status == .volumeOffline ? "eject.fill" : "exclamationmark.triangle.fill",
                            tint: record.status == .volumeOffline ? .purple : .orange
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func actionStrip(_ record: FileRecord) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TactileActionTile(
                    title: "Quick Look",
                    icon: "eye",
                    shortcutHint: "Space",
                    disabled: record.status != .present
                ) {
                    viewModel.quickLook(record)
                }

                TactileActionTile(
                    title: "Reveal",
                    icon: "folder",
                    shortcutHint: "⌘R",
                    disabled: false
                ) {
                    viewModel.revealInFinder(record)
                }
            }

            HStack(spacing: 8) {
                TactileActionTile(
                    title: "Copy URL",
                    icon: "doc.on.doc",
                    shortcutHint: "⌘⇧C",
                    disabled: record.primaryCopyableURL == nil
                ) {
                    viewModel.copySourceURL(record)
                }

                TactileActionTile(
                    title: "Open Webpage",
                    icon: "safari",
                    shortcutHint: "⌘⇧O",
                    prominent: record.reopenableWebpageURL != nil,
                    disabled: record.reopenableWebpageURL == nil
                ) {
                    viewModel.reopenOriginalWebpage(record)
                }
            }
        }
    }

    // MARK: - Banners

    @ViewBuilder
    private func uncertainBanner(_ record: FileRecord) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Uncertain Identity Match", systemImage: "questionmark.circle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.orange)

            Text(record.uncertainReason ?? "This file matches the content fingerprint of a previously tracked file, but filesystem identity changed. Trace never silently conflates provenance.")
                .font(.system(size: 11.5))
                .foregroundStyle(.primary.opacity(0.85))
                .lineSpacing(1.5)

            if let candidate = viewModel.uncertainCandidateRecord {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Candidate origin: \(candidate.displayDomain ?? candidate.downloadingApp ?? "Recorded download")")
                        .font(.system(size: 11, weight: .semibold))
                    if let url = candidate.primaryCopyableURL {
                        Text(url)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            HStack(spacing: 8) {
                Button("Confirm Same File") {
                    viewModel.confirmUncertainMatch(record)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Dismiss Match") {
                    viewModel.dismissUncertainMatch(record)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(13)
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func absenceBanner(_ record: FileRecord) -> some View {
        let isOffline = record.status == .volumeOffline
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isOffline ? "eject.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isOffline ? .purple : .orange)
                .font(.system(size: 14))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(isOffline ? "Volume Currently Disconnected" : "File Missing on Disk")
                    .font(.system(size: 12, weight: .semibold))
                Text(
                    isOffline
                        ? "This file resides on an unmounted volume. Provenance is preserved and reconciles automatically when reconnected."
                        : "This file was deleted or moved outside indexed folders. Its origin metadata is preserved so you can reopen the source webpage."
                )
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineSpacing(1.5)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((isOffline ? Color.purple : Color.orange).opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder((isOffline ? Color.purple : Color.orange).opacity(0.24), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func archiveOriginBanner(_ archive: FileRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Extracted From Archive", systemImage: "doc.zipper")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.cyan)

            Text("Shares the exact macOS Quarantine Event ID with \"\(archive.filename)\", which was downloaded from \(archive.displayDomain ?? archive.downloadingApp ?? "a recorded source").")
                .font(.system(size: 11.5))
                .foregroundStyle(.primary.opacity(0.86))
                .lineSpacing(1.4)

            HStack(spacing: 8) {
                Button("Inspect Archive") {
                    viewModel.jumpToFile(id: archive.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if archive.reopenableWebpageURL != nil {
                    Button("Reopen Webpage") {
                        viewModel.reopenOriginalWebpage(archive)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cyan.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.cyan.opacity(0.28), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func extractedChildrenSection(_ children: [FileRecord]) -> some View {
        InspectorSectionCard(title: "Extracted Files (\(children.count))", icon: "archivebox") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(children.prefix(8)) { child in
                    Button {
                        viewModel.jumpToFile(id: child.id)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: child.kindCategory.systemImage)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Text(child.filename)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if children.count > 8 {
                    Text("+\(children.count - 8) more extracted files sharing this quarantine ID")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    @ViewBuilder
    private func finderMetadataSection(_ record: FileRecord) -> some View {
        InspectorSectionCard(title: "Finder Tags & Notes", icon: "tag") {
            VStack(alignment: .leading, spacing: 8) {
                if !record.finderTags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(record.finderTags, id: \.self) { tag in
                            Button {
                                viewModel.searchText = "tag:\"\(tag)\""
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(Color.accentColor)
                                        .frame(width: 6, height: 6)
                                    Text(tag)
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if let comment = record.finderComment, !comment.isEmpty {
                    Text(comment)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineSpacing(1.5)
                }
            }
        }
    }

    // MARK: - Provenance Sections

    @ViewBuilder
    private func originSection(_ record: FileRecord) -> some View {
        InspectorSectionCard(title: "Download Origin", icon: "globe") {
            if record.originStatus == .unknown {
                Text("No Spotlight source URL or quarantine attribute was found on this file. Trace never fabricates download provenance.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineSpacing(1.5)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if let domain = record.displayDomain {
                        labeledRow("Website") {
                            Button {
                                viewModel.selection = .domain(domain)
                            } label: {
                                DomainBadgeView(domain: domain)
                            }
                            .buttonStyle(.plain)
                            .help("Filter all downloads from \(domain)")
                        }
                    }

                    if let app = record.downloadingApp {
                        labeledRow("Downloaded By") {
                            Button {
                                viewModel.selection = .app(app)
                            } label: {
                                AppChipView(appName: app)
                            }
                            .buttonStyle(.plain)
                            .help("Filter all downloads from \(app)")
                        }
                    }

                    if let ref = record.referrerURL, !ref.isEmpty {
                        Divider()
                        urlRow(label: "Original Webpage", urlString: ref)
                    }

                    if let src = record.sourceURL, !src.isEmpty, src != record.referrerURL {
                        Divider()
                        urlRow(label: "Direct Download URL", urlString: src)
                    }

                    if let flags = record.quarantineFlags {
                        Divider()
                        labeledRow("Quarantine Flags") {
                            Text(flags)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func timestampsSection(_ record: FileRecord) -> some View {
        InspectorSectionCard(title: "Timestamps", icon: "clock") {
            VStack(alignment: .leading, spacing: 6.5) {
                if let d = record.downloadedDate {
                    timestampRow("Downloaded", date: d, emphasize: true)
                }
                if let d = record.quarantineDate {
                    timestampRow("Quarantined", date: d, emphasize: record.downloadedDate == nil)
                }
                if let d = record.addedDate {
                    timestampRow("Date Added", date: d)
                }
                if let d = record.createdDate {
                    timestampRow("Created", date: d)
                }
                if let d = record.modifiedDate {
                    timestampRow("Modified", date: d)
                }
                timestampRow("First Indexed", date: record.firstIndexedAt)
            }
        }
    }

    @ViewBuilder
    private func locationSection(_ record: FileRecord) -> some View {
        InspectorSectionCard(title: "Location", icon: "folder") {
            VStack(alignment: .leading, spacing: 9) {
                pathRow(label: "Current Path", path: record.currentPath, primary: true)

                if record.hasMovedOrRenamed {
                    Divider()
                    pathRow(label: "Original Indexed Path", path: record.originalPath, primary: false)
                }

                if record.isSymlink, let target = record.symlinkTarget {
                    Divider()
                    pathRow(label: "Symlink Target", path: target, primary: false)
                }
            }
        }
    }

    // MARK: - Connected Vertical Origin & Path History Timeline

    @ViewBuilder
    private var historySection: some View {
        if !viewModel.selectedHistory.isEmpty {
            InspectorSectionCard(title: "Origin & Path History", icon: "point.topleft.down.curvedto.point.bottomright.up") {
                VStack(alignment: .leading, spacing: 0) {
                    let events = viewModel.selectedHistory
                    ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                        let isLast = (index == events.count - 1)
                        HStack(alignment: .top, spacing: 10) {
                            // Vertical timeline rail + node dot
                            VStack(spacing: 0) {
                                ZStack {
                                    Circle()
                                        .fill(eventTint(event.eventType).opacity(0.18))
                                        .frame(width: 20, height: 20)
                                    Image(systemName: event.eventType.systemImage)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(eventTint(event.eventType))
                                }

                                if !isLast {
                                    Rectangle()
                                        .fill(Color.primary.opacity(0.10))
                                        .frame(width: 1.5)
                                        .frame(maxHeight: .infinity)
                                        .padding(.vertical, 2)
                                }
                            }
                            .frame(width: 20)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(event.eventType.label)
                                        .font(.system(size: 12, weight: .medium))
                                    Spacer(minLength: 6)
                                    Text(TraceFormatters.compactDate(event.occurredAt))
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }

                                if let oldPath = event.oldPath, let newPath = event.newPath, oldPath != newPath {
                                    let oldName = URL(fileURLWithPath: oldPath).lastPathComponent
                                    let newName = URL(fileURLWithPath: newPath).lastPathComponent
                                    let label = oldName == newName
                                        ? "\(TraceFormatters.parentDirectoryDisplay(oldPath)) → \(TraceFormatters.parentDirectoryDisplay(newPath))"
                                        : "\(oldName) → \(newName)"

                                    Text(label)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.primary.opacity(0.82))
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 3)
                                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                }

                                if let detail = event.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineSpacing(1.2)
                                }
                            }
                            .padding(.bottom, isLast ? 0 : 12)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func identityDisclosure(_ record: FileRecord) -> some View {
        DisclosureGroup(isExpanded: $showIdentityDetails) {
            VStack(alignment: .leading, spacing: 6) {
                monoKeyValue("Confidence", record.identityConfidence.label)
                if let uti = record.uti { monoKeyValue("UTI", uti) }
                if let vol = record.volumeUUID { monoKeyValue("Volume", vol) }
                if let ino = record.inode { monoKeyValue("Inode", "\(ino)") }
                if let doc = record.documentId { monoKeyValue("Doc ID", "\(doc)") }
                if let q = record.quarantineUUID { monoKeyValue("Quarantine", q) }
                if let h = record.partialHash { monoKeyValue("Fingerprint", h) }
            }
            .padding(.top, 8)
        } label: {
            Label("Filesystem Identity", systemImage: "cpu")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(TraceTheme.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(TraceTheme.hairlineBorder, lineWidth: 1)
        )
    }

    // MARK: - Sub-row Helpers

    @ViewBuilder
    private func labeledRow<Content: View>(_ label: String, @ViewBuilder value: () -> Content) -> some View {
        HStack(alignment: .center) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            value()
        }
    }

    @ViewBuilder
    private func urlRow(label: String, urlString: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                CopyIconButton(tooltip: "Copy \(label)") {
                    viewModel.copyText(urlString, label: label.lowercased())
                }
                if let url = URL(string: urlString), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("Open in browser")
                }
            }
            Text(urlString)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.88))
                .lineLimit(3)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func pathRow(label: String, path: String, primary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                CopyIconButton(tooltip: "Copy \(label)") {
                    viewModel.copyText(path, label: label.lowercased())
                }
            }
            Text(path)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(primary ? Color.primary.opacity(0.9) : Color.secondary)
                .textSelection(.enabled)
                .lineLimit(4)
        }
    }

    @ViewBuilder
    private func timestampRow(_ label: String, date: Date, emphasize: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11.5, weight: emphasize ? .medium : .regular))
                .foregroundStyle(emphasize ? Color.primary.opacity(0.88) : Color.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(TraceFormatters.fullDate(date))
                .font(.system(size: 11.5, weight: emphasize ? .medium : .regular).monospacedDigit())
                .foregroundStyle(emphasize ? Color.primary : Color.primary.opacity(0.84))
                .lineLimit(1)
                .minimumScaleFactor(0.9)
        }
        .help(TraceFormatters.exactDateWithSeconds(date))
    }

    @ViewBuilder
    private func monoKeyValue(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(key)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .frame(width: 78, alignment: .leading)
            Text(value)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func originStatusBadge(_ status: OriginStatus) -> some View {
        switch status {
        case .verified:
            StatusBadgeView(label: "Verified Origin", icon: "checkmark.seal.fill", tint: .green)
        case .quarantineOnly:
            StatusBadgeView(label: "App Only", icon: "app.badge.checkmark", tint: .blue)
        case .unknown:
            StatusBadgeView(label: "Unknown Origin", icon: "questionmark.diamond", tint: .secondary)
        case .uncertain:
            StatusBadgeView(label: "Uncertain Match", icon: "questionmark.circle.fill", tint: .orange)
        }
    }

    private func eventTint(_ type: HistoryEventType) -> Color {
        switch type {
        case .indexed, .reappeared, .confirmedIdentity: return .green
        case .renamed, .moved, .replacedAtomic: return .blue
        case .missing, .uncertainMatch: return .orange
        case .volumeOffline: return .purple
        case .dismissedMatch: return .secondary
        }
    }
}
