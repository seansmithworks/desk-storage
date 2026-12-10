import Foundation

/// One measured project: an immediate subfolder of a tracked folder.
struct ProjectSize: Codable, Equatable {
    var path: String
    var name: String
    /// Allocated bytes on disk.
    var bytes: Int64
    /// The part of `bytes` in build folders (`FolderScanner.buildFolders`); nil in scans from before it was measured.
    var buildBytes: Int64? = nil
}

/// One hourly pulse: each tracked project's size, from its build folders re-measured now. Keyed by project path.
struct PulseSample: Codable, Equatable {
    var date: Date
    var sizes: [String: Int64]
}

/// Every project's size from one scan of all tracked folders.
struct ProjectScan: Codable, Equatable {
    var date: Date
    var projects: [ProjectSize]
}

/// Free space fell sharply between samples. Attributed to the projects that grew most by the next scan.
struct DropEvent: Codable, Equatable, Identifiable {
    var id = UUID()
    var start: Date
    var end: Date
    var fromAvailable: Int64
    var toAvailable: Int64
    /// Nil until the next scan; empty when no tracked project grew.
    var attributedTo: [String]?

    var bytes: Int64 { fromAvailable - toAvailable }
}

struct History: Equatable {
    var samples: [VolumeSample] = []
    var scans: [ProjectScan] = []
    var drops: [DropEvent] = []
    var pulses: [PulseSample] = []

    static let retention: TimeInterval = 90 * 24 * 60 * 60
    /// Pulses only feed today's start, peak and now.
    static let pulseRetention: TimeInterval = 2 * 24 * 60 * 60

    /// Drops everything older than the retention window.
    func pruned(now: Date = Date()) -> History {
        let cutoff = now.addingTimeInterval(-Self.retention)
        return History(samples: samples.filter { $0.date >= cutoff },
                       scans: scans.filter { $0.date >= cutoff },
                       drops: drops.filter { $0.end >= cutoff },
                       pulses: pulses.filter { $0.date >= now.addingTimeInterval(-Self.pulseRetention) })
    }
}

/// JSON-lines files in one directory (Application Support in the app). Samples and scans are appended
/// a line at a time; drops are small and rewritten whole. A torn last line from a crash is skipped on load.
final class HistoryStore {
    let directory: URL
    private var samplesURL: URL { directory.appendingPathComponent("samples.jsonl") }
    private var scansURL: URL { directory.appendingPathComponent("scans.jsonl") }
    private var dropsURL: URL { directory.appendingPathComponent("drops.jsonl") }
    private var pulsesURL: URL { directory.appendingPathComponent("pulses.jsonl") }

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = .sortedKeys
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func load() -> History {
        History(samples: read(samplesURL), scans: read(scansURL), drops: read(dropsURL), pulses: read(pulsesURL))
    }

    func append(_ sample: VolumeSample) { append(sample, to: samplesURL) }
    func append(_ scan: ProjectScan) { append(scan, to: scansURL) }
    func append(_ pulse: PulseSample) { append(pulse, to: pulsesURL) }
    func save(drops: [DropEvent]) { write(drops, to: dropsURL) }

    /// Rewrites every file from `history` (used after pruning).
    func replace(with history: History) {
        write(history.samples, to: samplesURL)
        write(history.scans, to: scansURL)
        write(history.drops, to: dropsURL)
        write(history.pulses, to: pulsesURL)
    }

    private func read<T: Decodable>(_ url: URL) -> [T] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? decoder.decode(T.self, from: Data($0)) }
    }

    private func line<T: Encodable>(_ value: T) -> Data? {
        guard var data = try? encoder.encode(value) else { return nil }
        data.append(UInt8(ascii: "\n"))
        return data
    }

    private func append<T: Encodable>(_ value: T, to url: URL) {
        guard var data = line(value) else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path), !fm.createFile(atPath: url.path, contents: nil) {
            NSLog("History: couldn't create \(url.lastPathComponent)")
            return
        }
        do {
            let handle = try FileHandle(forUpdating: url)
            defer { try? handle.close() }
            let end = try handle.seekToEnd()
            // A torn last line (crash mid-write) has no newline; start a fresh line so this one isn't glued onto it.
            if end > 0 {
                try handle.seek(toOffset: end - 1)
                if try handle.read(upToCount: 1) != Data([UInt8(ascii: "\n")]) { data.insert(UInt8(ascii: "\n"), at: 0) }
                try handle.seekToEnd()
            }
            try handle.write(contentsOf: data)
        } catch {
            NSLog("History: append to \(url.lastPathComponent) failed: \(error)")
        }
    }

    private func write<T: Encodable>(_ values: [T], to url: URL) {
        var data = Data()
        for value in values { if let l = line(value) { data.append(l) } }
        do { try data.write(to: url, options: .atomic) } catch {
            NSLog("History: write to \(url.lastPathComponent) failed: \(error)")
        }
    }
}
