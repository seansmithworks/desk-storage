import Foundation

/// One row of the popover's "can be freed" list: a tracked project, Xcode build files, or the shared caches.
struct FreeRow: Identifiable, Equatable {
    enum Kind: Equatable { case project, buildFiles, sharedCaches }

    var id: String
    var kind: Kind
    var name: String
    /// Project size now; nil for cleanup groups, which are only what they'd free.
    var size: Int64?
    /// What cleanup would free here. Zero means nothing to free: no checkbox.
    var freeable: Int64
    /// True when `freeable` is an upper bound rather than a measurement.
    var estimate: Bool
    /// Today's size story for projects; nil until there's a measurement today.
    var day: ProjectDay?
    /// The cleanup groups behind this row, each with only the bytes and items that belong to it.
    var groups: [Reclaimable.Category]

    var selectable: Bool { freeable > 0 }
}

enum FreeList {
    /// The cleanup group that is Xcode build output. It gets its own row instead of joining the shared caches.
    static let buildFilesCategory = "Xcode DerivedData"

    /// Merges cleanup groups with tracked projects. An item whose `project` is a tracked project, or a folder inside one, counts toward
    /// that project's row (the deepest tracked project wins); the rest of Xcode's build files stay one row, and every other group joins "Shared caches".
    /// Order: projects with something to free (most first), build files, shared caches, then the other projects by size.
    static func rows(reclaimable: Reclaimable?, projects: [ProjectSize], days: [String: ProjectDay] = [:]) -> [FreeRow] {
        let key = { (path: String) in URL(fileURLWithPath: path).standardizedFileURL.path }
        let projectKeys = projects.map { key($0.path) }
        // The tracked project holding this path: the path itself or an ancestor folder, deepest wins.
        let owner = { (path: String) in
            projectKeys.filter { path == $0 || path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
        }

        var attributed: [String: [Reclaimable.Category]] = [:]
        var buildFiles: Reclaimable.Category?
        var shared: [Reclaimable.Category] = []
        for category in reclaimable?.categories ?? [] {
            var remainder = category
            remainder.items = []
            var byProject: [String: [Reclaimable.Category.Item]] = [:]
            for item in category.items {
                if let p = item.project.map(key).flatMap(owner) { byProject[p, default: []].append(item) }
                else { remainder.items.append(item) }
            }
            for (project, items) in byProject {
                var part = category
                part.items = items
                part.bytes = items.reduce(0) { $0 + $1.bytes }
                attributed[project, default: []].append(part)
            }
            remainder.bytes = max(0, category.bytes - byProject.values.joined().reduce(0) { $0 + $1.bytes })
            guard remainder.bytes > 0 else { continue }
            if category.name == buildFilesCategory { buildFiles = remainder } else { shared.append(remainder) }
        }

        let projectRows = projects.map { project in
            let groups = attributed[key(project.path)] ?? []
            return FreeRow(id: project.path, kind: .project, name: project.name, size: project.bytes,
                           freeable: groups.reduce(0) { $0 + $1.bytes }, estimate: groups.contains { $0.estimate == true },
                           day: days[project.path], groups: groups)
        }
        var rows = projectRows.filter(\.selectable).sorted { $0.freeable > $1.freeable }
        if let b = buildFiles {
            // Once some build files are split out per project, what's left is the other projects' share.
            rows.append(FreeRow(id: "buildFiles", kind: .buildFiles,
                                name: attributed.isEmpty ? "Xcode build files" : "Other Xcode projects",
                                freeable: b.bytes, estimate: b.estimate == true, groups: [b]))
        }
        if !shared.isEmpty {
            rows.append(FreeRow(id: "sharedCaches", kind: .sharedCaches, name: "Shared caches",
                                freeable: shared.reduce(0) { $0 + $1.bytes }, estimate: shared.contains { $0.estimate == true },
                                groups: shared.sorted { $0.bytes > $1.bytes }))
        }
        rows += projectRows.filter { !$0.selectable }.sorted { ($0.size ?? 0) > ($1.size ?? 0) }
        return rows
    }

    /// Rows that will be cleaned: every row with something to free, except the ones unchecked.
    static func selected(_ rows: [FreeRow], unchecked: Set<String>) -> [FreeRow] {
        rows.filter { $0.selectable && !unchecked.contains($0.id) }
    }

    /// Bytes the selected rows could free; added to free space now, it's the chart's "After" mark.
    static func selectedBytes(_ rows: [FreeRow], unchecked: Set<String>) -> Int64 {
        selected(rows, unchecked: unchecked).reduce(0) { $0 + $1.freeable }
    }

    /// What the cleanup agent is told to clear: one line per path, path first, with its group as a label after it.
    /// Names and paths were made single-line at decode; the project name comes from the file system, so it's cleaned here.
    static func cleanupScope(_ rows: [FreeRow]) -> String {
        rows.flatMap { row in
            let owner = row.kind == .project
                ? " for " + String(row.name.unicodeScalars.filter { !Reclaimable.unsafeScalars.contains($0) }) : ""
            return row.groups.flatMap { group in
                let label = "(group: \(group.name)\(owner))"
                return group.items.isEmpty ? ["- no path given  \(label)"] : group.items.map { "- \($0.path)  \(label)" }
            }
        }
        .joined(separator: "\n")
    }
}

/// A project's size today: where it started, its high point, and where it is now.
struct ProjectDay: Equatable {
    var start: Int64
    var peak: Int64
    var now: Int64
    /// Grew a lot today and is still sitting near its peak: build output nobody cleared.
    var notPruned = false

