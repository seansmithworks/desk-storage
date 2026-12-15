import AppKit
import Charts
import SwiftUI

/// Everything the popover shows, as plain values, so it renders the same from live or demo data.
struct PopoverState {
    var now: Date
    var volume: VolumeSample?
    var history: History
    var trackedFolders: [String]
    var scanProgress: ScanProgress?
    var scanError: String?
    /// What the cleanup script says it could free; nil when there's no summary to read.
    var reclaimable: Reclaimable?
    /// When the refresh button last ran.
    var checkedAt: Date?
}

struct ScanProgress: Equatable {
    var done: Int
    var total: Int
}

struct PopoverActions {
    var scanNow: () -> Void = {}
    var reveal: (String) -> Void = { _ in }
    /// Opens the cleanup agent on only these rows.
    var cleanUp: ([FreeRow]) -> Void = { _ in }
    /// Re-reads free space and the cleanup summary, and re-measures build folders.
    var refresh: () -> Void = {}
    /// The gear: opens the app menu at the pointer.
    var showMenu: () -> Void = {}
}

/// Free space and range on top, a chart of free space with where cleanup would take it, one list of what can be
/// freed (projects and cleanup groups on one scale), and a footer with the cleanup action.
struct PopoverView: View {
    var state: PopoverState
    var actions = PopoverActions()
    @Binding var period: Period
    /// Off for snapshots: ImageRenderer can't draw a ScrollView.
    var scrolls = true
    /// Rows the person unchecked; everything else with something to free is checked, including rows new since.
    @State var unchecked: Set<String> = []
    @State var sharedExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 380
    private static let maxRowsBeforeScrolling = 6
    private static let listHeight: CGFloat = 380

    var body: some View {
        let rows = rows
        let selected = FreeList.selected(rows, unchecked: unchecked)
        let selectedBytes = selected.reduce(0) { $0 + $1.freeable }
        let total = rows.reduce(0) { $0 + $1.freeable }
        VStack(alignment: .leading, spacing: 14) {
            header
            chart(selectedBytes: selectedBytes, totalFreeable: total)
            Divider()
            list(rows, total: total, selected: selected)
            Divider()
            footer(selected)
        }
        .padding(16)
        .frame(width: Self.width)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            if let v = state.volume {
                Text(Bytes.string(v.available) + " free").font(.system(size: 26, weight: .bold)).tracking(-0.4)
                    + Text(" of \(Bytes.string(v.total))").font(.system(size: 13)).foregroundColor(.secondary)
            } else {
                Text("Free space unavailable").font(.system(size: 15)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Menu {
                Picker("Range", selection: $period) {
                    ForEach(Period.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text(period.title)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Range: \(period.title)")
        }
    }

    // MARK: Chart

    private func chart(selectedBytes: Int64, totalFreeable: Int64) -> some View {
        // The current reading joins the line so the chart ends at the headline's number.
        var samples = state.history.samples
        if let v = state.volume, v.date > (samples.last?.date ?? .distantPast) { samples.append(v) }
        let free = state.volume?.available
        let after = free.flatMap { selectedBytes > 0 ? $0 + selectedBytes : nil }
        let ceiling = free.map { $0 + totalFreeable }
        let motion: Animation? = reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.2)
        return Group {
            if period == .day {
                FreeSpaceLine(samples: samples, now: state.now, free: free, after: after, ceiling: ceiling)
            } else {
                FreeSpaceCandles(samples: samples, days: period.days, now: state.now, free: free, after: after, ceiling: ceiling)
            }
        }
        // Only a checkbox change moves the After mark; opening the popover never animates.
        .animation(motion, value: selectedBytes)
    }

    // MARK: List

    private var rows: [FreeRow] {
        // Folders removed since the last scan drop out right away.
        let projects = (state.history.scans.last?.projects ?? []).filter { p in
            state.trackedFolders.contains { p.path.hasPrefix($0 + "/") }
        }
        return FreeList.rows(reclaimable: state.reclaimable, projects: projects,
                             days: ProjectDay.all(scans: state.history.scans, pulses: state.history.pulses, now: state.now))
    }

    private func headline(total: Int64, selected: [FreeRow], rows: [FreeRow]) -> String {
        let all = rows.filter(\.selectable)
        if all.isEmpty { return "Nothing to free found" }
        if selected.count == all.count { return "\(Bytes.gb(total)) GB can be freed" }
        if selected.isEmpty { return "Nothing selected of \(Bytes.gb(total)) GB" }
        let bytes = selected.reduce(0) { $0 + $1.freeable }
        return (selected.contains(where: \.estimate) ? "Up to " : "") + "\(Bytes.gb(bytes)) GB selected"
    }

    @ViewBuilder private func list(_ rows: [FreeRow], total: Int64, selected: [FreeRow]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(headline(total: total, selected: selected, rows: rows)).font(.system(size: 13, weight: .semibold))
            if let error = state.scanError {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(error).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Try again", action: actions.scanNow).buttonStyle(PressStyle()).foregroundStyle(.tint)
                        .font(.callout).disabled(state.scanProgress != nil)
                }
            }
            if let p = state.scanProgress {
                Text(p.total == 0 ? "Measuring projects…" : "Measuring projects, \(p.done) of \(p.total)…")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if state.trackedFolders.isEmpty {
                Text("Track a folder from the gear menu, like the one that holds your code, to see each project here.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if scrolls && rows.count > Self.maxRowsBeforeScrolling {
                ScrollView { rowStack(rows) }.frame(height: Self.listHeight)
            } else {
                rowStack(rows)
            }
        }
    }

    private func rowStack(_ rows: [FreeRow]) -> some View {
        let scale = Self.scaleMax(rows)
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(rows) { row in
                FreeRowView(row: row, checked: !unchecked.contains(row.id), expanded: sharedExpanded, scaleMax: scale,
                            toggle: { if unchecked.remove(row.id) == nil { unchecked.insert(row.id) } },
                            toggleExpanded: {
                                withAnimation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.2)) { sharedExpanded.toggle() }
                            },
                            reveal: { actions.reveal(row.id) })
            }
            if scale > 0 {
                HStack {
                    Text("0")
                    Spacer()
                    Text("\(Int(Bytes.gigabytes(scale).rounded())) GB")
                }
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .padding(.leading, FreeRowView.contentInset)
                .accessibilityHidden(true)
            }
        }
    }

