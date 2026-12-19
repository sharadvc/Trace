import AppKit
import QuickLookThumbnailing

/// Bounded, lazy thumbnail and file-icon cache using `QLThumbnailGenerator` and `NSCache`.
/// Keeps memory usage strictly bounded even across large file libraries.
@MainActor
final class ThumbnailLoader {
    static let shared = ThumbnailLoader()

    private let cache = NSCache<NSString, NSImage>()
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    private init() {
        cache.countLimit = 180
        cache.totalCostLimit = 24 * 1024 * 1024 // 24 MB cap
    }

    /// Fast synchronous icon placeholder (never hits disk content).
    func placeholderIcon(forPath path: String, fileExtension: String, isPresent: Bool) -> NSImage {
        if isPresent && FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        if !fileExtension.isEmpty,
           let utType = UTType(filenameExtension: fileExtension)
        {
            return NSWorkspace.shared.icon(for: utType)
        }
        return NSWorkspace.shared.icon(for: .data)
    }

    /// Lazily generates and caches a Quick Look thumbnail for present files.
    func loadThumbnail(forPath path: String, size: CGSize, scale: CGFloat = 2.0) async -> NSImage? {
        let key = "\(path)|\(Int(size.width))x\(Int(size.height))"
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }
        guard FileManager.default.fileExists(atPath: path) else { return nil }

        if let existing = inFlight[key] {
            return await existing.value
        }

        let task = Task<NSImage?, Never> {
            let url = URL(fileURLWithPath: path)
            let request = QLThumbnailGenerator.Request(
                fileAt: url,
                size: size,
                scale: scale,
                representationTypes: .thumbnail
            )
            do {
                let rep = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
                return rep.nsImage
            } catch {
                return nil
            }
        }
        inFlight[key] = task
        let image = await task.value
        inFlight.removeValue(forKey: key)

        if let image {
            let cost = Int(size.width * size.height * 4 * scale * scale)
            cache.setObject(image, forKey: key as NSString, cost: cost)
        }
        return image
    }

    func clearCache() {
        cache.removeAllObjects()
    }
}

import UniformTypeIdentifiers
