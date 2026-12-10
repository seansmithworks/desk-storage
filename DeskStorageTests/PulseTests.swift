import XCTest

final class PulseTests: XCTestCase {
    private let gb: Int64 = 1_000_000_000
    private let hour: TimeInterval = 3600
    private let cal = Calendar(identifier: .gregorian)
    private var root: URL!
    private var morning: Date { cal.date(from: DateComponents(timeZone: .current, year: 2026, month: 12, day: 10, hour: 8))! }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DeskStoragePulse-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ path: String, bytes: Int) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xA5, count: bytes).write(to: url)
    }

    /// Hourly sizes in GB from `morning`, measured at `hoursLater`.
    private func day(_ sizes: [Double]) -> [(date: Date, bytes: Int64)] {
        sizes.enumerated().map { (morning.addingTimeInterval(Double($0.offset) * hour), Int64($0.element * 1e9)) }
    }

    // MARK: Measuring

    func testFullScanSplitsOutBuildFoldersAndWalksEachFileOnce() throws {
        try file("app/src/main.swift", bytes: 400_000)
        try file("app/.build/debug/app", bytes: 2_000_000)
        try file("app/node_modules/pkg/index.js", bytes: 300_000)
        try file("app/.next/cache/x", bytes: 100_000)
        try file("app/.claude/worktrees/feature/.build/y", bytes: 500_000)
        try file("app/.claude/settings.json", bytes: 1_000)          // the rest of .claude is not build output
        try file("app/src/node_modules/nested.js", bytes: 50_000)  // only top-level build folders count
        let project = root.appendingPathComponent("app")
        let measured = FolderScanner.measure(project: project)
        XCTAssertEqual(measured.bytes, FolderScanner.allocatedSize(of: project))
        let build = ["app/.build", "app/node_modules", "app/.next", "app/.claude/worktrees"]
            .reduce(Int64(0)) { $0 + FolderScanner.allocatedSize(of: root.appendingPathComponent($1)) }
        XCTAssertEqual(measured.buildBytes, build)
        XCTAssertGreaterThan(build, 2_900_000)
    }

    func testPulseKeepsTheRestFromTheScanAndRemeasuresBuildFolders() throws {
        try file("app/.build/a", bytes: 1_000_000)
        let path = root.appendingPathComponent("app").path
        let scanned = ProjectSize(path: path, name: "app", bytes: 10 * gb, buildBytes: 4 * gb)
        let legacy = ProjectSize(path: root.appendingPathComponent("old").path, name: "old", bytes: 5 * gb)
        let gone = ProjectSize(path: root.appendingPathComponent("gone").path, name: "gone", bytes: 1 * gb, buildBytes: 0)
        let sample = FolderScanner.pulse([scanned, legacy, gone], now: morning)
        let buildNow = FolderScanner.buildBytes(of: URL(fileURLWithPath: path))
        XCTAssertEqual(sample.sizes, [path: 6 * gb + buildNow])
        XCTAssertEqual(sample.date, morning)
    }

    func testPulsesPersistAndPruneAfterTwoDays() throws {
        let store = HistoryStore(directory: root.appendingPathComponent("store"))
        let old = PulseSample(date: morning.addingTimeInterval(-3 * 24 * hour), sizes: ["/a": 1])
        let recent = PulseSample(date: morning, sizes: ["/a": 2])
        store.append(old)
        store.append(recent)
        XCTAssertEqual(store.load().pulses, [old, recent])
        XCTAssertEqual(store.load().pruned(now: morning.addingTimeInterval(hour)).pulses, [recent])
    }

    func testTodayMergesScansAndPulses() {
        let scan = ProjectScan(date: morning, projects: [ProjectSize(path: "/p", name: "p", bytes: 2 * gb, buildBytes: 0)])
        let pulses = [PulseSample(date: morning.addingTimeInterval(hour), sizes: ["/p": 5 * gb]),
                      PulseSample(date: morning.addingTimeInterval(2 * hour), sizes: ["/p": 3 * gb])]
        let days = ProjectDay.all(scans: [scan], pulses: pulses, now: morning.addingTimeInterval(3 * hour), calendar: cal)
        XCTAssertEqual(days["/p"], ProjectDay(start: 2 * gb, peak: 5 * gb, now: 3 * gb, notPruned: false))
    }

    // MARK: Not pruned

    func testStillAtPeakAnHourAfterGrowingIsNotPruned() {
        // 2.1 → 9.8 GB by 10:00, then 9.6 at 11:00: within 10% of the peak for an hour.
        XCTAssertTrue(ProjectDay.isNotPruned(day([2.1, 5, 9.8, 9.6]), now: morning.addingTimeInterval(3 * hour)))
    }

    func testStillGrowingIsNotFlagged() {
        XCTAssertFalse(ProjectDay.isNotPruned(day([2, 4, 6, 8]), now: morning.addingTimeInterval(3 * hour)))
    }

    func testUnderAnHourSinceThePeakIsNotFlagged() {
        XCTAssertFalse(ProjectDay.isNotPruned(day([2, 9.8]), now: morning.addingTimeInterval(1.5 * hour)))
        XCTAssertTrue(ProjectDay.isNotPruned(day([2, 9.8]), now: morning.addingTimeInterval(2 * hour)))
    }

    func testPrunedBelowNinetyPercentOfPeakIsNotFlagged() {
        XCTAssertFalse(ProjectDay.isNotPruned(day([18, 31.5, 18.4]), now: morning.addingTimeInterval(4 * hour)))
        // A dip below 90% after the peak counts as pruned, even if it grew back a little.
        XCTAssertFalse(ProjectDay.isNotPruned(day([2, 10, 8.5, 9.5]), now: morning.addingTimeInterval(4 * hour)))
    }

    func testGrowthUnderOneGBIsNotFlagged() {
        XCTAssertFalse(ProjectDay.isNotPruned(day([4.0, 4.9, 4.9]), now: morning.addingTimeInterval(4 * hour)))
        XCTAssertTrue(ProjectDay.isNotPruned(day([4.0, 5.0, 5.0]), now: morning.addingTimeInterval(4 * hour)))
    }
}
