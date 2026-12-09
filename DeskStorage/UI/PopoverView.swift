import AppKit
import Charts
import SwiftUI

/// Text-safe orange: darker on light backgrounds, where system orange fails contrast.
let deltaOrange = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? .systemOrange : NSColor(srgbRed: 0xC9 / 255, green: 0x34 / 255, blue: 0, alpha: 1)
})

/// Everything the popover shows, as plain values, so it renders the same from live or demo data.
struct PopoverState {
    var now: Date
    var volume: VolumeSample?
    var history: History
    var trackedFolders: [String]
    var scanProgress: ScanProgress?
    var scanError: String?
    /// What the cleanup script says it could free; nil hides the section.
    var reclaimable: Reclaimable?
}

struct ScanProgress: Equatable {
    var done: Int
    var total: Int
}

struct PopoverActions {
    var scanNow: () -> Void = {}
    var reveal: (String) -> Void = { _ in }
    var trackFolder: () -> Void = {}
    var cleanUp: () -> Void = {}
    /// The gear: opens the app menu at the pointer.
    var showMenu: () -> Void = {}
}

/// Free space headline, a free-space chart, tracked projects by size, and a footer.
/// Built from plain SwiftUI shapes and text only (no AppKit-backed controls) so `ImageRenderer` can draw it.
struct PopoverView: View {
    var state: PopoverState
    var actions = PopoverActions()
    @State var period: Period = .week
    /// Off for snapshots: ImageRenderer can't draw a ScrollView.
    var scrolls = true
    /// Can free lists the largest few groups until asked for the rest.
    @State var showAllCategories = false
    /// The Can free group showing its paths, by name; one at a time.
    @State var expandedCategory: String?

    static let width: CGFloat = 360
    private static let maxVisibleRows = 8
    private static let rowHeight: CGFloat = 26
    private static let collapsedCategories = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            FreeSpaceChart(samples: state.history.samples, drops: state.history.drops, period: period, now: state.now)
                .frame(height: 112)
            if let drop = latestDrop { dropNote(drop) }
            Divider()
            if let r = state.reclaimable, r.totalBytes > 0 {
                canFree(r)
                Divider()
            }
            if let error = state.scanError {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(error).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Try again", action: actions.scanNow).buttonStyle(.plain).foregroundStyle(.tint)
                        .font(.callout).disabled(state.scanProgress != nil)
                }
            }
            projects
            Divider()
            footer
        }
        .padding(14)
        .frame(width: Self.width)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            if let v = state.volume {
                Text(Bytes.string(v.available) + " free").font(.system(size: 22, weight: .semibold))
                    + Text(" of \(Bytes.string(v.total))").font(.system(size: 15)).foregroundColor(.secondary)
            } else {
                Text("Free space unavailable").font(.system(size: 15)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            PeriodToggle(period: $period)
        }
    }

    // MARK: Drops

    /// The most recent drop inside the period.
    private var latestDrop: DropEvent? {
        let start = state.now.addingTimeInterval(-period.interval)
        return state.history.drops.last { $0.start >= start }
    }

    private func dropNote(_ drop: DropEvent) -> some View {
        var text = "Fell \(Bytes.string(drop.bytes)) \(Self.when(drop.start, now: state.now))"
        switch drop.attributedTo {
        case nil: text += ". Next scan shows what grew."
        case let names? where names.isEmpty: text += ". No tracked project grew."
        case let names?: text += ". Grew most: \(names.joined(separator: ", "))."
        }
        return Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private static let whenFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static func when(_ date: Date, now: Date) -> String {
        let f = whenFormatter
        f.dateFormat = Calendar.current.isDate(date, inSameDayAs: now) ? "'at' h:mm a"
            : now.timeIntervalSince(date) < 6 * 24 * 60 * 60 ? "EEEE 'at' h:mm a" : "MMM d 'at' h:mm a"
        return f.string(from: date)
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    /// "just now", or "5 minutes ago".
    private static func ago(_ date: Date, now: Date) -> String {
        now.timeIntervalSince(date) < 60 ? "just now" : relativeFormatter.localizedString(for: date, relativeTo: now)
    }

    // MARK: Can free

    private func canFree(_ r: Reclaimable) -> some View {
        let stale = r.isStale(now: state.now)
        let hidden = r.categories.count - Self.collapsedCategories
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Bytes.string(r.totalBytes)) can be freed").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                Button("Clean up…", action: actions.cleanUp).buttonStyle(.plain).foregroundStyle(.tint).font(.system(size: 13))
            }
            ForEach(Array(r.top(showAllCategories ? r.categories.count : Self.collapsedCategories).enumerated()), id: \.offset) { _, c in
                ReclaimableRow(category: c, expanded: expandedCategory == c.name) {
                    expandedCategory = expandedCategory == c.name ? nil : c.name
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(Self.checked(r.generatedAt, now: state.now, stale: stale)).font(.caption).foregroundStyle(.tertiary)
                Spacer(minLength: 8)
                if hidden > 0 {
                    Button(showAllCategories ? "Show fewer" : "Show \(hidden) more") { showAllCategories.toggle() }
                        .buttonStyle(.plain).foregroundStyle(.tint).font(.caption)
                        .accessibilityLabel(showAllCategories ? "Show fewer cleanup groups" : "Show \(hidden) more cleanup groups")
                }
            }
        }
    }

    private static func checked(_ date: Date, now: Date, stale: Bool) -> String {
        let when = ago(date, now: now)
        return stale ? "Stale, checked \(when)" : "Checked \(when)"
    }

    // MARK: Projects

    private var rows: [ProjectRow] {
        let all = Growth.rows(scans: state.history.scans, period: period.interval, now: state.now)
        // Folders removed since the last scan drop out right away.
        return all.filter { row in state.trackedFolders.contains { row.path.hasPrefix($0 + "/") } }
    }

    @ViewBuilder private var projects: some View {
        let rows = rows
        if state.trackedFolders.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Track a folder, like the one that holds your code, to see which projects grow and when.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Track Folder…", action: actions.trackFolder).buttonStyle(.plain).foregroundStyle(.tint)
            }
        } else if rows.isEmpty {
            Text(state.scanProgress == nil ? "No projects found yet." : "Measuring projects…")
                .font(.callout).foregroundStyle(.secondary)
        } else if scrolls && rows.count > Self.maxVisibleRows {
            ScrollView { list(rows) }
                .frame(height: CGFloat(Self.maxVisibleRows) * Self.rowHeight)
        } else {
            list(rows)
        }
    }

    private func list(_ rows: [ProjectRow]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                ProjectRowView(row: row, reveal: { actions.reveal(row.path) })
                    .frame(height: Self.rowHeight)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            if !state.trackedFolders.isEmpty {
                Button(action: actions.scanNow) {
                    Text("Scan Now")
                }
                .buttonStyle(.plain)
                .foregroundStyle(state.scanProgress == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .disabled(state.scanProgress != nil)
            }

            if state.scanProgress != nil { ProgressView().controlSize(.small) }
            Text(scanStatus).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Button(action: actions.showMenu) {
                Image(systemName: "gearshape").font(.system(size: 14))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("More")
        }
    }

    private var scanStatus: String {
        if let p = state.scanProgress { return p.total == 0 ? "Scanning…" : "Scanning \(p.done) of \(p.total)…" }
        guard let last = state.history.scans.last?.date else { return state.trackedFolders.isEmpty ? "" : "Not scanned yet" }
        return "Scanned " + Self.ago(last, now: state.now)
    }
}

