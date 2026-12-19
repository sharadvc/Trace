import Foundation

/// Manages security-scoped bookmarks for user-selected folders,
/// keeping active read-only access tokens balanced and cleanly released on shutdown or removal.
public actor FolderBookmarkStore {
    private var activeAccessURLs: [String: URL] = [:]

    public init() {}

    /// Creates a persistent bookmark for a user-selected folder URL.
    /// Uses `.withSecurityScope` when supported, falling back to a standard minimal bookmark if unsandboxed.
    public static func createBookmark(for url: URL) -> Data? {
        if let scoped = try? url.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            return scoped
        }
        return try? url.bookmarkData(
            options: [.minimalBookmark],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    /// Resolves and starts accessing a folder's bookmark if available.
    /// Returns the resolved URL and whether the bookmark was stale (and should be refreshed).
    public func beginAccess(for folder: IndexedFolder) -> (url: URL, refreshedBookmark: Data?, error: String?) {
        if let existing = activeAccessURLs[folder.id] {
            return (existing, nil, nil)
        }

        guard let data = folder.bookmarkData else {
            return (folder.url, nil, nil)
        }

        var isStale = false
        if let resolved = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope, .withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            let started = resolved.startAccessingSecurityScopedResource()
            if started {
                activeAccessURLs[folder.id] = resolved
            }
            let refreshed = isStale ? Self.createBookmark(for: resolved) : nil
            return (resolved, refreshed, nil)
        }

        // Fallback for non-security-scoped bookmark
        if let resolved = try? URL(
            resolvingBookmarkData: data,
            options: [.withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            let refreshed = isStale ? Self.createBookmark(for: resolved) : nil
            return (resolved, refreshed, nil)
        }

        return (folder.url, nil, "Bookmark could not be resolved; please re-select this folder.")
    }

    /// Releases security-scoped access for a single folder.
    public func endAccess(folderId: String) {
        if let url = activeAccessURLs.removeValue(forKey: folderId) {
            url.stopAccessingSecurityScopedResource()
        }
    }

    /// Releases all active security-scoped folder accesses.
    public func endAllAccess() {
        for (_, url) in activeAccessURLs {
            url.stopAccessingSecurityScopedResource()
        }
        activeAccessURLs.removeAll()
    }
}
