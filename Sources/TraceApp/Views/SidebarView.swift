import SwiftUI
import TraceCore

struct SidebarView: View {
    @Bindable var viewModel: TraceViewModel

    var body: some View {
        List(selection: $viewModel.selection) {
            Section("Library") {
                sidebarRow(
                    title: "Timeline",
                    icon: "clock.fill",
                    iconTint: .blue,
                    count: viewModel.stats.totalFiles,
                    tag: .timeline
                )
                sidebarRow(
                    title: "All Downloads",
                    icon: "arrow.down.circle.fill",
                    iconTint: .teal,
                    count: viewModel.stats.presentFiles,
                    tag: .allDownloads
                )
                sidebarRow(
                    title: "Last 7 Days",
                    icon: "calendar",
                    iconTint: .indigo,
                    count: viewModel.recentWeekCount,
                    tag: .recentWeek
                )
                if viewModel.stats.movedFiles > 0 {
                    sidebarRow(
                        title: "Moved & Renamed",
                        icon: "arrow.triangle.turn.up.right.diamond.fill",
                        iconTint: .purple,
                        count: viewModel.stats.movedFiles,
                        tag: .movedOrRenamed
                    )
                }
                if viewModel.duplicateFileCount > 0 {
                    sidebarRow(
                        title: "Duplicates",
                        icon: "doc.on.doc.fill",
                        iconTint: .pink,
                        count: viewModel.duplicateFileCount,
                        tag: .duplicates
                    )
                }
                sidebarRow(
                    title: "Insights",
                    icon: "chart.bar.xaxis",
                    iconTint: .cyan,
                    count: 0,
                    tag: .insights
                )
                sidebarRow(
                    title: "Missing Files",
                    icon: "exclamationmark.triangle.fill",
                    iconTint: viewModel.stats.missingFiles > 0 ? .orange : .secondary,
                    count: viewModel.stats.missingFiles,
                    countTint: viewModel.stats.missingFiles > 0 ? .orange : nil,
                    tag: .missingFiles
                )
                sidebarRow(
                    title: "Unknown Origin",
                    icon: "questionmark.diamond.fill",
                    iconTint: .secondary,
                    count: viewModel.stats.unknownOriginFiles,
                    tag: .unknownOrigin
                )
                if viewModel.stats.uncertainFiles > 0 {
                    sidebarRow(
                        title: "Uncertain Matches",
                        icon: "questionmark.circle.fill",
                        iconTint: .orange,
                        count: viewModel.stats.uncertainFiles,
                        countTint: .orange,
                        tag: .uncertainMatches
                    )
                }
            }

            if !viewModel.savedSearches.isEmpty {
                Section("Saved Views") {
                    ForEach(viewModel.savedSearches) { saved in
                        HStack(spacing: 8) {
                            Image(systemName: saved.icon)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 16)
                            Text(saved.name)
                                .font(.system(size: 12.5))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                        }
                        .tag(SidebarSelection.savedSearch(saved.id))
                        .contextMenu {
                            Button("Delete Saved View", role: .destructive) {
                                viewModel.removeSavedSearch(id: saved.id)
                            }
                        }
                    }
                }
            }

            if !viewModel.topDomains.isEmpty {
                Section("Websites") {
                    ForEach(viewModel.topDomains) { domain in
                        HStack(spacing: 8) {
                            DomainBadgeView(domain: domain.name, compact: true)
                            Spacer(minLength: 4)
                            countPill(domain.count)
                        }
                        .tag(SidebarSelection.domain(domain.name))
                    }
                }
            }

            if !viewModel.topApps.isEmpty {
                Section("Downloading Apps") {
                    ForEach(viewModel.topApps) { app in
                        HStack(spacing: 8) {
                            Image(systemName: AppChipView.iconForApp(app.name))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 16)
                            Text(app.name)
                                .font(.system(size: 12.5))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            countPill(app.count)
                        }
                        .tag(SidebarSelection.app(app.name))
                    }
                }
            }

            Section {
                ForEach(viewModel.folders) { folder in
                    HStack(spacing: 8) {
                        Image(systemName: folder.lastError != nil ? "folder.badge.questionmark" : "folder.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(folder.lastError != nil ? .orange : Color.accentColor.opacity(0.85))
                            .frame(width: 16)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(folder.displayName)
                                .font(.system(size: 12.5))
                                .lineLimit(1)
                            if let err = folder.lastError {
                                Text(err)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 4)

                        if let count = viewModel.folderFileCounts[folder.id] {
                            countPill(count)
                        }
                    }
                    .tag(SidebarSelection.folder(folder.id))
                    .contextMenu {
                        Button("Re-scan Folder") {
                            viewModel.rescanFolder(id: folder.id)
                        }
                        if folder.lastError != nil {
                            Button("Re-authorize Access…") {
                                viewModel.reauthorizeFolder(folder)
                            }
                        }
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([folder.url])
                        }
                        Divider()
                        Button("Remove from Index", role: .destructive) {
                            viewModel.removeFolder(id: folder.id)
                        }
                    }
                }

                Button {
                    viewModel.addFolderViaPanel()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 12.5))
                        Text("Add Folder…")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
            } header: {
                Text("Indexed Folders")
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            indexStatusFooter
        }
    }

    @ViewBuilder
    private func sidebarRow(
        title: String,
        icon: String,
        iconTint: Color,
        count: Int,
        countTint: Color? = nil,
        tag: SidebarSelection
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(iconTint)
                .frame(width: 16)
            Text(title)
                .font(.system(size: 12.5))
                .lineLimit(1)
            Spacer(minLength: 4)
            if count > 0 {
                countPill(count, tint: countTint)
            }
        }
        .tag(tag)
    }

    @ViewBuilder
    private func countPill(_ count: Int, tint: Color? = nil) -> some View {
        Text("\(count)")
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(tint ?? .secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(
                Capsule()
                    .fill((tint ?? Color.primary).opacity(tint != nil ? 0.14 : 0.06))
            )
    }

    @ViewBuilder
    private var indexStatusFooter: some View {
        VStack(alignment: .leading, spacing: 7) {
            Divider()
            if viewModel.indexingStatus.isIndexing {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Indexing \(viewModel.indexingStatus.activeFolderName ?? "folder")…")
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Button {
                            viewModel.cancelIndexing()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Cancel indexing")
                    }

                    if let total = viewModel.indexingStatus.totalEstimate, total > 0 {
                        ProgressView(value: Double(viewModel.indexingStatus.scannedCount), total: Double(total))
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                        Text("\(viewModel.indexingStatus.scannedCount) of \(total) files")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(spacing: 7) {
                    Circle()
                        .fill(viewModel.folders.isEmpty ? Color.secondary.opacity(0.35) : Color.green.opacity(0.85))
                        .frame(width: 6.5, height: 6.5)

                    VStack(alignment: .leading, spacing: 0.5) {
                        Text(viewModel.folders.isEmpty ? "Ready to index" : "\(viewModel.stats.totalFiles) files · Local only")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let summary = viewModel.indexingStatus.lastSummary, !viewModel.folders.isEmpty {
                            Text(summary)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    Button {
                        viewModel.rescanAll()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.folders.isEmpty)
                    .help("Re-scan all indexed folders (⌘⇧R)")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .padding(.top, 2)
        .background(.bar)
    }
}
