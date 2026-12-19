import AppKit
import SwiftUI
import TraceCore

/// Local-only, deterministic domain monogram badge (zero network requests).
struct DomainBadgeView: View {
    let domain: String
    var compact: Bool = false

    private var initial: String {
        let cleaned = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.first.map { String($0).uppercased() } ?? "?"
    }

    private var accentColor: Color {
        let palette: [Color] = [
            Color(red: 0.22, green: 0.54, blue: 0.88),
            Color(red: 0.16, green: 0.63, blue: 0.60),
            Color(red: 0.46, green: 0.42, blue: 0.86),
            Color(red: 0.84, green: 0.48, blue: 0.22),
            Color(red: 0.74, green: 0.34, blue: 0.54),
            Color(red: 0.28, green: 0.62, blue: 0.38),
            Color(red: 0.56, green: 0.48, blue: 0.32)
        ]
        var hash: UInt64 = 5381
        for byte in domain.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        return palette[Int(hash % UInt64(palette.count))]
    }

    var body: some View {
        HStack(spacing: 5.5) {
            Text(initial)
                .font(.system(size: compact ? 9 : 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: compact ? 15.5 : 17.5, height: compact ? 15.5 : 17.5)
                .background(accentColor.gradient, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                )

            Text(domain)
                .font(.system(size: compact ? 11.5 : 12, weight: .medium))
                .foregroundStyle(.primary.opacity(0.88))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// Crisp, legible status pill describing provenance or presence states.
struct StatusBadgeView: View {
    let label: String
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 3.5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2.5)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(tint.opacity(0.20), lineWidth: 0.6)
        )
    }
}

/// Downloading application pill.
struct AppChipView: View {
    let appName: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: Self.iconForApp(appName))
                .font(.system(size: 9.5, weight: .medium))
            Text(appName)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    static func iconForApp(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("safari") || lower.contains("chrome") || lower.contains("firefox")
            || lower.contains("arc") || lower.contains("brave") || lower.contains("edge")
            || lower.contains("orion") || lower.contains("opera")
        {
            return "globe"
        }
        if lower.contains("mail") { return "envelope" }
        if lower.contains("slack") || lower.contains("discord") || lower.contains("messages") || lower.contains("telegram") {
            return "bubble.left"
        }
        if lower.contains("curl") || lower.contains("wget") || lower.contains("terminal") {
            return "terminal"
        }
        return "arrow.down.circle"
    }
}

/// Lazily loads a file thumbnail with an immediate NSWorkspace icon placeholder.
struct LazyFileThumbnailView: View {
    let record: FileRecord
    let size: CGFloat
    var cornerRadius: CGFloat? = nil

    @State private var image: NSImage?

    var body: some View {
        let fallback = ThumbnailLoader.shared.placeholderIcon(
            forPath: record.currentPath,
            fileExtension: record.fileExtension,
            isPresent: record.status == .present
        )
        let radius = cornerRadius ?? (size > 48 ? 10 : 6)

        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                    )
                    .shadow(color: .black.opacity(0.08), radius: size > 48 ? 4 : 1.5, y: 1)
            } else {
                Image(nsImage: fallback)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: size, height: size)
        .opacity(record.status == .present ? 1.0 : 0.45)
        .task(id: "\(record.id)-\(record.currentPath)-\(Int(size))") {
            guard record.status == .present else {
                image = nil
                return
            }
            let thumb = await ThumbnailLoader.shared.loadThumbnail(
                forPath: record.currentPath,
                size: CGSize(width: size, height: size)
            )
            if !Task.isCancelled {
                image = thumb
            }
        }
    }
}

/// Shared native formatters for crisp byte counts and dates.
enum TraceFormatters {
    static func fileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func compactDate(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) {
            return "Yesterday, " + date.formatted(date: .omitted, time: .shortened)
        }
        if let days = cal.dateComponents([.day], from: date, to: Date()).day, days < 7 {
            let f = DateFormatter()
            f.dateFormat = "EEE, h:mm a"
            return f.string(from: date)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    static func fullDate(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    static func exactDateWithSeconds(_ date: Date) -> String {
        date.formatted(date: .long, time: .standard)
    }

    static func parentDirectoryDisplay(_ path: String) -> String {
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if parent == home { return "~" }
        if parent.hasPrefix(home + "/") {
            return "~" + parent.dropFirst(home.count)
        }
        return parent
    }
}