    /// The shared scale's end: the largest size, peak or freeable amount, rounded up to a whole GB.
    private static func scaleMax(_ rows: [FreeRow]) -> Int64 {
        let largest = rows.map { max($0.size ?? 0, $0.day?.peak ?? 0, $0.freeable) }.max() ?? 0
        return largest == 0 ? 0 : Int64((Bytes.gigabytes(largest)).rounded(.up) * 1e9)
    }

    // MARK: Footer

    private func footer(_ selected: [FreeRow]) -> some View {
        HStack(spacing: 12) {
            Button { actions.cleanUp(selected) } label: {
                Text(selected.isEmpty ? "Nothing selected" : "Clean up \(selected.count) selected…")
            }
            .buttonStyle(ProminentStyle())
            .disabled(selected.isEmpty)
            .accessibilityLabel(selected.isEmpty ? "Nothing selected to clean up"
                                : "Clean up \(selected.count) selected, opens an agent in a terminal")
            Spacer(minLength: 8)
            if let checked {
                Text(Self.ago(checked, now: state.now)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Button(action: actions.refresh) {
                Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .medium)).frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .foregroundStyle(.secondary)
            .accessibilityLabel(checked.map { "Check again, last checked \(Self.ago($0, now: state.now))" } ?? "Check again")
            Button(action: actions.showMenu) {
                Image(systemName: "gearshape").font(.system(size: 14)).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .foregroundStyle(.secondary)
            .accessibilityLabel("Settings")
        }
    }

    /// The newest of the cleanup summary, the last build-folder pulse, and the last press of refresh.
    private var checked: Date? {
        [state.reclaimable?.generatedAt, state.history.pulses.last?.date, state.checkedAt].compactMap { $0 }.max()
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    /// "just now", or "1 hour ago".
    static func ago(_ date: Date, now: Date) -> String {
        now.timeIntervalSince(date) < 60 ? "just now" : relativeFormatter.localizedString(for: date, relativeTo: now)
    }
}

// MARK: - Buttons

/// Every button shrinks slightly while pressed, unless Reduce Motion is on.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Pressed(configuration: configuration)
    }

    private struct Pressed: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .opacity(enabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.15), value: configuration.isPressed)
        }
    }
}

