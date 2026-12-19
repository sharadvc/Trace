import AppKit
import SwiftUI

/// Cohesive, restrained macOS-native visual tokens and micro-interaction primitives.
/// Calibrated for generous breathing room, crisp contrast in Light & Dark modes, and zero visual clutter.
enum TraceTheme {
    static let cornerRadiusSM: CGFloat = 6
    static let cornerRadiusMD: CGFloat = 10
    static let cornerRadiusLG: CGFloat = 14

    static var hairlineBorder: Color {
        Color.primary.opacity(0.085)
    }

    static var subtleFill: Color {
        Color.primary.opacity(0.035)
    }

    static var hoverFill: Color {
        Color.primary.opacity(0.055)
    }

    static var selectionFill: Color {
        Color.accentColor.opacity(0.14)
    }

    static var selectionBorder: Color {
        Color.accentColor.opacity(0.42)
    }

    static var cardBackground: Color {
        Color(nsColor: .controlBackgroundColor)
    }

    static var canvasBackground: Color {
        Color(nsColor: .textBackgroundColor)
    }

    static var inspectorBackground: Color {
        Color(nsColor: .underPageBackgroundColor)
    }
}

/// Crisp keyboard shortcut keycap badge (e.g. "⌘K", "⌘⇧Space").
struct KeyCapBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
            )
    }
}

/// Horizontal tactile action button designed for clean 2x2 grids with zero text truncation.
struct TactileActionTile: View {
    let title: String
    let icon: String
    let shortcutHint: String?
    var prominent: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(foregroundColor)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 8.5)
            .background(backgroundFill, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.36 : 1.0)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .help(shortcutHint.map { "\(title) (\($0))" } ?? title)
    }

    private var foregroundColor: Color {
        if prominent && !disabled {
            return .white
        }
        return .primary
    }

    private var backgroundFill: Color {
        if prominent && !disabled {
            return isHovered ? Color.accentColor.opacity(0.90) : Color.accentColor
        }
        return isHovered && !disabled ? Color.primary.opacity(0.08) : TraceTheme.cardBackground
    }

    private var borderColor: Color {
        if prominent && !disabled {
            return Color.white.opacity(0.18)
        }
        return isHovered && !disabled ? Color.primary.opacity(0.16) : TraceTheme.hairlineBorder
    }
}

/// Subtle copy icon button that morphs into a green checkmark briefly on click.
struct CopyIconButton: View {
    let tooltip: String
    let action: () -> Void

    @State private var copied = false
    @State private var isHovered = false

    var body: some View {
        Button {
            action()
            withAnimation(.easeOut(duration: 0.14)) {
                copied = true
            }
            Task {
                try? await Task.sleep(nanoseconds: 1_250_000_000)
                withAnimation(.easeOut(duration: 0.18)) {
                    copied = false
                }
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 10.5, weight: copied ? .semibold : .regular))
                .foregroundStyle(copied ? Color.green : (isHovered ? Color.primary : Color.secondary))
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? TraceTheme.hoverFill : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(copied ? "Copied!" : tooltip)
    }
}

/// Compact hover icon button used inline on file rows.
struct RowHoverActionButton: View {
    let icon: String
    let tooltip: String
    var tint: Color = .secondary
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : tint)
                .frame(width: 25, height: 25)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.10) : Color.primary.opacity(0.05))
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tooltip)
    }
}

/// Consistent elevated section card for inspector details.
struct InspectorSectionCard<Content: View>: View {
    let title: String
    var icon: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 5.5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.6)
            }

            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TraceTheme.cardBackground, in: RoundedRectangle(cornerRadius: TraceTheme.cornerRadiusMD, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: TraceTheme.cornerRadiusMD, style: .continuous)
                .strokeBorder(TraceTheme.hairlineBorder, lineWidth: 1)
        )
    }
}
