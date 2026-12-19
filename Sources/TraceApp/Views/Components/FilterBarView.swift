import SwiftUI
import TraceCore

struct FilterBarView: View {
    @Bindable var viewModel: TraceViewModel
    @FocusState.Binding var searchFocused: Bool
    @State private var showSyntaxHelp = false
    @State private var showSaveViewPopover = false
    @State private var savedViewName = ""

    var body: some View {
        VStack(spacing: 10) {
            // Sculpted Spotlight-inspired search field
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(searchFocused ? Color.accentColor : .secondary)

                TextField(
                    "Search domain, URL, app, filename, or type:pdf…",
                    text: $viewModel.searchText
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .focused($searchFocused)
                .onSubmit {
                    if let rec = viewModel.selectedRecord {
                        viewModel.openFile(rec)
                    }
                }

                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                } else if !searchFocused {
                    KeyCapBadge(text: "⌘K")
                }

                Button {
                    showSyntaxHelp.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(showSyntaxHelp ? Color.accentColor : .secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(showSyntaxHelp ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help("Search filter syntax")
                .popover(isPresented: $showSyntaxHelp, arrowEdge: .bottom) {
                    SearchSyntaxHelpView { snippet in
                        if viewModel.searchText.isEmpty {
                            viewModel.searchText = snippet
                        } else {
                            viewModel.searchText += " " + snippet
                        }
                        showSyntaxHelp = false
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                    .fill(TraceTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                    .strokeBorder(
                        searchFocused ? Color.accentColor.opacity(0.65) : TraceTheme.hairlineBorder,
                        lineWidth: searchFocused ? 1.5 : 1
                    )
            )
            .animation(.easeOut(duration: 0.14), value: searchFocused)

            // Crisp pill-wrapped filter controls (styled outside Menu so macOS never strips pill chrome)
            HStack(spacing: 8) {
                pillMenuContainer(isActive: viewModel.datePreset != .any) {
                    Menu {
                        ForEach(DateFilterPreset.allCases) { preset in
                            Button {
                                viewModel.datePreset = preset
                            } label: {
                                HStack {
                                    Text(preset.label)
                                    if viewModel.datePreset == preset {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "calendar")
                                .font(.system(size: 11, weight: .medium))
                            Text(viewModel.datePreset == .any ? "Date" : viewModel.datePreset.label)
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(viewModel.datePreset != .any ? Color.accentColor : .primary.opacity(0.84))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                pillMenuContainer(isActive: viewModel.kindFilter != nil) {
                    Menu {
                        Button("All Types") { viewModel.kindFilter = nil }
                        Divider()
                        ForEach(FileKindCategory.allCases) { kind in
                            Button {
                                viewModel.kindFilter = kind
                            } label: {
                                Label(kind.label, systemImage: kind.systemImage)
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: viewModel.kindFilter?.systemImage ?? "doc")
                                .font(.system(size: 11, weight: .medium))
                            Text(viewModel.kindFilter?.label ?? "Type")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(viewModel.kindFilter != nil ? Color.accentColor : .primary.opacity(0.84))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                pillMenuContainer(isActive: viewModel.originFilter != nil) {
                    Menu {
                        Button("All Origins") { viewModel.originFilter = nil }
                        Divider()
                        ForEach(OriginStatus.allCases, id: \.self) { status in
                            Button {
                                viewModel.originFilter = status
                            } label: {
                                HStack {
                                    Text(status.label)
                                    if viewModel.originFilter == status {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.shield")
                                .font(.system(size: 11, weight: .medium))
                            Text(viewModel.originFilter?.label ?? "Origin")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(viewModel.originFilter != nil ? Color.accentColor : .primary.opacity(0.84))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                if viewModel.hasActiveFilters {
                    Button {
                        savedViewName = suggestedSavedViewName()
                        showSaveViewPopover.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bookmark.badge.plus")
                                .font(.system(size: 10.5, weight: .medium))
                            Text("Save View")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4.5)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showSaveViewPopover, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Save Smart View")
                                .font(.system(size: 13, weight: .semibold))
                            TextField("View name (e.g. ChatGPT PDFs)", text: $savedViewName)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { commitSavedView() }
                            HStack {
                                Spacer()
                                Button("Cancel") { showSaveViewPopover = false }
                                    .controlSize(.small)
                                Button("Save") { commitSavedView() }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .disabled(savedViewName.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }
                        .padding(14)
                        .frame(width: 260)
                    }

                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            viewModel.clearAllFilters()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                            Text("Reset")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4.5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }

                Spacer(minLength: 8)

                pillMenuContainer(isActive: false) {
                    Menu {
                        ForEach(FileSortOrder.allCases, id: \.self) { order in
                            Button {
                                viewModel.sortOrder = order
                            } label: {
                                HStack {
                                    Text(order.label)
                                    if viewModel.sortOrder == order {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4.5) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 10.5, weight: .medium))
                            Text(viewModel.sortOrder.label)
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func suggestedSavedViewName() -> String {
        var parts: [String] = []
        if !viewModel.searchText.isEmpty { parts.append(viewModel.searchText) }
        if let kind = viewModel.kindFilter { parts.append(kind.label) }
        if let orig = viewModel.originFilter { parts.append(orig.label) }
        if viewModel.datePreset != .any { parts.append(viewModel.datePreset.label) }
        return parts.isEmpty ? "Custom View" : parts.joined(separator: " · ")
    }

    private func commitSavedView() {
        viewModel.saveCurrentSearch(name: savedViewName)
        showSaveViewPopover = false
        savedViewName = ""
    }

    @ViewBuilder
    private func pillMenuContainer<Content: View>(isActive: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isActive ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isActive ? Color.accentColor.opacity(0.35) : TraceTheme.hairlineBorder, lineWidth: 0.75)
            )
    }
}

private struct SearchSyntaxHelpView: View {
    let onInsert: (String) -> Void

    private let examples: [(token: String, description: String)] = [
        ("domain:github.com", "Filter by source or download website"),
        ("app:Safari", "Filter by downloading app (quote names with spaces)"),
        ("type:pdf", "Match extension or kind (image, archive, code, dmg…)"),
        ("tag:Work", "Filter by macOS Finder tag name"),
        ("date:today", "Presets: today, yesterday, week, month, year"),
        ("after:7d", "Relative or ISO date (from:2026-01-01, before:…)"),
        ("status:moved", "Presence/origin: missing, moved, unknown, uncertain")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Search Operators")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("Click to insert")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Divider()

            ForEach(examples, id: \.token) { ex in
                Button {
                    onInsert(ex.token)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(ex.token)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 134, alignment: .leading)
                        Text(ex.description)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary.opacity(0.88))
                        Spacer()
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 7)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(15)
        .frame(width: 440)
    }
}
