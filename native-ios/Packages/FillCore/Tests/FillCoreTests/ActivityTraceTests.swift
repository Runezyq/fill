import XCTest
@testable import FillCore

final class ActivityTraceTests: XCTestCase {
    func testFutureAndOldEventsAreExcluded() {
        let now = Date(timeIntervalSince1970: 10_000)
        let trace = ActivityTrace(timestamps: [-1800.0, -1799.99, -30, -29, 0, 1, .nan].map(now.addingTimeInterval), now: now)
        XCTAssertEqual(trace.total, 4)
        XCTAssertEqual(trace.counts.first, 1)
        XCTAssertEqual(Array(trace.counts.suffix(2)), [1, 2])
    }

    func testQuietWindowProducesNoMotionSamples() {
        XCTAssertEqual(ActivityTrace(timestamps: [], now: Date()).total, 0)
    }
}