/// The footer's filled action. Drawn by hand: AppKit-backed bordered buttons don't render in ImageRenderer.
struct ProminentStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Filled(configuration: configuration)
    }

    private struct Filled: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(enabled ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(enabled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.08))))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.15), value: configuration.isPressed)
        }
    }
}

// MARK: - Rows

struct FreeRowView: View {
    var row: FreeRow
    var checked: Bool
    var expanded: Bool
    var scaleMax: Int64
    var toggle: () -> Void
    var toggleExpanded: () -> Void
    var reveal: () -> Void

    private static let checkboxSize: CGFloat = 16
    private static let gap: CGFloat = 10
    /// Where names, bars and the scale start: past the checkbox column.
    static let contentInset = checkboxSize + gap

    private var muted: Bool { !row.selectable }

    private var amountText: String {
        switch row.kind {
        case .project: return "\(Bytes.gb(row.freeable)) of \(Bytes.gb(row.size ?? 0)) GB"
        case .buildFiles, .sharedCaches: return (row.estimate ? "up to " : "") + "\(Bytes.gb(row.freeable)) GB"
        }
    }

    private var amount: Text {
        let number = Text(Bytes.gb(row.freeable)).foregroundColor(muted ? .secondary : .primary).fontWeight(.medium)
        switch row.kind {
        case .project:
            return number + Text(" of \(Bytes.gb(row.size ?? 0)) GB").foregroundColor(.secondary)
        case .buildFiles, .sharedCaches:
            return Text(row.estimate ? "up to " : "").foregroundColor(.secondary) + number + Text(" GB").foregroundColor(.secondary)
        }
    }

    private var subtitle: String {
        switch row.kind {
        case .project:
            let kind = !row.selectable ? "Nothing to free"
                : row.groups.allSatisfy { $0.name == FreeList.buildFilesCategory } ? "Build files"
                : row.groups.map(\.name).joined(separator: ", ")
            guard let day = row.day else { return kind }
            let change = abs(day.change) < 50_000_000 ? "no change today"
                : (day.change > 0 ? "+" : "−") + "\(Bytes.gb(abs(day.change))) GB today"
            return "\(kind) · \(change)"
        case .buildFiles:
            return "Build files"
        case .sharedCaches:
            return "Caches, no project · rebuilt when needed"
        }
    }

    /// Today's high point, shown only when it's at least 1 GB above the size now.
    private var peak: Int64? {
        guard let day = row.day, let size = row.size, day.peak - size >= 1_000_000_000 else { return nil }
        return day.peak
    }

    var body: some View {
        HStack(alignment: .top, spacing: Self.gap) {
            if row.selectable {
                Checkbox(checked: checked, label: "Include \(row.name) in cleanup, \(amountText)", toggle: toggle)
                    .frame(width: Self.checkboxSize, height: Self.checkboxSize)
            } else {
                Color.clear.frame(width: Self.checkboxSize, height: Self.checkboxSize)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(row.name).font(.system(size: 13)).foregroundStyle(muted ? .secondary : .primary)
                        .lineLimit(1).truncationMode(.middle)
                    if row.day?.notPruned == true { NotPrunedChip() }
                    if row.kind == .sharedCaches { disclosure }
                    Spacer(minLength: 8)
                    amount.font(.system(size: 13)).monospacedDigit().lineLimit(1).layoutPriority(1)
                }
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                RowBar(size: row.size ?? row.freeable, freeable: row.freeable, peak: peak, muted: muted, scaleMax: scaleMax)
                    .padding(.top, 2)
                if row.kind == .sharedCaches && expanded { groups.transition(.opacity) }
            }
        }
        .help(row.groups.flatMap { $0.items.map { Reclaimable.displayPath($0.path) } }.joined(separator: "\n"))
        // Build files' why ("Xcode rebuilds them…") stays reachable without breaking the two-line shape.
        .accessibilityHint(row.kind == .buildFiles ? row.groups.first?.why ?? "" : "")
        .contextMenu {
            if row.kind == .project { Button("Reveal in Finder", action: reveal) }
        }
    }

    private var disclosure: some View {
        Button(action: toggleExpanded) {
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .frame(width: 18, height: 16).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .foregroundStyle(.secondary)
        .accessibilityLabel(expanded ? "Hide shared cache groups" : "Show shared cache groups")
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(row.groups, id: \.name) { g in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(g.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text((g.estimate == true ? "up to " : "") + Bytes.string(g.bytes)).font(.system(size: 12)).monospacedDigit()
                    }
                    if let why = g.why {
                        Text(why).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.top, 4)
    }
}

/// Marks a project that grew today and is still near its peak an hour after it stopped growing.
struct NotPrunedChip: View {
    var body: some View {
        Text("not pruned")
            .font(.system(size: 10, weight: .semibold)).textCase(.uppercase).tracking(0.4)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(Color.primary, lineWidth: 1))
            .fixedSize()
            .accessibilityLabel("not pruned: still near today's peak")
    }
}

