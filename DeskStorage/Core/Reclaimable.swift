import Foundation

/// What the disk-cleanup script says it could free: the JSON it writes with `--json`.
/// Read-only; this app never runs the script or deletes anything.
struct Reclaimable: Decodable, Equatable {
    struct Category: Decodable, Equatable {
        var name: String
        var bytes: Int64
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
    static func decode(_ data: Data) -> Reclaimable? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let value = try? decoder.decode(Reclaimable.self, from: data), value.version == 1,
              value.totalBytes >= 0, value.categories.allSatisfy({ $0.bytes >= 0 }) else { return nil }
        return value
    }

    static func load(from url: URL = defaultURL) -> Reclaimable? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size <= maxFileBytes else { return nil }
        return (try? Data(contentsOf: url)).flatMap(decode)
    }

    /// `~/.local/state/desk-storage/reclaimable.json` in the real home. NSHomeDirectory() points into
    /// the sandbox container, so ask the user database instead.
    static var defaultURL: URL {
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir.map { String(cString: $0) } } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent(".local/state/desk-storage/reclaimable.json")
    }
}
