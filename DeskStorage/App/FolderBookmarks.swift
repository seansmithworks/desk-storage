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
        var seen: Set<String> = []
        for data in saved {
            var stale = false
            guard let url = resolve(data, stale: &stale) else {
                refreshed.append(data)
                continue
            }
            // Two bookmarks to one folder (an unresolved one that came back) count once; the duplicate is dropped.
            guard seen.insert(pathKey(url)).inserted else { continue }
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

    /// Saves `urls` and keeps every saved bookmark that doesn't currently resolve, except one whose last known
    /// path is a folder in `urls` (it was just re-added, so the old entry is stale).
    static func save(_ urls: [URL], defaults: UserDefaults = .standard,
                     resolves: (Data) -> Bool = { var s = false; return resolve($0, stale: &s) != nil },
                     bookmark: (URL) -> Data? = FolderBookmarks.bookmark) {
        let saved = defaults.array(forKey: key) as? [Data] ?? []
        let readded = Set(urls.map(pathKey))
        let unresolved = saved.filter { data in
            guard !resolves(data) else { return false }
            guard let path = lastKnownPath(data) else { return true }
            return !readded.contains(pathKey(URL(fileURLWithPath: path)))
        }
        // A folder that can't be bookmarked right now keeps its previously saved bookmark rather than vanishing.
        let previous = Dictionary(saved.compactMap { data in lastKnownPath(data).map { (pathKey(URL(fileURLWithPath: $0)), data) } },
                                  uniquingKeysWith: { a, _ in a })
        let current = urls.compactMap { bookmark($0) ?? previous[pathKey($0)] }
        defaults.set(current + unresolved, forKey: key)
    }

    /// The path a bookmark pointed at when it was made; readable even when the folder can't be resolved.
    private static func lastKnownPath(_ data: Data) -> String? {
        try? URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: data)?.path
    }

    private static func pathKey(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func resolve(_ data: Data, stale: inout Bool) -> URL? {
        try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    private static func bookmark(_ url: URL) -> Data? {
        try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                              includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}