/// A checkbox drawn by hand so it renders in snapshots; a real Button that reads as a checkbox to VoiceOver.
struct Checkbox: View {
    var checked: Bool
    var label: String
    var toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(checked ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.clear))
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(checked ? Color.clear : Color.secondary, lineWidth: 1)
                if checked {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
        .accessibilityValue(checked ? "checked" : "unchecked")
        .accessibilityAddTraits(.isToggle)
    }
}

/// One row's bar on the list's shared scale: grey is the size now, the dark end what cleanup frees,
/// and a thin line runs out to today's peak when there's one worth showing.
struct RowBar: View {
    var size: Int64
    var freeable: Int64
    var peak: Int64?
    var muted: Bool
    var scaleMax: Int64

    private static let height: CGFloat = 6
    private static let labelHeight: CGFloat = 13

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x = { (bytes: Int64) in scaleMax > 0 ? w * CGFloat(Double(bytes) / Double(scaleMax)) : 0 }
            let barY = peak == nil ? 0 : Self.labelHeight
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.primary.opacity(muted ? 0.15 : 0.3))
                    .frame(width: max(x(size), 2), height: Self.height)
                    .offset(y: barY)
                if freeable > 0 {
                    Rectangle().fill(Color.primary.opacity(0.85))
                        .frame(width: max(x(freeable), 2), height: Self.height)
                        .offset(x: x(size) - max(x(freeable), 2), y: barY)
                }
                if let peak {
                    Rectangle().fill(Color.primary.opacity(0.45))
                        .frame(width: max(x(peak) - x(size), 0), height: 1)
                        .offset(x: x(size), y: barY + Self.height / 2 - 0.5)
                    Rectangle().fill(Color.primary.opacity(0.45))
                        .frame(width: 1, height: Self.height)
                        .offset(x: x(peak) - 1, y: barY)
                    Text("peak \(Bytes.gb(peak))").font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
                        .fixedSize()
                        .frame(width: 80, alignment: .trailing)
                        .offset(x: x(peak) - 80)
                }
            }
        }
        .frame(height: Self.height + (peak == nil ? 0 : Self.labelHeight))
        .accessibilityHidden(true)
    }
}

// MARK: - Charts

/// The GB axis both charts share: a range around the values with tick marks on round numbers.
enum GBAxis {
    static func scale(_ values: [Double]) -> (domain: ClosedRange<Double>, ticks: [Double]) {
        guard let lo = values.min(), let hi = values.max() else { return (0...10, [0, 10]) }
        // At least 20 GB tall so small wobbles stay small.
        let span = max(hi - lo, 20)
        let step = [5.0, 10, 20, 50, 100, 200].first { span / $0 <= 4 } ?? 500
        let bottom = max(0, ((lo - span * 0.1) / step).rounded(.down) * step)
        let top = ((hi + span * 0.05) / step).rounded(.up) * step
        return (bottom...top, Array(stride(from: bottom, through: top, by: step)))
    }

    @AxisContentBuilder static func marks(_ ticks: [Double]) -> some AxisContent {
        AxisMarks(position: .trailing, values: ticks) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
            AxisValueLabel { if let gb = value.as(Double.self) { Text("\(Int(gb)) GB").monospacedDigit() } }
        }
    }

    /// "After: up to N GB" above the plot, over the dashed reach. Its line is kept when nothing is checked so the chart doesn't jump.
    static func afterLine(_ after: Int64?) -> some View {
        Text("After: up to \(Bytes.gb(after ?? 0)) GB")
            .font(.system(size: 11, weight: .semibold)).monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .trailing)
            .opacity(after == nil ? 0 : 1)
            .accessibilityHidden(true)
    }
}

