import SwiftUI
import TraceCore

struct SettingsView: View {
    @Bindable var viewModel: TraceViewModel
    @State private var newRulePattern = ""
    @State private var newRuleKind: ExclusionRuleKind = .folderName
    @State private var showDeleteConfirm = false

    var body: some View {
        TabView {
            foldersTab
                .tabItem { Label("Folders", systemImage: "folder") }

            appearanceTab
                .tabItem { Label("Appearance", systemImage: "paintpalette") }

            exclusionsTab
                .tabItem { Label("Exclusions", systemImage: "eye.slash") }

            privacyTab
                .tabItem { Label("Privacy & Index", systemImage: "lock.shield") }
        }
        .tint(viewModel.themeManager.colorTheme.accentOverride)
        .padding(20)
        .frame(width: 620, height: 470)
    }

    // MARK: - Folders Tab

    @ViewBuilder
    private var foldersTab: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text("Indexed Folders")
                        .font(.system(size: 14.5, weight: .semibold))
                    Text("Accessed read-only via macOS bookmarks and watched incrementally with FSEvents.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    viewModel.addFolderViaPanel()
                } label: {
                    Label("Add Folder…", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }

            List {
                if viewModel.folders.isEmpty {
                    VStack(spacing: 6) {
                        Text("No folders indexed yet")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("Click \"Add Folder…\" to select Downloads or any project directory.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                } else {
                    ForEach(viewModel.folders) { folder in
                        HStack(spacing: 10) {
                            Image(systemName: folder.lastError != nil ? "folder.badge.questionmark" : "folder.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(folder.lastError != nil ? .orange : Color.accentColor)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(folder.displayName)
                                    .font(.system(size: 12.5, weight: .medium))
                                Text(folder.path)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if let err = folder.lastError {
                                    Text(err)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.orange)
                                } else if let last = folder.lastScanAt {
                                    Text("Scanned \(TraceFormatters.compactDate(last)) · \(viewModel.folderFileCounts[folder.id] ?? 0) files")
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }

                            Spacer()

                            if folder.lastError != nil {
                                Button("Re-authorize…") {
                                    viewModel.reauthorizeFolder(folder)
                                }
                                .controlSize(.small)
                                .buttonStyle(.borderedProminent)
                            } else {
                                Button("Re-scan") {
                                    viewModel.rescanFolder(id: folder.id)
                                }
                                .controlSize(.small)
                            }

                            Button(role: .destructive) {
                                viewModel.removeFolder(id: folder.id)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("Remove folder from index")
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Toggle("Global Quick Search shortcut", isOn: $viewModel.globalHotKeyEnabled)
                        .font(.system(size: 12.5))
                    KeyCapBadge(text: "⌘⇧Space")
                    Spacer()
                }

                HStack {
                    Toggle("Launch Trace at Login", isOn: Binding(
                        get: { viewModel.launchAtLoginEnabled },
                        set: { viewModel.setLaunchAtLogin($0) }
                    ))
                    .font(.system(size: 12.5))
                    Spacer()
                }

                if let note = viewModel.launchAtLoginStatusNote {
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .onAppear {
                viewModel.refreshLaunchAtLoginStatus()
            }
        }
    }

    // MARK: - Appearance & Theme Tab

    @ViewBuilder
    private var appearanceTab: some View {
        let manager = viewModel.themeManager

        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Appearance & Theme")
                    .font(.system(size: 14.5, weight: .semibold))
                Text("Switch appearance and accent theme instantly. Also available in Command Center (⌘⇧P).")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            // System / Light / Dark picker
            VStack(alignment: .leading, spacing: 8) {
                Text("APPEARANCE")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.55)

                HStack(spacing: 10) {
                    ForEach(TraceAppearanceMode.allCases) { mode in
                        let selected = (manager.appearance == mode)
                        Button {
                            manager.appearance = mode
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: mode.icon)
                                    .font(.system(size: 12.5, weight: .medium))
                                Text(mode.label)
                                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            }
                            .foregroundStyle(selected ? Color.accentColor : .primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(selected ? TraceTheme.selectionFill : TraceTheme.cardBackground)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(selected ? TraceTheme.selectionBorder : TraceTheme.hairlineBorder, lineWidth: selected ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Curated color themes grid
            VStack(alignment: .leading, spacing: 8) {
                Text("ACCENT THEME")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.55)

                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                ], spacing: 10) {
                    ForEach(TraceColorTheme.allCases) { theme in
                        let selected = (manager.colorTheme == theme)
                        Button {
                            manager.colorTheme = theme
                            viewModel.showToast("Theme set to \(theme.label)", icon: "paintpalette.fill")
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(theme.swatchColor.gradient)
                                    .frame(width: 22, height: 22)
                                    .overlay(
                                        Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1)
                                    )
                                    .overlay {
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }

                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(theme.label)
                                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(.primary)
                                    Text(theme.subtitle)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(11)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? TraceTheme.selectionFill : TraceTheme.cardBackground)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(selected ? TraceTheme.selectionBorder : TraceTheme.hairlineBorder, lineWidth: selected ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer()
        }
    }

    // MARK: - Exclusions Tab

    @ViewBuilder
    private var exclusionsTab: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text("Folder & File Exclusions")
                        .font(.system(size: 14.5, weight: .semibold))
                    Text("Matching subfolders and in-progress download files are skipped during scans and FSEvents.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Exclude Folder…") {
                    viewModel.addExcludedFolderViaPanel()
                }
            }

            HStack(spacing: 8) {
                Picker("", selection: $newRuleKind) {
                    ForEach(ExclusionRuleKind.allCases, id: \.self) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .labelsHidden()
                .frame(width: 122)

                TextField("e.g. build, .tmp, or /path/to/skip", text: $newRulePattern)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addCurrentRule)

                Button("Add", action: addCurrentRule)
                    .disabled(newRulePattern.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            List {
                ForEach(viewModel.exclusionRules) { rule in
                    HStack(spacing: 10) {
                        Text(rule.kind.label)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                            .frame(width: 92, alignment: .leading)

                        Text(rule.pattern)
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer()

                        Button(role: .destructive) {
                            viewModel.removeExclusionRule(id: rule.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove exclusion rule")
                    }
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
        }
    }

    // MARK: - Privacy & Index Tab

    @ViewBuilder
    private var privacyTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.green)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Local-Only & Read-Only Privacy Guarantee")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Trace stores its SQLite index exclusively on this Mac. It never writes to your indexed files, makes zero background network requests, requires no accounts, and collects no telemetry.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineSpacing(1.5)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.green.opacity(0.22), lineWidth: 1)
            )

            InspectorSectionCard(title: "Index Diagnostics", icon: "chart.bar.doc.horizontal") {
                VStack(alignment: .leading, spacing: 7) {
                    diagRow("Tracked Files", "\(viewModel.stats.totalFiles) total (\(viewModel.stats.presentFiles) present · \(viewModel.stats.missingFiles) missing)")
                    diagRow("Origin Coverage", "\(viewModel.stats.verifiedOriginFiles) verified · \(viewModel.stats.quarantineOnlyFiles) app-only · \(viewModel.stats.unknownOriginFiles) unknown · \(viewModel.stats.uncertainFiles) uncertain")
                    diagRow("Websites & Apps", "\(viewModel.stats.domainCount) domains · \(viewModel.stats.appCount) downloading apps")
                    diagRow("Database Size", TraceFormatters.fileSize(viewModel.stats.databaseBytes))
                    diagRow("Storage Path", viewModel.database.databasePath)
                }
            }

            Spacer()

            HStack {
                Button {
                    viewModel.rescanAll()
                } label: {
                    Label("Re-scan All Folders", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.folders.isEmpty || viewModel.indexingStatus.isIndexing)

                Spacer()

                Button("Delete Index…", role: .destructive) {
                    showDeleteConfirm = true
                }
            }
        }
        .confirmationDialog(
            "Delete Trace Index?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Index Data (Keep Folder List)", role: .destructive) {
                viewModel.deleteIndex(removeFolders: false)
            }
            Button("Delete Index & Remove All Folders", role: .destructive) {
                viewModel.deleteIndex(removeFolders: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently erases Trace's local SQLite origin history database. Your actual files on disk are never touched.")
        }
    }

    private func addCurrentRule() {
        viewModel.addExclusionRule(pattern: newRulePattern, kind: newRuleKind)
        newRulePattern = ""
    }

    @ViewBuilder
    private func diagRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 112, alignment: .leading)
            Text(value)
                .font(.system(size: 11.5, design: label == "Storage Path" ? .monospaced : .default).monospacedDigit())
                .lineLimit(2)
                .textSelection(.enabled)
            Spacer()
        }
    }
}
