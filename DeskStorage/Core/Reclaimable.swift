import Foundation

/// What the disk-cleanup script says it could free: the JSON it writes with `--json`.
/// Read-only; this app never runs the script or deletes anything.
struct Reclaimable: Decodable, Equatable {
    struct Category: Decodable, Equatable {
        /// One folder (or command, for groups like Homebrew) the script would clear. Its `action` is ignored.
        struct Item: Decodable, Equatable {
            var path: String
            var bytes: Int64
            /// The project folder these bytes belong to (an absolute path), when the script knows it.
            /// Bytes of an item whose project is a tracked project count toward that project's row.
            var project: String? = nil
        }

        var name: String
        var bytes: Int64
        /// Why it's safe to clear, in one short line. Older files have none.
        var why: String? = nil
        /// True when `bytes` is an upper bound rather than a measurement.
        var estimate: Bool? = nil
        var items: [Item] = []
    }

    var version: Int
    var generatedAt: Date
    var totalBytes: Int64
    var categories: [Category]

    /// Older than this reads as "stale".
    static let staleAfter: TimeInterval = 24 * 60 * 60

    /// The largest categories first.
    func top(_ count: Int) -> [Category] {
        Array(categories.sorted { $0.bytes > $1.bytes }.prefix(count))
    }

    func isStale(now: Date) -> Bool { now.timeIntervalSince(generatedAt) > Self.staleAfter }

    /// The file is outside the app's control; anything bigger than this is refused unread.
    static let maxFileBytes = 1_000_000

    /// nil for a missing file, bad JSON, a version this app doesn't know, or negative sizes.
    /// Names and paths end up in the cleanup agent's prompt, so they're made safe here: control characters and line
    /// breaks are removed from group names, and an item whose path isn't a plain absolute path is dropped (logged).
    static func decode(_ data: Data) -> Reclaimable? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var value = try? decoder.decode(Reclaimable.self, from: data), value.version == 1,
              value.totalBytes >= 0,
              value.categories.allSatisfy({ $0.bytes >= 0 && $0.items.allSatisfy { $0.bytes >= 0 } }) else { return nil }
        value.categories = value.categories.map { category in
            var category = category
            category.name = String(category.name.unicodeScalars.filter { !unsafeScalars.contains($0) })
            category.items = category.items.filter { item in
                guard isPlainPath(item.path) else {
                    NSLog("Reclaimable: dropped an item of \(category.name) whose path isn't a plain absolute path")
                    return false
                }
                return true
            }
            return category
        }
        return value
    }

    /// Control characters and every kind of line break.
    static let unsafeScalars = CharacterSet.controlCharacters.union(.newlines)

    /// Absolute, one line, and no ", " (the separator the cleanup prompt once used between paths).
    static func isPlainPath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains(", ") && path.unicodeScalars.allSatisfy { !unsafeScalars.contains($0) }
    }

    static func load(from url: URL = defaultURL) -> Reclaimable? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size <= maxFileBytes else { return nil }
        return (try? Data(contentsOf: url)).flatMap(decode)
    }

    /// `~/.local/state/desk-storage/reclaimable.json` in the real home. NSHomeDirectory() points into
    /// the sandbox container, so ask the user database instead.
    static var defaultURL: URL {
        URL(fileURLWithPath: home).appendingPathComponent(".local/state/desk-storage/reclaimable.json")
    }

    static let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir.map { String(cString: $0) } } ?? NSHomeDirectory()

    /// An item path with the home folder shown as ~.
    static func displayPath(_ path: String, home: String = home) -> String {
        path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
