import SwiftUI

struct CommandCenterView: View {
    @Bindable var state: CommandCenterState
    let viewModel: TraceViewModel
    let onOpenQuickSearch: () -> Void
    let onOpenSettings: () -> Void
    let onDismiss: () -> Void

    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Header bar with command prompt glyph
            HStack(spacing: 11) {
                Image(systemName: "command")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                TextField("Type a command, action, website, or filter…", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .regular))
                    .focused($fieldFocused)

                if !state.query.isEmpty {
                    Button {
                        state.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else if let rec = viewModel.selectedRecord {
                    HStack(spacing: 4) {
                        Image(systemName: rec.kindCategory.systemImage)
                            .font(.system(size: 10))
                        Text(rec.filename)
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .frame(maxWidth: 180)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider()

            // Fuzzy-filtered categorized command list
            if state.sections.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "command")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("No matching commands")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Try \"export\", \"reopen\", \"missing\", \"rescan\", or a website name.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(state.sections) { section in
                                Text(section.category.rawValue.uppercased())
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                    .tracking(0.6)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 9)
                                    .padding(.bottom, 3)

                                ForEach(section.items) { item in
                                    let isSelected = (item.id == state.selectedItem?.id)
                                    CommandRowView(item: item, isSelected: isSelected)
                                        .id(item.id)
                                        .onTapGesture {
                                            onDismiss()
                                            item.action()
                                        }
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                    }
                    .onChange(of: state.selectedCommandId) { _, newId in
                        if let newId {
                            proxy.scrollTo(newId, anchor: .center)
                        }
                    }
                }
            }

            Divider()

            // Crisp footer legend
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    KeyCapBadge(text: "↑↓")
                    Text("Navigate")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    KeyCapBadge(text: "⏎")
                    Text("Run Command")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(state.flatItems.count) commands")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
                HStack(spacing: 4) {
                    KeyCapBadge(text: "Esc")
                    Text("Close")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8.5)
            .background(Color.primary.opacity(0.03))
        }
        .frame(width: 640, height: 450)
        .ignoresSafeArea(.all, edges: .top)
        .tint(viewModel.themeManager.colorTheme.accentOverride)
        .onAppear {
            fieldFocused = true
        }
        .onChange(of: state.focusTrigger) { _, _ in
            fieldFocused = true
        }
        .onChange(of: state.query) { _, _ in
            state.applyFilter()
        }
    }
}

private struct CommandRowView: View {
    let item: CommandItem
    let isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: item.icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isSelected ? Color.accentColor : item.tint)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill((isSelected ? Color.accentColor : item.tint).opacity(0.14))
                )

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)

            if let shortcut = item.shortcut {
                KeyCapBadge(text: shortcut)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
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
