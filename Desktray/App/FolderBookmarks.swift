import Foundation

/// Tracked folders, kept as read-only security-scoped bookmarks so the sandbox lets the app back in after relaunch.
enum FolderBookmarks {
    private static let key = "trackedFolderBookmarks"

    /// Resolves every saved bookmark, refreshing stale ones. One that doesn't resolve (an unmounted drive, say)
    /// is skipped this session but stays saved, so it can come back; only `save` after Stop Tracking removes one.
    static func load(defaults: UserDefaults = .standard) -> [URL] {
        let saved = defaults.array(forKey: key) as? [Data] ?? []
        var urls: [URL] = []
        var refreshed: [Data] = []
        for data in saved {
            var stale = false
            guard let url = resolve(data, stale: &stale) else {
                refreshed.append(data)
                continue
            }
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

    /// Saves `urls` and keeps every saved bookmark that doesn't currently resolve.
    static func save(_ urls: [URL], defaults: UserDefaults = .standard) {
        let saved = defaults.array(forKey: key) as? [Data] ?? []
        var stale = false
        let unresolved = saved.filter { resolve($0, stale: &stale) == nil }
        defaults.set(urls.compactMap(bookmark) + unresolved, forKey: key)
    }

    private static func resolve(_ data: Data, stale: inout Bool) -> URL? {
        try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    private static func bookmark(_ url: URL) -> Data? {
        try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                              includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}
