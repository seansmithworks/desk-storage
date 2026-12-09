import XCTest

final class GrowthTests: XCTestCase {
    private let gb: Int64 = 1_000_000_000
    private let hour: TimeInterval = 60 * 60
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func scan(_ hoursAgo: Double, _ sizes: [String: Int64]) -> ProjectScan {
        ProjectScan(date: now.addingTimeInterval(-hoursAgo * hour),
                    projects: sizes.map { ProjectSize(path: "/code/\($0.key)", name: $0.key, bytes: $0.value) })
    }

    func testDeltaUsesLastScanBeforePeriodStart() {
        let scans = [
            scan(48, ["web": 10 * gb]),
            scan(30, ["web": 11 * gb]), // last one before the 24h start: the baseline
            scan(12, ["web": 13 * gb]),
            scan(0, ["web": 14 * gb]),
        ]
        let row = Growth.rows(scans: scans, period: 24 * hour, now: now)[0]
        XCTAssertEqual(row.delta, 3 * gb)
        XCTAssertEqual(row.points, [11 * gb, 13 * gb, 14 * gb])
    }

    func testDeltaFallsBackToFirstScanInsidePeriod() {
        let scans = [scan(10, ["web": 5 * gb]), scan(0, ["web": 4 * gb])]
        XCTAssertEqual(Growth.rows(scans: scans, period: 24 * hour, now: now)[0].delta, -1 * gb)
    }

    func testSingleScanHasNoDelta() {
        let rows = Growth.rows(scans: [scan(0, ["web": 5 * gb])], period: 24 * hour, now: now)
        XCTAssertNil(rows[0].delta)
        XCTAssertEqual(rows[0].points, [5 * gb])
    }

    func testRowsSortBySizeAndOnlyListLatestProjects() {
        let scans = [scan(5, ["gone": 50 * gb, "small": 1 * gb]), scan(0, ["small": 2 * gb, "big": 9 * gb])]
        let rows = Growth.rows(scans: scans, period: 24 * hour, now: now)
        XCTAssertEqual(rows.map(\.name), ["big", "small"])
        XCTAssertNil(rows[0].delta) // new since the last scan
        XCTAssertEqual(rows[1].delta, 1 * gb)
    }

    func testByteStrings() {
        XCTAssertEqual(Bytes.string(54_300_000_000), "54 GB")
        XCTAssertEqual(Bytes.string(3_240_000_000), "3.2 GB")
        XCTAssertEqual(Bytes.string(850_000_000), "850 MB")
        XCTAssertEqual(Bytes.string(1_200_000_000_000), "1.2 TB")
        XCTAssertEqual(Bytes.delta(3_240_000_000), "+3.2 GB")
        XCTAssertEqual(Bytes.delta(-850_000_000), "−850 MB")
        XCTAssertEqual(Bytes.delta(400_000), "±0")
    }

    func testBytesRoundBeforePickingUnit() {
        XCTAssertEqual(Bytes.string(999_600_000), "1.0 GB")
        XCTAssertEqual(Bytes.string(999_600_000_000), "1.0 TB")
        XCTAssertEqual(Bytes.string(999_400_000), "999 MB")
    }

    func testAttributeLeavesDropsPendingWithoutAPreviousScan() {
        let drop = DropEvent(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 10),
                             fromAvailable: 20_000_000_000, toAvailable: 10_000_000_000)
        let latest = ProjectScan(date: Date(timeIntervalSince1970: 100), projects: [])
        XCTAssertNil(DropDetector.attribute([drop], previous: nil, latest: latest).first?.attributedTo)
    }
}
