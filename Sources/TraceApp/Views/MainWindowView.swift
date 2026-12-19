import SwiftUI
import TraceCore

struct MainWindowView: View {
    @Bindable var viewModel: TraceViewModel
    let onOpenQuickSearch: () -> Void
    let onOpenCommandCenter: () -> Void
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationSplitView {
            SidebarView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 220, ideal: 244, max: 290)
        } detail: {
            if viewModel.selection == .insights {
                InsightsView(viewModel: viewModel)
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    // Spacious center timeline / search column
                    VStack(spacing: 0) {
                        FilterBarView(viewModel: viewModel, searchFocused: $searchFocused)
                        Divider()

                        if let errorFolder = viewModel.currentFolderWithError, let errorText = errorFolder.lastError {
                            folderErrorBanner(folder: errorFolder, message: errorText)
                            Divider()
                        }

                        FileListView(viewModel: viewModel)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)

                    // Dedicated, zero-clipping Origin Inspector column
                    if viewModel.showInspector {
                        Divider()
                        FileInspectorView(viewModel: viewModel)
                            .frame(width: 348)
                            .frame(maxHeight: .infinity)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .tint(viewModel.themeManager.colorTheme.accentOverride)
        .navigationTitle(viewModel.currentHeaderTitle)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    viewModel.addFolderViaPanel()
                } label: {
                    Label("Add Folder", systemImage: "folder.badge.plus")
                }
                .help("Add a folder to index (⌘⇧N)")

                Button {
                    onOpenCommandCenter()
                } label: {
                    Label("Command Center", systemImage: "command")
                }
                .help("Open Command Center (⌘⇧P)")

                Button {
                    onOpenQuickSearch()
                } label: {
                    Label("Quick Search", systemImage: "sparkle.magnifyingglass")
                }
                .help("Open Spotlight Quick Search (⌘⇧Space)")

                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        viewModel.showInspector.toggle()
                    }
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .help("Toggle Origin Inspector (⌥⌘I)")
            }
        }
        .overlay(alignment: .bottom) {
            if let message = viewModel.toastMessage {
                HStack(spacing: 7) {
                    Image(systemName: viewModel.toastIcon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(message)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8.5)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.22), radius: 14, y: 5)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: viewModel.toastMessage)
        .onChange(of: viewModel.isSearchFieldFocused) { _, shouldFocus in
            if shouldFocus {
                searchFocused = true
                viewModel.isSearchFieldFocused = false
            }
        }
    }

    private var subtitleText: String {
        if viewModel.selection == .insights {
            return "\(viewModel.stats.totalFiles) indexed · \(TraceFormatters.fileSize(viewModel.insights.presentBytes))"
        }
        if viewModel.selection == .duplicates {
            let groups = viewModel.filteredDuplicateGroups.count
            return "\(groups) \(groups == 1 ? "group" : "groups") · \(TraceFormatters.fileSize(viewModel.filteredReclaimableDuplicateBytes)) reclaimable"
        }
        let count = viewModel.results.count
        let base = "\(count) \(count == 1 ? "file" : "files")"
        if viewModel.hasActiveFilters {
            return "\(base) · Filtered"
        }
        return base
    }

    @ViewBuilder
    private func folderErrorBanner(folder: IndexedFolder, message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 1) {
                Text("Access issue for \"\(folder.displayName)\"")
                    .font(.system(size: 12, weight: .semibold))
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button("Re-authorize…") {
                viewModel.reauthorizeFolder(folder)
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)

            Button("Retry") {
                viewModel.rescanFolder(id: folder.id)
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.09))
    }
}
