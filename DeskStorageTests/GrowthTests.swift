import XCTest

final class GrowthTests: XCTestCase {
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