/// 24h / 7d / 30d. Drawn by hand: SwiftUI's segmented Picker is an AppKit control that ImageRenderer can't draw.
struct PeriodToggle: View {
    @Binding var period: Period

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Period.allCases) { p in
                Button { period = p } label: {
                    Text(p.rawValue)
                        .font(.system(size: 11, weight: p == period ? .semibold : .regular))
                        .monospacedDigit()
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background {
                            if p == period {
                                RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.12))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(p == period ? .primary : .secondary)
                .accessibilityLabel(p.spoken)
                .accessibilityAddTraits(p == period ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Time range")
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.12)))
    }
}

struct ProjectRowView: View {
    var row: ProjectRow
    var reveal: () -> Void
    @State private var hovered = false

    private var spokenDelta: String {
        guard let delta = row.delta else { return "" }
        if abs(delta) < 1_000_000 { return ", no change" }
        return (delta > 0 ? ", up " : ", down ") + Bytes.string(abs(delta))
    }

    var body: some View {
        Button(action: reveal) {
            HStack(spacing: 10) {
                Text(row.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
                Sparkline(points: row.points).frame(width: 44, height: 12).accessibilityHidden(true)
                Text(row.delta.map(Bytes.delta) ?? "–")
                    .font(.caption).monospacedDigit()
                    .foregroundStyle((row.delta ?? 0) >= 1_000_000_000 ? AnyShapeStyle(deltaOrange) : AnyShapeStyle(.secondary))
                    .frame(width: 58, alignment: .trailing)
                Text(Bytes.string(row.bytes)).monospacedDigit().frame(width: 56, alignment: .trailing)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 6)
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 5).fill(hovered ? Color.primary.opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.name), \(Bytes.string(row.bytes))\(spokenDelta), reveal in Finder")
        .help("Reveal in Finder")
    }
}

/// One Can free group: name, size and why it's safe. A button that shows where the group lives.
struct ReclaimableRow: View {
    var category: Reclaimable.Category
    var expanded: Bool
    var toggle: () -> Void
    @State private var hovered = false

    /// Paths past this many collapse into an "and N more" line, so a group of dozens can't outgrow the screen.
    private static let maxPaths = 5

    private var size: String { (category.estimate == true ? "up to " : "") + Bytes.string(category.bytes) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 10)
                        Text(category.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        Text(size).monospacedDigit().lineLimit(1).frame(minWidth: 56, alignment: .trailing)
                    }
                    .font(.system(size: 13))
                    if let why = category.why {
                        Text(why).font(.caption).lineLimit(1).truncationMode(.tail).padding(.leading, 14)
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5).fill(hovered ? Color.primary.opacity(0.08) : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, -6)
            .onHover { hovered = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(category.name), \(size)\(category.why.map { ". " + $0 } ?? ""). \(expanded ? "Hide" : "Show") where it lives")
            if expanded { paths }
        }
    }

