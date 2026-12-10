import XCTest

final class CandlesTests: XCTestCase {
    private let cal = Calendar(identifier: .gregorian)
    private var now: Date { cal.date(from: DateComponents(timeZone: .current, year: 2026, month: 12, day: 10, hour: 15))! }

    private func sample(daysAgo: Int, hour: Int, gb: Double) -> VolumeSample {
        let day = cal.date(byAdding: .day, value: -daysAgo, to: cal.startOfDay(for: now))!
        return VolumeSample(date: day.addingTimeInterval(Double(hour) * 3600), available: Int64(gb * 1e9), total: 500_000_000_000)
    }

    func testEachDayIsOpenHighLowCloseOfItsSamples() {
        let samples = [
            sample(daysAgo: 2, hour: 1, gb: 60), sample(daysAgo: 2, hour: 9, gb: 70), sample(daysAgo: 2, hour: 22, gb: 55),
            sample(daysAgo: 0, hour: 14, gb: 50), sample(daysAgo: 0, hour: 2, gb: 48), // out of order on purpose
        ]
        let days = Candles.days(samples.shuffled(), count: 7, now: now, calendar: cal)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days[4], DayCandle(open: 60_000_000_000, close: 55_000_000_000, low: 55_000_000_000, high: 70_000_000_000))
        XCTAssertTrue(days[4]!.filledUp)
        XCTAssertEqual(days[6], DayCandle(open: 48_000_000_000, close: 50_000_000_000, low: 48_000_000_000, high: 50_000_000_000))
        XCTAssertFalse(days[6]!.filledUp)
        XCTAssertNil(days[5]) // yesterday had no samples: draws nothing
    }

    func testSamplesOutsideTheRangeAreIgnored() {
        let days = Candles.days([sample(daysAgo: 7, hour: 3, gb: 10)], count: 7, now: now, calendar: cal)
        XCTAssertTrue(days.allSatisfy { $0 == nil })
    }

    func testLongestGapPicksTheWidestRunOfMissingDays() {
        let c = DayCandle(open: 1, close: 1, low: 1, high: 1)
        XCTAssertEqual(Candles.longestGap([nil, nil, nil, c, nil, c, c]), 0...2)
        XCTAssertEqual(Candles.longestGap([c, nil, c, nil, nil, c]), 3...4)
        XCTAssertNil(Candles.longestGap([c, c]))
    }
}
