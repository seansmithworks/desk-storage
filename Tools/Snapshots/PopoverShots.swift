import AppKit
import SwiftUI

/// Renders the real `PopoverView` with `ImageRenderer`, light and dark side by side.
@MainActor
enum PopoverShots {
    /// Can free as it opens, with every group shown, and with one group's paths shown.
    enum CanFree { case collapsed, showAll, paths }

    static func render(_ state: PopoverState, period: Period = .week, canFree: CanFree = .collapsed, to url: URL) throws {
        // The paths shot opens the largest group with several paths, so their sizes show too.
        let expanded = canFree == .paths
            ? (state.reclaimable?.top(.max).first { $0.items.count > 1 } ?? state.reclaimable?.top(1).first)?.name : nil
        let pair = HStack(alignment: .top, spacing: 32) {
            panel(state, period: period, showAll: canFree != .collapsed, expanded: expanded, scheme: .light)
            panel(state, period: period, showAll: canFree != .collapsed, expanded: expanded, scheme: .dark)
        }
        .padding(32)
        .background(Color(white: 0.82))

        let renderer = ImageRenderer(content: pair)
        renderer.scale = 2
        guard let cg = renderer.cgImage else { throw SnapshotError.render }
        try Bitmap.writePNG(NSBitmapImageRep(cgImage: cg), to: url)
    }

    private static func panel(_ state: PopoverState, period: Period, showAll: Bool, expanded: String?,
                              scheme: ColorScheme) -> some View {
        PopoverView(state: state, period: period, scrolls: false, showAllCategories: showAll, expandedCategory: expanded)
            .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.97))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .environment(\.colorScheme, scheme)
    }
}

enum SnapshotError: Error { case render }

/// Seeded, made-up data: no real paths or project names.
enum DemoData {
    static let folder = "/demo/Code"

    static func state(now: Date) -> PopoverState {
        var rng = SeededRandom(seed: 7)
        let gb: Double = 1e9
        let total = Int64(460 * gb)

        // 30 days of 15-minute samples: a slow slide from 71 GB free to 54, with daily wobble and one sharp drop.
        let dropAt = now.addingTimeInterval(-26 * 3600)
        var samples: [VolumeSample] = []
        var t = now.addingTimeInterval(-30 * 24 * 3600)
        while t <= now {
            let progress = 1 - now.timeIntervalSince(t) / (30 * 24 * 3600)
            var free = 71 - 9.6 * progress + 1.4 * sin(progress * 60) + rng.next(-0.25, 0.25)
            if t >= dropAt { free -= 7.4 }
            samples.append(VolumeSample(date: t, available: Int64(free * gb), total: total))
            t.addTimeInterval(15 * 60)
        }
        samples[samples.count - 1].available = Int64(54.2 * gb)
        let drops = (0..<samples.count).reduce(into: [DropEvent]()) { drops, i in
            if samples[i].date.timeIntervalSince(dropAt) > -3600, samples[i].date.timeIntervalSince(dropAt) < 3600 {
                drops = DropDetector.update(drops, samples: Array(samples[max(0, i - 8)...i]))
            }
        }

        // Every 6 hours for 30 days. (name, size 30 days ago in GB, growth over the month in GB, step at drop)
        let projects: [(String, Double, Double, Double)] = [
            ("atlas-web", 14.2, 4.1, 3.9), ("notes-ios", 9.8, 2.6, 3.1), ("design-system", 6.1, 0.4, 0),
            ("ml-sandbox", 12.5, -1.8, 0), ("pico-api", 3.3, 0.2, 0), ("docs-site", 2.1, 0.9, 0),
            ("game-proto", 1.4, 0, 0), ("cli-tools", 0.6, 0.05, 0),
        ]
        var scans: [ProjectScan] = []
        t = now.addingTimeInterval(-30 * 24 * 3600 + 1800)
        while t <= now {
            let progress = 1 - now.timeIntervalSince(t) / (30 * 24 * 3600)
            let sizes = projects.map { name, start, growth, step in
                let bytes = (start + growth * progress + (t > dropAt ? step : 0)) * (1 + rng.next(-0.002, 0.002)) * gb
                return ProjectSize(path: "\(folder)/\(name)", name: name, bytes: Int64(bytes))
            }
            scans.append(ProjectScan(date: t, projects: sizes))
            t.addTimeInterval(6 * 3600)
        }
        let attributed = DropDetector.attribute(drops, previous: scans.last { $0.date < dropAt },
                                                latest: scans.first { $0.date > dropAt }!)

        return PopoverState(now: now, volume: samples.last, history: History(samples: samples, scans: scans, drops: attributed),
                            trackedFolders: [folder], scanProgress: nil,
                            reclaimable: Reclaimable(version: 1, generatedAt: now.addingTimeInterval(-2 * 3600), totalBytes: Int64(23.9 * gb),
                                                     categories: demoCategories))
    }

    private static let demoCategories: [Reclaimable.Category] = {
        let gb: Double = 1e9
        func item(_ path: String, _ size: Double) -> Reclaimable.Category.Item { .init(path: path, bytes: Int64(size * gb)) }
        return [
            .init(name: "Simulators", bytes: Int64(11.2 * gb), why: "Unavailable iOS simulators. Xcode no longer runs them.",
                  items: [item("/demo/Library/Developer/CoreSimulator/Devices", 11.2)]),
            .init(name: "Xcode DerivedData", bytes: Int64(7.9 * gb), why: "Xcode build files. Xcode rebuilds them; next build is slower.",
                  items: [item("/demo/Library/Developer/Xcode/DerivedData", 7.9)]),
            .init(name: "npm cache", bytes: Int64(2.6 * gb), why: "Downloaded packages. npm fetches them again when needed.",
                  items: [item("/demo/.npm", 2.6)]),
            .init(name: "pnpm store", bytes: Int64(1.6 * gb), why: "Packages no project uses. Pruned, not wiped.", estimate: true,
                  items: [item("/demo/Library/pnpm/store/v10", 1.6)]),
            .init(name: "Playwright cache", bytes: Int64(0.56 * gb), why: "Test browsers. Playwright reinstalls them on next run.",
                  items: [item("/demo/Library/Caches/ms-playwright/chromium-1228", 0.36),
                          item("/demo/Library/Caches/ms-playwright/chromium_headless_shell-1228", 0.2),
                          item("/demo/Library/Caches/ms-playwright/ffmpeg-1011", 0.003)]),
        ]
    }()

    /// The demo popover with Can free read from a reclaimable.json instead.
    static func state(now: Date, reclaimable: Reclaimable) -> PopoverState {
        var s = state(now: now)
        s.reclaimable = reclaimable
        return s
    }
}

/// Small deterministic generator so the demo image is identical on every run.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next(_ lo: Double, _ hi: Double) -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return lo + (hi - lo) * Double(state >> 11) / Double(1 << 53)
    }
}
