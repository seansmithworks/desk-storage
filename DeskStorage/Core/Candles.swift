import Foundation

/// One day of free space: where it opened and closed, and its low and high.
struct DayCandle: Equatable {
    var open: Int64
    var close: Int64
    var low: Int64
    var high: Int64

    /// The day ended with less free space than it started: something filled the disk.
    var filledUp: Bool { close < open }
}

enum Candles {
    /// One entry per calendar day, oldest first, ending today; nil for a day with no samples.
    static func days(_ samples: [VolumeSample], count: Int, now: Date, calendar: Calendar = .current) -> [DayCandle?] {
        let today = calendar.startOfDay(for: now)
        var byDay: [Int: [VolumeSample]] = [:]
        for s in samples {
            let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: s.date), to: today).day ?? -1
            if offset >= 0, offset < count { byDay[offset, default: []].append(s) }
        }
        return (0..<count).reversed().map { offset in
            guard let day = byDay[offset]?.sorted(by: { $0.date < $1.date }), let first = day.first, let last = day.last else { return nil }
            let values = day.map(\.available)
            return DayCandle(open: first.available, close: last.available, low: values.min()!, high: values.max()!)
        }
    }

    /// The longest run of days without samples, as index bounds, for the one "No history yet" label.
    static func longestGap(_ days: [DayCandle?]) -> ClosedRange<Int>? {
        var best: ClosedRange<Int>?
        var start: Int?
        for i in days.indices {
            if days[i] == nil {
                if start == nil { start = i }
                let run = start!...i
                if run.count > (best?.count ?? 0) { best = run }
            } else {
                start = nil
            }
        }
        return best
    }
}
