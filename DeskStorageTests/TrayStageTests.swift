import XCTest

final class TrayStageTests: XCTestCase {
    func testStageBoundaries() {
        XCTAssertEqual(TrayStage.for(usedFraction: 0), .empty)
        XCTAssertEqual(TrayStage.for(usedFraction: 0.5999), .empty)
        XCTAssertEqual(TrayStage.for(usedFraction: 0.60), .low)
        XCTAssertEqual(TrayStage.for(usedFraction: 0.7999), .low)
        XCTAssertEqual(TrayStage.for(usedFraction: 0.80), .tall)
        XCTAssertEqual(TrayStage.for(usedFraction: 0.9199), .tall)
        XCTAssertEqual(TrayStage.for(usedFraction: 0.92), .overflowing)
        XCTAssertEqual(TrayStage.for(usedFraction: 1), .overflowing)
    }

    func testSampleStageUsesUsedFraction() {
        let sample = VolumeSample(date: Date(), available: 40_000_000_000, total: 500_000_000_000) // 92% used
        XCTAssertEqual(sample.usedFraction, 0.92, accuracy: 1e-9)
        XCTAssertEqual(sample.stage, .overflowing)
    }

    func testReadsTheRealVolume() throws {
        let sample = try XCTUnwrap(VolumeSample.read())
        XCTAssertGreaterThan(sample.total, 0)
        XCTAssertGreaterThanOrEqual(sample.available, 0)
        XCTAssertLessThanOrEqual(sample.available, sample.total)
    }
}