/// 24 hours: free space as a line, a dot at now, and a dashed reach up to free space after the checked cleanup.
struct FreeSpaceLine: View {
    var samples: [VolumeSample]
    var now: Date
    var free: Int64?
    var after: Int64?
    var ceiling: Int64?

    private static let interval: TimeInterval = 24 * 60 * 60
    private static let maxPoints = 96

    var body: some View {
        let start = now.addingTimeInterval(-Self.interval)
        let points = Downsample.samples(samples.filter { $0.date >= start }, buckets: Self.maxPoints)
        let values = points.map { Bytes.gigabytes($0.available) } + [ceiling].compactMap { $0.map(Bytes.gigabytes) }
        let axis = GBAxis.scale(values)
        // A little room past now so the dot and the After cap aren't cut at the edge.
        let pad = Self.interval * 0.015
        VStack(alignment: .leading, spacing: 4) {
            GBAxis.afterLine(after)
            Chart {
                ForEach(points, id: \.date) { s in
                    LineMark(x: .value("Time", s.date), y: .value("Free", Bytes.gigabytes(s.available)))
                        .foregroundStyle(Color.primary)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
                if let free, let after {
                    RuleMark(x: .value("Now", now), yStart: .value("Free", Bytes.gigabytes(free)),
                             yEnd: .value("After", Bytes.gigabytes(after)))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                    RuleMark(xStart: .value("Now", now.addingTimeInterval(-pad)), xEnd: .value("Now", now.addingTimeInterval(pad)),
                             y: .value("After", Bytes.gigabytes(after)))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                }
                if let free {
                    PointMark(x: .value("Now", now), y: .value("Free", Bytes.gigabytes(free)))
                        .foregroundStyle(Color.primary)
                        .symbolSize(28)
                }
            }
            .chartXScale(domain: start...now.addingTimeInterval(pad))
            .chartYScale(domain: axis.domain)
            .chartXAxis {
                AxisMarks(values: [start, now]) { value in
                    AxisValueLabel(anchor: value.index == 0 ? .topLeading : .topTrailing) {
                        Text(value.index == 0 ? "24h ago" : "now")
                    }
                }
            }
            .chartYAxis { GBAxis.marks(axis.ticks) }
            .overlay {
                if points.count < 2 { Text("No history yet").font(.caption).foregroundStyle(.secondary) }
            }
            .frame(height: 136)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary(points))
    }

    private func summary(_ points: [VolumeSample]) -> String {
        var text = "Free space over the last 24 hours"
        if let first = points.first, let last = points.last, points.count > 1 {
            text += ", from \(Bytes.string(first.available)) to \(Bytes.string(last.available))"
        } else {
            text += ", no history yet"
        }
        if let after { text += ". Up to \(Bytes.string(after)) after the checked cleanup" }
        return text
    }
}

/// 7 and 30 days: one candle per day. The thin line runs from the day's low to its high free space; the body from where
/// the day started to where it ended, filled when the disk filled up, outlined when space was freed.
struct FreeSpaceCandles: View {
    var samples: [VolumeSample]
    var days: Int
    var now: Date
    var free: Int64?
    var after: Int64?
    var ceiling: Int64?

