import Foundation

/// The popover's time range. The raw value is what's saved in UserDefaults under `defaultsKey`.
enum Period: String, CaseIterable, Identifiable {
    case day = "24h", week = "7d", month = "30d"

    static let defaultsKey = "chartRange"

    var id: String { rawValue }
    /// Calendar days a candle chart shows, today included.
    var days: Int { self == .month ? 30 : 7 }
    var title: String {
        switch self {
        case .day: return "24 hours"
        case .week: return "7 days"
        case .month: return "30 days"
        }
    }
    var interval: TimeInterval {
        switch self {
        case .day: return 24 * 60 * 60
        case .week: return 7 * 24 * 60 * 60
        case .month: return 30 * 24 * 60 * 60
        }
    }
}

/// A project as listed in the popover, with its growth over the chosen period.
struct ProjectRow: Identifiable, Equatable {
    var id: String { path }
    var path: String
    var name: String
    var bytes: Int64
    /// Size change across the period; nil until there are two scans to compare.
    var delta: Int64?
    /// Sizes over the period, oldest first, for the sparkline.
    var points: [Int64]
}

enum Growth {
    /// Projects from the latest scan, largest first, with each one's change since `now - period`.
    /// The baseline is the last scan at or before the period start; failing that, the first scan inside it.
    static func rows(scans: [ProjectScan], period: TimeInterval, now: Date = Date()) -> [ProjectRow] {
        guard let latest = scans.last else { return [] }
        let start = now.addingTimeInterval(-period)
        // Scans are appended in date order. One path-to-bytes lookup per scan.
        let lookups = scans.map { scan in
            (date: scan.date, bytes: Dictionary(scan.projects.map { ($0.path, $0.bytes) }, uniquingKeysWith: { a, _ in a }))
        }

        return latest.projects.map { project in
            let series = lookups.compactMap { scan in
                scan.bytes[project.path].map { (date: scan.date, bytes: $0) }
            }
            let baselineIndex = series.lastIndex { $0.date <= start } ?? 0
            let window = Array(series[baselineIndex...])
            let delta = window.count >= 2 ? project.bytes - window[0].bytes : nil
            return ProjectRow(path: project.path, name: project.name, bytes: project.bytes,
                              delta: delta, points: window.map(\.bytes))
        }
        .sorted { $0.bytes > $1.bytes }
    }

    /// Per-project growth between two scans, largest growth first; projects new in `latest` count from zero.
    static func growth(from previous: ProjectScan, to latest: ProjectScan) -> [(name: String, bytes: Int64)] {
        let before = Dictionary(previous.projects.map { ($0.path, $0.bytes) }, uniquingKeysWith: { a, _ in a })
        return latest.projects
            .map { (name: $0.name, bytes: $0.bytes - (before[$0.path] ?? 0)) }
            .sorted { $0.bytes > $1.bytes }
    }
}

enum DropDetector {
    /// Free space falling by more than this...
    static let threshold: Int64 = 5_000_000_000
    /// ...within this long counts as a drop.
    static let window: TimeInterval = 60 * 60
    /// Growth below this doesn't earn a project a share of the blame.
    static let minimumAttributedGrowth: Int64 = 100_000_000
    static let maxAttributed = 3

    /// Folds the newest sample (the last of `samples`, oldest first) into `drops`.
    /// A fall continuing an existing drop extends it rather than starting a new one.
    static func update(_ drops: [DropEvent], samples: [VolumeSample]) -> [DropEvent] {
        guard let current = samples.last else { return drops }
        let recent = samples.dropLast().filter {
            $0.date < current.date && current.date.timeIntervalSince($0.date) <= window
        }
        guard let peak = recent.max(by: { $0.available < $1.available }),
              peak.available - current.available > threshold else { return drops }

        var drops = drops
        if var last = drops.last, last.end >= peak.date {
            last.end = current.date
            last.toAvailable = min(last.toAvailable, current.available)
            last.attributedTo = nil
            drops[drops.count - 1] = last
        } else {
            drops.append(DropEvent(start: peak.date, end: current.date,
                                   fromAvailable: peak.available, toAvailable: current.available))
        }
        return drops
    }

    /// After a scan, names the projects that grew most for every drop still waiting for attribution.
    static func attribute(_ drops: [DropEvent], previous: ProjectScan?, latest: ProjectScan) -> [DropEvent] {
        // No earlier scan to compare with: nothing can be attributed yet, so drops stay pending.
        guard let previous else { return drops }
        let names = Growth.growth(from: previous, to: latest)
            .filter { $0.bytes >= minimumAttributedGrowth }
            .prefix(maxAttributed)
            .map(\.name)
        return drops.map { drop in
            guard drop.attributedTo == nil, drop.end <= latest.date else { return drop }
            var drop = drop
            drop.attributedTo = Array(names)
            return drop
        }
    }
}

enum Downsample {
    /// Averages samples into at most `buckets` evenly spaced time buckets, oldest first.
    static func samples(_ samples: [VolumeSample], buckets: Int) -> [VolumeSample] {
        guard samples.count > buckets, let first = samples.first?.date, let last = samples.last?.date, last > first else {
            return samples
        }
        let width = last.timeIntervalSince(first) / Double(buckets)
        var groups: [Int: [VolumeSample]] = [:]
        for s in samples {
            groups[min(buckets - 1, Int(s.date.timeIntervalSince(first) / width)), default: []].append(s)
        }
        return groups.keys.sorted().map { key in
            let g = groups[key]!
            let n = Int64(g.count)
            return VolumeSample(date: g[g.count / 2].date,
                                available: g.reduce(0) { $0 + $1.available } / n,
                                total: g.reduce(0) { $0 + $1.total } / n)
        }
    }
}
