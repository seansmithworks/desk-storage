import XCTest

final class DropAndHistoryTests: XCTestCase {
    private let gb: Int64 = 1_000_000_000
    private let minute: TimeInterval = 60
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func sample(_ minutes: Double, freeGB: Double) -> VolumeSample {
        VolumeSample(date: t0.addingTimeInterval(minutes * minute), available: Int64(freeGB * 1e9), total: 500 * gb)
    }

    /// Feeds samples one at a time, the way the app does.
    private func run(_ samples: [VolumeSample]) -> [DropEvent] {
        var drops: [DropEvent] = []
        for i in samples.indices { drops = DropDetector.update(drops, samples: Array(samples[...i])) }
        return drops
    }

    func testDropOverFiveGBWithinAnHourIsRecorded() {
        let drops = run([sample(0, freeGB: 60), sample(15, freeGB: 59), sample(30, freeGB: 54.5)])
        XCTAssertEqual(drops.count, 1)
        XCTAssertEqual(drops[0].start, t0)
        XCTAssertEqual(drops[0].fromAvailable, 60 * gb)
        XCTAssertEqual(drops[0].bytes, Int64(5.5 * 1e9))
        XCTAssertNil(drops[0].attributedTo)
    }

    func testExactlyFiveGBIsNotADrop() {
        XCTAssertTrue(run([sample(0, freeGB: 60), sample(15, freeGB: 55)]).isEmpty)
    }

    func testSlowFallOverMoreThanAnHourIsNotADrop() {
        XCTAssertTrue(run([sample(0, freeGB: 60), sample(45, freeGB: 57), sample(90, freeGB: 54)]).isEmpty)
        // A gap longer than the window (the Mac slept) doesn't count either.
        XCTAssertTrue(run([sample(0, freeGB: 60), sample(120, freeGB: 40)]).isEmpty)
    }

    func testContinuingFallExtendsOneDrop() {
        let drops = run([sample(0, freeGB: 60), sample(15, freeGB: 54), sample(30, freeGB: 48)])
        XCTAssertEqual(drops.count, 1)
        XCTAssertEqual(drops[0].end, t0.addingTimeInterval(30 * minute))
        XCTAssertEqual(drops[0].bytes, 12 * gb)
    }

    func testAttributionNamesTopGrowersAtNextScan() {
        let drop = run([sample(0, freeGB: 60), sample(15, freeGB: 50)])
        let before = ProjectScan(date: t0.addingTimeInterval(-60 * minute), projects: [
            ProjectSize(path: "/c/a", name: "a", bytes: 10 * gb),
            ProjectSize(path: "/c/b", name: "b", bytes: 10 * gb),
            ProjectSize(path: "/c/c", name: "c", bytes: 10 * gb),
        ])
        let after = ProjectScan(date: t0.addingTimeInterval(60 * minute), projects: [
            ProjectSize(path: "/c/a", name: "a", bytes: 12 * gb),
            ProjectSize(path: "/c/b", name: "b", bytes: 17 * gb),
            ProjectSize(path: "/c/c", name: "c", bytes: 10 * gb + 1_000), // too small to blame
        ])
        let attributed = DropDetector.attribute(drop, previous: before, latest: after)
        XCTAssertEqual(attributed[0].attributedTo, ["b", "a"])
    }

    func testAttributionWithNoGrowthIsEmptyNotNil() {
        let drop = run([sample(0, freeGB: 60), sample(15, freeGB: 50)])
        let scan = ProjectScan(date: t0.addingTimeInterval(60 * minute), projects: [])
        XCTAssertEqual(DropDetector.attribute(drop, previous: scan, latest: scan)[0].attributedTo, [])
    }

    func testPruneKeepsNinetyDays() {
        let day: TimeInterval = 24 * 60 * 60
        let now = t0
        func at(_ daysAgo: Double) -> Date { now.addingTimeInterval(-daysAgo * day) }
        let history = History(
            samples: [VolumeSample(date: at(91), available: 1, total: 2), VolumeSample(date: at(89), available: 1, total: 2)],
            scans: [ProjectScan(date: at(100), projects: []), ProjectScan(date: at(1), projects: [])],
            drops: [DropEvent(start: at(95), end: at(95), fromAvailable: 2, toAvailable: 1),
                    DropEvent(start: at(10), end: at(10), fromAvailable: 2, toAvailable: 1)])
        let pruned = history.pruned(now: now)
        XCTAssertEqual(pruned.samples.map(\.date), [at(89)])
        XCTAssertEqual(pruned.scans.map(\.date), [at(1)])
        XCTAssertEqual(pruned.drops.map(\.start), [at(10)])
    }

    func testStoreRoundTripsAndSkipsATornLine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir)
        let s1 = sample(0, freeGB: 60), s2 = sample(15, freeGB: 50)
        store.append(s1)
        store.append(s2)
        let scan = ProjectScan(date: t0, projects: [ProjectSize(path: "/c/a", name: "a", bytes: 3)])
        store.append(scan)
        let drops = DropDetector.update([], samples: [s1, s2])
        store.save(drops: drops)

        // Simulate a crash mid-write.
        let handle = try FileHandle(forWritingTo: dir.appendingPathComponent("samples.jsonl"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"date\":17".utf8))
        try handle.close()

        let loaded = store.load()
        XCTAssertEqual(loaded.samples, [s1, s2])
        XCTAssertEqual(loaded.scans, [scan])
        XCTAssertEqual(loaded.drops, drops)

        store.replace(with: History(samples: [s2], scans: [], drops: []))
        XCTAssertEqual(store.load(), History(samples: [s2], scans: [], drops: []))
    }

    func testAppendAfterATornLineStartsAFreshLine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir)
        let s1 = sample(0, freeGB: 60), s2 = sample(15, freeGB: 50)
        store.append(s1)
        let handle = try FileHandle(forWritingTo: dir.appendingPathComponent("samples.jsonl"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"date\":17".utf8))
        try handle.close()
        store.append(s2)
        XCTAssertEqual(store.load().samples, [s1, s2])
    }
}