    private var paths: some View {
        let items = category.items.sorted { $0.bytes > $1.bytes }
        let rest = items.dropFirst(Self.maxPaths)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(items.prefix(Self.maxPaths).enumerated()), id: \.offset) { _, item in
                HStack(spacing: 10) {
                    Text(Reclaimable.displayPath(item.path)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    if items.count > 1 { Text(Bytes.string(item.bytes)).monospacedDigit() }
                }
            }
            if !rest.isEmpty {
                Text("and \(rest.count) more, \(Bytes.string(rest.reduce(0) { $0 + $1.bytes }))")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .padding(.leading, 14)
    }
}

/// A tiny size-over-time line; flat when there's one point.
struct Sparkline: View {
    var points: [Int64]

    var body: some View {
        Canvas { ctx, size in
            guard let lo = points.min(), let hi = points.max() else { return }
            // Floor the vertical span at 5% of the size (and 50 MB) so scan-to-scan jitter draws nearly flat.
            let floor = max(Double(hi) * 0.05, 50_000_000)
            let span = max(Double(hi - lo), floor)
            let base = Double(lo) - (span - Double(hi - lo)) / 2
            let step = points.count > 1 ? size.width / CGFloat(points.count - 1) : 0
            var path = Path()
            for (i, p) in points.enumerated() {
                let y = size.height * (1 - CGFloat((Double(p) - base) / span))
                let pt = CGPoint(x: points.count > 1 ? CGFloat(i) * step : 0, y: y)
                i == 0 ? path.move(to: pt) : path.addLine(to: pt)
            }
            if points.count == 1 { path.addLine(to: CGPoint(x: size.width, y: size.height / 2)) }
            ctx.stroke(path, with: .style(.secondary), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        }
    }
}

/// Free space over the period, with drops marked where they began.
struct FreeSpaceChart: View {
    var samples: [VolumeSample]
    var drops: [DropEvent]
    var period: Period
    var now: Date

    private static let maxPoints = 200

    private var start: Date { now.addingTimeInterval(-period.interval) }

    /// GB range around the data with some headroom, at least 10 GB tall so small wobbles stay small.
    private static func domain(_ points: [VolumeSample]) -> ClosedRange<Double> {
        let values = points.map { Bytes.gigabytes($0.available) }
        guard let lo = values.min(), let hi = values.max() else { return 0...1 }
        let pad = max((hi - lo) * 0.25, 5)
        return max(0, lo - pad)...(hi + pad)
    }

    private func summary(points: [VolumeSample], drops: [DropEvent]) -> String {
        var text = "Free space over the last \(period.spoken)"
        if let first = points.first, let last = points.last {
            text += ", from \(Bytes.string(first.available)) to \(Bytes.string(last.available))"
        }
        if let biggest = drops.max(by: { $0.bytes < $1.bytes }) {
            text += ". Largest drop \(Bytes.string(biggest.bytes))"
        }
        return text
    }

    var body: some View {
        let points = Downsample.samples(samples.filter { $0.date >= start }, buckets: Self.maxPoints)
        let marks = drops.filter { $0.start >= start }
        // Only the largest drop gets a label; drops close together would stack theirs into a smear.
        let labeled = marks.max { $0.bytes < $1.bytes }?.id
        let domain = Self.domain(points)
        // Until the history spans half an hour there's no line worth drawing.
        if points.count < 2 || points.last!.date.timeIntervalSince(points.first!.date) < 30 * 60 {
            RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05))
                .overlay(Text("Collecting free-space history…").font(.caption).foregroundStyle(.secondary))
        } else {
            Chart {
                ForEach(points, id: \.date) { s in
                    AreaMark(x: .value("Time", s.date), yStart: .value("Floor", domain.lowerBound),
                             yEnd: .value("Free", Bytes.gigabytes(s.available)))
                        .foregroundStyle(.linearGradient(colors: [Color.accentColor.opacity(0.25), Color.accentColor.opacity(0.02)],
                                                         startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Time", s.date), y: .value("Free", Bytes.gigabytes(s.available)))
                        .foregroundStyle(Color.accentColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.monotone)
                }
                ForEach(marks) { d in
                    RuleMark(x: .value("Drop", d.start))
                        .foregroundStyle(.orange)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 2]))
                        .annotation(position: .top, spacing: 2, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            if d.id == labeled {
                                Text("−" + Bytes.string(d.bytes)).font(.system(size: 11, weight: .medium)).foregroundStyle(deltaOrange)
                            }
                        }
                }
            }
            .chartXScale(domain: start...now)
            .chartYScale(domain: domain)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel { if let gb = value.as(Double.self) { Text("\(Int(gb.rounded())) GB") } }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: period == .day ? .dateTime.hour() : .dateTime.month(.abbreviated).day())
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary(points: points, drops: marks))
        }
    }
}