    var change: Int64 { now - start }

    /// "Not pruned" needs growth of at least this much today...
    static let notPrunedGrowth: Int64 = 1_000_000_000
    /// ...a size still within this fraction of the peak...
    static let notPrunedNearPeak = 0.10
    /// ...for at least this long after the growth stopped.
    static let notPrunedAfter: TimeInterval = 60 * 60

    /// From one project's measurements (any order); only those on `now`'s calendar day count.
    static func today(_ measurements: [(date: Date, bytes: Int64)], now: Date, calendar: Calendar = .current) -> ProjectDay? {
        let today = measurements.filter { calendar.isDate($0.date, inSameDayAs: now) }.sorted { $0.date < $1.date }
        guard let first = today.first, let last = today.last, let peak = today.max(by: { $0.bytes < $1.bytes }) else { return nil }
        return ProjectDay(start: first.bytes, peak: peak.bytes, now: last.bytes, notPruned: isNotPruned(today, now: now))
    }

    /// `today` is one day's measurements, oldest first. Growth stopped when the size first reached its peak; since then
    /// every measurement stayed within 10% of the peak, for an hour or more, and the peak is 1 GB or more above the start.
    static func isNotPruned(_ today: [(date: Date, bytes: Int64)], now: Date) -> Bool {
        guard let start = today.first?.bytes, let peakIndex = today.indices.max(by: { today[$0].bytes < today[$1].bytes }) else {
            return false
        }
        let peak = today[peakIndex]
        let floor = peak.bytes - Int64(Double(peak.bytes) * notPrunedNearPeak)
        return peak.bytes - start >= notPrunedGrowth
            && now.timeIntervalSince(peak.date) >= notPrunedAfter
            && today[peakIndex...].allSatisfy { $0.bytes >= floor }
    }

    /// Every tracked project's day, from full scans and hourly pulses (keyed by project path).
    static func all(scans: [ProjectScan], pulses: [PulseSample], now: Date, calendar: Calendar = .current) -> [String: ProjectDay] {
        var series: [String: [(date: Date, bytes: Int64)]] = [:]
        for scan in scans where calendar.isDate(scan.date, inSameDayAs: now) {
            for p in scan.projects { series[p.path, default: []].append((scan.date, p.bytes)) }
        }
        for pulse in pulses where calendar.isDate(pulse.date, inSameDayAs: now) {
            for (path, bytes) in pulse.sizes { series[path, default: []].append((pulse.date, bytes)) }
        }
        return series.compactMapValues { today($0, now: now, calendar: calendar) }
    }
}
