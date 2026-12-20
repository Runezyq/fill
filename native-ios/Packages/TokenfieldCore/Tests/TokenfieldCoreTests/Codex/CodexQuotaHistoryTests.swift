import XCTest
@testable import TokenfieldCore

final class CodexQuotaHistoryTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func sample(_ value: Double = 72, at: Date? = nil, scope: String = "range-a",
                kind: CodexQuotaWindowKind = .primary, reset: Date? = nil) -> CodexQuotaObservation {
        .init(scopeID: scope, kind: kind, reportedAt: at ?? now, remainingPercent: value,
              durationMinutes: kind == .primary ? 300 : 10080, resetsAt: reset ?? now.addingTimeInterval(3600))
    }
    func quota(_ used: Double = 28, at: Date? = nil, reset: Date? = nil, limit: String? = "codex") -> CodexQuotaSnapshot {
        .init(reportedAt: at ?? now, limitID: limit, plan: "plus",
              primary: .init(usedPercent: used, durationMinutes: 300, resetsAt: reset ?? now.addingTimeInterval(3600)),
              secondary: .init(usedPercent: 46, durationMinutes: 10080, resetsAt: now.addingTimeInterval(86400)))
    }
    func observations(_ q: CodexQuotaSnapshot?, after: Date? = nil) -> [CodexQuotaObservation] {
        CodexQuotaHistoryPolicy.observations(quota: q, scopeID: "range-a", reportAfter: after, now: now)
    }
    func testValidReportProducesIndependentWindowObservations() {
        let values = observations(quota())
        XCTAssertEqual(values.map(\.kind), [.primary, .secondary])
        XCTAssertEqual(values.map(\.remainingPercent), [72, 54])
        XCTAssertEqual(values.map(\.durationMinutes), [300, 10080])
    }
    func testStaleFutureWrongLimitAndUnconfirmedReportsProduceNothing() {
        XCTAssertTrue(observations(nil).isEmpty)
        XCTAssertTrue(observations(quota(at: now.addingTimeInterval(-301))).isEmpty)
        XCTAssertTrue(observations(quota(at: now.addingTimeInterval(1))).isEmpty)
        XCTAssertTrue(observations(quota(limit: "other-service")).isEmpty)
        XCTAssertTrue(observations(quota(), after: now).isEmpty)
        XCTAssertEqual(observations(quota(at: now.addingTimeInterval(-300))).count, 2)
    }
    func testInvalidOrExpiredWindowIsExcludedWithoutDiscardingOtherWindow() {
        for used in [Double.nan, .infinity, -1, 101] {
            XCTAssertEqual(observations(quota(used)).map(\.kind), [.secondary])
        }
        XCTAssertEqual(observations(quota(reset: now)).map(\.kind), [.secondary])
    }
    func testDuplicateAndOutOfOrderUpdatesDoNotRewriteARecordedObservation() {
        let first = sample(72, at: now.addingTimeInterval(-60))
        let duplicate = sample(50, at: first.reportedAt)
        let older = sample(30, at: now.addingTimeInterval(-61))
        let newer = sample(54)
        let values = CodexQuotaHistoryPolicy.appending([duplicate, older, newer], to: [first], now: now)
        XCTAssertEqual(values.map(\.remainingPercent), [72, 54])
    }
    func testUnchangedPercentIsRecordedOnlyAtFiveMinuteIntervals() {
        let first = sample(72, at: now.addingTimeInterval(-300))
        let same = sample(72, at: now.addingTimeInterval(-299))
        let current = sample(72)
        let values = CodexQuotaHistoryPolicy.appending([same, current], to: [first], now: now)
        XCTAssertEqual(values.map(\.reportedAt), [first.reportedAt, now])
    }
    func testRetentionDropsExpiredFutureAndInvalidValues() {
        let old = sample(at: now.addingTimeInterval(-30 * 86400 - 1))
        let boundary = sample(at: now.addingTimeInterval(-30 * 86400))
        let future = sample(at: now.addingTimeInterval(1))
        let values = CodexQuotaHistoryPolicy.retaining([old, boundary, future, sample(-1), sample()], now: now)
        XCTAssertEqual(values.map(\.reportedAt), [boundary.reportedAt, now])
    }
    func testCapacityKeepsNewestTwentyThousandObservations() {
        let values = (0..<20_010).map { sample(at: now.addingTimeInterval(Double(-20_010 + $0))) }
        let kept = CodexQuotaHistoryPolicy.retaining(values, now: now)
        XCTAssertEqual(kept.count, 20_000)
        XCTAssertEqual(kept.first?.reportedAt, now.addingTimeInterval(-20_000))
        XCTAssertEqual(kept.last?.reportedAt, now.addingTimeInterval(-1))
    }
    func testChartBreaksAtGapsAndResetsAndExcludesOtherRanges() {
        let points = [sample(at: now.addingTimeInterval(-1000)), sample(at: now.addingTimeInterval(-700)),
                      sample(at: now.addingTimeInterval(-399)), sample(at: now.addingTimeInterval(-200), reset: now.addingTimeInterval(7200)),
                      sample(scope: "range-b"), sample(kind: .secondary)]
        let series = CodexQuotaHistoryPolicy.chartSeries(points, scopeID: "range-a", kind: .primary,
            from: now.addingTimeInterval(-1200), to: now, bucketCount: 240)
        XCTAssertEqual(series.map { $0.points.count }, [2, 1, 1])
        XCTAssertEqual(series.flatMap(\.points).count, 4)
    }
    func testChartBudgetRetainsRealExtremaAndEndpoints() {
        var points = (0..<2000).map { sample(50, at: now.addingTimeInterval(Double(-2000 + $0))) }
        points[200] = sample(3, at: points[200].reportedAt)
        points[300] = sample(97, at: points[300].reportedAt)
        let series = CodexQuotaHistoryPolicy.chartSeries(points, scopeID: "range-a", kind: .primary,
            from: now.addingTimeInterval(-2000), to: now, bucketCount: 4)
        let plotted = series.flatMap(\.points)
        XCTAssertLessThanOrEqual(plotted.count, 10)
        XCTAssertTrue(plotted.contains { $0.remainingPercent == 3 })
        XCTAssertTrue(plotted.contains { $0.remainingPercent == 97 })
        XCTAssertEqual(plotted.first?.reportedAt, points.first?.reportedAt)
        XCTAssertEqual(plotted.last?.reportedAt, points.last?.reportedAt)
        XCTAssertTrue(plotted.allSatisfy { points.contains($0) })
    }
    func testCycleOverviewKeepsRawValuesWhenResetTimeDrifts() {
        let reset = now.addingTimeInterval(3600)
        let points = [
            sample(100, at: now.addingTimeInterval(-900), reset: reset),
            sample(74, at: now.addingTimeInterval(-680), reset: reset.addingTimeInterval(4)),
            sample(45, at: now.addingTimeInterval(-560), reset: reset.addingTimeInterval(-1)),
            sample(1, at: now.addingTimeInterval(-160), reset: reset.addingTimeInterval(11)),
            sample(93, at: now.addingTimeInterval(-100), reset: reset.addingTimeInterval(4700)),
            sample(75, reset: reset.addingTimeInterval(4700))
        ]
        let from = now.addingTimeInterval(-1200)
        let cycles = CodexQuotaHistoryPolicy.chartCycles(Array(points.reversed()), scopeID: "range-a", kind: .primary, from: from, to: now)
        XCTAssertEqual(cycles.map { $0.points.map(\.remainingPercent) }, [[100, 74, 45, 1], [93, 75]])
        XCTAssertEqual(cycles.flatMap(\.points), points)
        let lines = CodexQuotaHistoryPolicy.chartSeries(points, scopeID: "range-a", kind: .primary, from: from, to: now)
        XCTAssertEqual(lines.map { $0.points.map(\.remainingPercent) }, [[100, 74, 45], [1], [93, 75]])
    }

    func testCycleOverviewSplitsAfterPreviousResetTimeEvenWithSimilarDeadline() {
        let before = sample(9, at: now.addingTimeInterval(-15), reset: now.addingTimeInterval(-10))
        let after = sample(99, reset: now.addingTimeInterval(15))
        let cycles = CodexQuotaHistoryPolicy.chartCycles([before, after], scopeID: "range-a", kind: .primary,
            from: now.addingTimeInterval(-30), to: now)
        XCTAssertEqual(cycles.map(\.points), [[before], [after]])
    }

    func testObservationsRoundTripWithoutPrivateMetadata() throws {
        let data = try JSONEncoder().encode(observations(quota()))
        XCTAssertEqual(try JSONDecoder().decode([CodexQuotaObservation].self, from: data), observations(quota()))
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        for privateField in ["project", "title", "tokens", "path", "plan", "message"] {
            XCTAssertFalse(json.contains("\"\(privateField)\""))
        }
    }
}
