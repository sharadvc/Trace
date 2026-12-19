import AppKit
import SwiftUI
import TraceCore

/// Spotlight-inspired global quick search HUD.
struct QuickSearchView: View {
    @Bindable var viewModel: TraceViewModel
    let onDismiss: () -> Void
    let onSwitchToCommandCenter: (String) -> Void
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Large, serene Spotlight-style search header
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(Color.accentColor)

                TextField(
                    "Search downloads by website, URL, app, filename — or type > for commands…",
                    text: $viewModel.quickSearchText
                )
                .textFieldStyle(.plain)
                .font(.system(size: 16.5, weight: .regular))
                .focused($fieldFocused)
                .onChange(of: viewModel.quickSearchText) { _, newValue in
                    if newValue.hasPrefix(">") {
                        let remainder = String(newValue.dropFirst()).trimmingCharacters(in: .whitespaces)
                        viewModel.quickSearchText = ""
                        onSwitchToCommandCenter(remainder)
                    }
                }

                if !viewModel.quickSearchResults.isEmpty {
                    Text("\(viewModel.quickSearchResults.count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }

                if !viewModel.quickSearchText.isEmpty {
                    Button {
                        viewModel.quickSearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 15)

            Divider()

            // Quick discovery pills when input is empty (makes power features zero-friction)
            if viewModel.quickSearchText.isEmpty {
                HStack(spacing: 6) {
                    quickStarterChip("Today", token: "date:today")
                    quickStarterChip("PDFs", token: "type:pdf")
                    quickStarterChip("Images", token: "kind:image")
                    quickStarterChip("Missing", token: "status:missing")
                    quickStarterChip("Moved", token: "status:moved")
                    Spacer()
                    Button {
                        onSwitchToCommandCenter("")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "command")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Command Center")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.025))

                Divider()
            }

            // Split results + compact provenance preview
            if viewModel.quickSearchResults.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: viewModel.folders.isEmpty ? "folder.badge.plus" : "sparkle.magnifyingglass")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(viewModel.folders.isEmpty ? "No folders indexed yet" : "No matching downloads")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(
                        viewModel.folders.isEmpty
                            ? "Open Trace and choose a folder to begin indexing."
                            : "Try domain:github.com, app:Safari, type:pdf, or date:week"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 3) {
                                ForEach(viewModel.quickSearchResults) { record in
                                    let isSelected = (record.id == viewModel.quickSearchSelectedRecord?.id)
                                    QuickSearchRow(record: record, isSelected: isSelected)
                                        .id(record.id)
                                        .onTapGesture(count: 2) {
                                            viewModel.openFile(record)
                                            onDismiss()
                                        }
                                        .simultaneousGesture(
                                            TapGesture(count: 1).onEnded {
                                                viewModel.quickSearchSelectedId = record.id
                                            }
                                        )
                                        .onDrag {
                                            guard record.status == .present else {
                                                return NSItemProvider(object: record.filename as NSString)
                                            }
                                            return NSItemProvider(contentsOf: record.fileURL) ?? NSItemProvider(object: record.fileURL as NSURL)
                                        }
                                }
                            }
                            .padding(9)
                        }
                        .onChange(of: viewModel.quickSearchSelectedId) { _, newId in
                            if let newId {
                                proxy.scrollTo(newId, anchor: .center)
                            }
                        }
                    }
                    .frame(width: 410)

                    Divider()

                    if let selected = viewModel.quickSearchSelectedRecord {
                        QuickSearchPreviewPane(record: selected, viewModel: viewModel, onDismiss: onDismiss)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }

            Divider()

            // Crisp keyboard legend footer
            HStack(spacing: 12) {
                keyHint("⏎", "Open")
                keyHint("⌘⏎", "Reveal")
                keyHint("⌘Y", "Quick Look")
                keyHint("⌘⇧C", "Copy URL")
                keyHint("⌘⇧O", "Webpage")
                Spacer()
                keyHint("Esc", "Close")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(0.03))
        }
        .frame(width: 760, height: 500)
        .ignoresSafeArea(.all, edges: .top)
        .tint(viewModel.themeManager.colorTheme.accentOverride)
        .onAppear {
            fieldFocused = true
        }
        .onChange(of: viewModel.quickSearchFocusTrigger) { _, _ in
            fieldFocused = true
        }
    }

    @ViewBuilder
    private func keyHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4.5) {
            KeyCapBadge(text: key)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func quickStarterChip(_ label: String, token: String) -> some View {
        Button {
            viewModel.quickSearchText = token + " "
        } label: {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Color.primary.opacity(0.05), in: Capsule())
                .overlay(Capsule().strokeBorder(TraceTheme.hairlineBorder, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
    }
}

private struct QuickSearchRow: View {
    let record: FileRecord
    let isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            LazyFileThumbnailView(record: record, size: 30, cornerRadius: 6)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(record.filename)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    if let domain = record.displayDomain {
                        DomainBadgeView(domain: domain, compact: true)
                    } else {
                        Text(record.originStatus.label)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }

                    if let app = record.downloadingApp {
                        Text("· \(app)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 2) {
                if record.status != .present {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                } else {
                    Text(TraceFormatters.compactDate(record.effectiveDate))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(isSelected ? TraceTheme.selectionFill : (isHovered ? TraceTheme.hoverFill : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .strokeBorder(isSelected ? TraceTheme.selectionBorder : Color.clear, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .onHover { isHovered = $0 }
    }
}

private struct QuickSearchPreviewPane: View {
    let record: FileRecord
    let viewModel: TraceViewModel
    let onDismiss: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Spacer()
                    LazyFileThumbnailView(record: record, size: 78, cornerRadius: 11)
                        .padding(.vertical, 10)
                    Spacer()
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(TraceTheme.hairlineBorder, lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(record.filename)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        if let domain = record.displayDomain {
                            DomainBadgeView(domain: domain, compact: true)
                        }
                        if let app = record.downloadingApp {
                            AppChipView(appName: app)
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    detailLine("Kind", record.kindCategory.label)
                    detailLine("Size", TraceFormatters.fileSize(record.fileSize))
                    detailLine(record.effectiveDateSourceLabel, TraceFormatters.compactDate(record.effectiveDate))
                    detailLine("Status", "\(record.status.label) · \(record.originStatus.label)")
                }

                if let url = record.primaryCopyableURL {
                    Divider()
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Source URL")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            CopyIconButton(tooltip: "Copy Source URL") {
                                viewModel.copySourceURL(record)
                            }
                        }
                        Text(url)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.primary.opacity(0.86))
                            .lineLimit(3)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Location")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(TraceFormatters.parentDirectoryDisplay(record.currentPath))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 8) {
                    TactileActionTile(
                        title: "Reveal",
                        icon: "folder",
                        shortcutHint: "⌘⏎",
                        disabled: false
                    ) {
                        viewModel.revealInFinder(record)
                        onDismiss()
                    }

                    TactileActionTile(
                        title: "Webpage",
                        icon: "safari",
                        shortcutHint: "⌘⇧O",
                        prominent: record.reopenableWebpageURL != nil,
                        disabled: record.reopenableWebpageURL == nil
                    ) {
                        viewModel.reopenOriginalWebpage(record)
                        onDismiss()
                    }
                }
                .padding(.top, 2)
            }
            .padding(14)
        }
    }

    @ViewBuilder
    private func detailLine(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .lineLimit(1)
        }
    }
}