    var body: some View {
        let candles = Candles.days(samples, count: days, now: now)
        let values = candles.compactMap { $0 }.flatMap { [Bytes.gigabytes($0.low), Bytes.gigabytes($0.high)] }
            + [ceiling].compactMap { $0.map(Bytes.gigabytes) }
        let axis = GBAxis.scale(values)
        let minBody = (axis.domain.upperBound - axis.domain.lowerBound) * 0.012
        let width = days > 7 ? 0.32 : 0.2
        let today = Double(days - 1)
        VStack(alignment: .leading, spacing: 4) {
            GBAxis.afterLine(after)
            Chart {
                ForEach(candles.indices, id: \.self) { i in
                    if let c = candles[i] {
                        candle(c, x: Double(i), halfWidth: width, minBody: minBody)
                    }
                }
                if let free, let after {
                    RuleMark(x: .value("Day", today), yStart: .value("Free", Bytes.gigabytes(free)),
                             yEnd: .value("After", Bytes.gigabytes(after)))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                    RuleMark(xStart: .value("Day", today - width), xEnd: .value("Day", today + width),
                             y: .value("After", Bytes.gigabytes(after)))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                }
            }
            .chartXScale(domain: -0.5...(Double(days) - 0.5))
            .chartYScale(domain: axis.domain)
            .chartYAxis { GBAxis.marks(axis.ticks) }
            .chartXAxis {
                AxisMarks(values: labelled.map(Double.init)) { value in
                    // A month's days are narrow: "Today" hangs left of its candle so it isn't cut at the edge.
                    AxisValueLabel(anchor: days > 7 && value.index == value.count - 1 ? .topTrailing : .top,
                                   collisionResolution: .disabled) {
                        if let i = value.as(Double.self) { Text(label(Int(i))).monospacedDigit() }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    if let gap = Candles.longestGap(candles), let plot = proxy.plotFrame,
                       let x0 = proxy.position(forX: Double(gap.lowerBound) - 0.5),
                       let x1 = proxy.position(forX: Double(gap.upperBound) + 0.5) {
                        let frame = geo[plot]
                        Text("No history yet").font(.caption).foregroundStyle(.secondary)
                            .frame(width: max(x1 - x0, 0))
                            .position(x: frame.minX + (x0 + x1) / 2, y: frame.midY)
                    }
                }
            }
            .frame(height: 130)
            Text("Each day: thin line is low to high free space; solid filled up, outline freed up.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary(candles))
    }

    /// Which days get a label: every day for a week; every fifth counting back from today for a month.
    private var labelled: [Int] {
        days <= 7 ? Array(0..<days) : (0..<days).filter { (days - 1 - $0) % 5 == 0 }
    }

    private func label(_ i: Int) -> String {
        if i == days - 1 { return "Today" }
        let date = Calendar.current.date(byAdding: .day, value: i - (days - 1), to: now) ?? now
        return String(Calendar.current.component(.day, from: date))
    }

    @ChartContentBuilder
    private func candle(_ c: DayCandle, x: Double, halfWidth: Double, minBody: Double) -> some ChartContent {
        let open = Bytes.gigabytes(c.open), close = Bytes.gigabytes(c.close)
        let mid = (open + close) / 2
        let lo = min(min(open, close), mid - minBody / 2), hi = max(max(open, close), mid + minBody / 2)
        // The wick stops at the body so an outlined body stays empty inside.
        RuleMark(x: .value("Day", x), yStart: .value("Free", Bytes.gigabytes(c.low)), yEnd: .value("Free", lo))
            .foregroundStyle(Color.primary).lineStyle(StrokeStyle(lineWidth: 1))
        RuleMark(x: .value("Day", x), yStart: .value("Free", hi), yEnd: .value("Free", Bytes.gigabytes(c.high)))
            .foregroundStyle(Color.primary).lineStyle(StrokeStyle(lineWidth: 1))
        if c.filledUp {
            RectangleMark(xStart: .value("Day", x - halfWidth), xEnd: .value("Day", x + halfWidth),
                          yStart: .value("Free", lo), yEnd: .value("Free", hi))
                .foregroundStyle(Color.primary)
        } else {
            RuleMark(xStart: .value("Day", x - halfWidth), xEnd: .value("Day", x + halfWidth), y: .value("Free", lo))
                .foregroundStyle(Color.primary).lineStyle(StrokeStyle(lineWidth: 1.2))
            RuleMark(xStart: .value("Day", x - halfWidth), xEnd: .value("Day", x + halfWidth), y: .value("Free", hi))
                .foregroundStyle(Color.primary).lineStyle(StrokeStyle(lineWidth: 1.2))
            RuleMark(x: .value("Day", x - halfWidth), yStart: .value("Free", lo), yEnd: .value("Free", hi))
                .foregroundStyle(Color.primary).lineStyle(StrokeStyle(lineWidth: 1.2))
            RuleMark(x: .value("Day", x + halfWidth), yStart: .value("Free", lo), yEnd: .value("Free", hi))
                .foregroundStyle(Color.primary).lineStyle(StrokeStyle(lineWidth: 1.2))
        }
    }

    private func summary(_ candles: [DayCandle?]) -> String {
        var text = "Free space by day over the last \(days) days"
        if let today = candles.last ?? nil {
            text += ". Today: low \(Bytes.string(today.low)), high \(Bytes.string(today.high)), now \(Bytes.string(today.close))"
        }
        let missing = candles.filter { $0 == nil }.count
        if missing > 0 { text += ". \(missing) days have no history yet" }
        if let after { text += ". Up to \(Bytes.string(after)) after the checked cleanup" }
        return text
    }
}
