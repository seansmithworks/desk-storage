import Foundation

/// Tracked folders, kept as read-only security-scoped bookmarks so the sandbox lets the app back in after relaunch.
enum FolderBookmarks {
    private static let key = "trackedFolderBookmarks"

    /// Resolves every saved bookmark, refreshing stale ones and dropping any that no longer resolve.
    static func load(defaults: UserDefaults = .standard) -> [URL] {
        let saved = defaults.array(forKey: key) as? [Data] ?? []
        var urls: [URL] = []
        var refreshed: [Data] = []
        for data in saved {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                                     relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
            if stale, url.startAccessingSecurityScopedResource() {
                defer { url.stopAccessingSecurityScopedResource() }
                refreshed.append(bookmark(url) ?? data)
            } else {
                refreshed.append(data)
            }
            urls.append(url)
        }
        if refreshed != saved { defaults.set(refreshed, forKey: key) }
        return urls
    }

    static func save(_ urls: [URL], defaults: UserDefaults = .standard) {
        defaults.set(urls.compactMap(bookmark), forKey: key)
    }

    private static func bookmark(_ url: URL) -> Data? {
        try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                              includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}
