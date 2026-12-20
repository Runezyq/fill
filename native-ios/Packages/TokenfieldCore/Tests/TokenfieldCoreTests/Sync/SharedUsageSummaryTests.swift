import XCTest
@testable import TokenfieldCore

final class SharedUsageSummaryTests: XCTestCase {
    // Wire-format fixtures deliberately omit daily in the legacy case. Encoding a
    // current Gateway with nil would not independently document the old protocol.
    private func wireSummary(dailyJSON: String?, observedAt: Double) throws -> SharedUsageSummary {
        let dailyField = dailyJSON.map { ",\"daily\":" + $0 } ?? ""
        let json = """
        {"gateway":{"month":"2026-11","deepSeek":3,"claude":4,"limit":100,
        "observedAt":\(observedAt)\(dailyField)}}
        """
        return try JSONDecoder().decode(SharedUsageSummary.self, from: Data(json.utf8))
    }

    private let validDailyJSON = #"[{"date":"2026-11-02","deepSeek":2,"claude":3},{"date":"2026-11-01","deepSeek":1,"claude":1}]"#
    private let invalidDailyJSON = #"[{"date":"2026-11-01","deepSeek":1,"claude":1},{"date":"2026-11-31","deepSeek":2,"claude":3}]"#

    func testWireFixturesPreserveMonthlyAmountsAcrossDailyCompatibilityStates() throws {
        for (name, daily, expectedDates) in [
            ("unsorted", Optional(validDailyJSON), Optional(["2026-11-01", "2026-11-02"])),
            ("legacy", nil, nil),
            ("invalid", Optional(invalidDailyJSON), nil)
        ] {
            let summary = try wireSummary(dailyJSON: daily, observedAt: 100)
            let decoded = try JSONDecoder().decode(SharedUsageSummary.self, from: JSONEncoder().encode(summary))
            let gateway = try XCTUnwrap(decoded.gateway, name)
            XCTAssertEqual(decoded, summary, name)
            XCTAssertEqual(gateway.deepSeek, 3, name)
            XCTAssertEqual(gateway.claude, 4, name)
            XCTAssertEqual(gateway.deepSeek + gateway.claude, 7, name)
            XCTAssertEqual(gateway.limit, 100, name)
            XCTAssertEqual(gateway.recordedDays?.map(\.date), expectedDates, name)
            if daily != nil { XCTAssertEqual(gateway.daily?.count, 2, name) }
            else { XCTAssertNil(gateway.daily, name) }
        }
    }

    func testNewerUnavailableDailySummaryReplacesOldRowsWithoutLosingMonthlyTotalsOrCodex() throws {
        let now = Date(timeIntervalSinceReferenceDate: 300)
        let codex = SharedUsageSummary.Codex(remaining: 42, resetsAt: nil, observedAt: now)
        let valid = try wireSummary(dailyJSON: validDailyJSON, observedAt: 100)
        let previous = SharedUsageSummary(gateway: valid.gateway, codex: codex, codexWeekly: codex)
        for daily in [nil, Optional(invalidDailyJSON)] {
            let incoming = try wireSummary(dailyJSON: daily, observedAt: 200)
            // Both merge directions occur when combining local and remote replicas.
            for merged in [previous.merging(incoming, now: now), incoming.merging(previous, now: now)] {
                XCTAssertEqual(merged.gateway, incoming.gateway)
                XCTAssertNil(merged.gateway?.recordedDays, "Do not display stale rows under a newer monthly report.")
                XCTAssertEqual(merged.gateway?.deepSeek, 3)
                XCTAssertEqual(merged.gateway?.claude, 4)
                XCTAssertEqual(merged.codex, codex)
                XCTAssertEqual(merged.codexWeekly, codex)
                XCTAssertEqual(merged.merging(previous, now: now), merged, "Re-reading an older replica must be idempotent.")
            }
        }
    }

    func testNewValidDailySummaryRecoversAfterLegacyOrInvalidReportAndIgnoresStaleReplacement() throws {
        let now = Date(timeIntervalSinceReferenceDate: 300)
        let valid = try wireSummary(dailyJSON: validDailyJSON, observedAt: 200)
        for daily in [nil, Optional(invalidDailyJSON)] {
            let previous = try wireSummary(dailyJSON: daily, observedAt: 100)
            for merged in [previous.merging(valid, now: now), valid.merging(previous, now: now)] {
                XCTAssertEqual(merged.gateway, valid.gateway)
                let days = try XCTUnwrap(merged.gateway?.recordedDays)
                XCTAssertEqual(days.map(\.date), ["2026-11-01", "2026-11-02"])
                XCTAssertEqual(days.map(\.deepSeek), [1, 2])
                XCTAssertEqual(days.map(\.claude), [1, 3])
                XCTAssertEqual(days.reduce(0) { $0 + $1.deepSeek }, 3)
                XCTAssertEqual(days.reduce(0) { $0 + $1.claude }, 4)
            }
        }
    }

    private func gateway(_ month: String, daily: [SharedUsageSummary.Gateway.DailyCharge]?) -> SharedUsageSummary.Gateway {
        .init(month: month, deepSeek: 3, claude: 4, limit: 100,
              observedAt: Date(timeIntervalSince1970: 1_800_000_000), daily: daily)
    }

    func testImpossibleCalendarDatesRejectEntireDecodedDailySummary() throws {
        for date in ["2026-02-29", "2026-02-30", "2026-02-31", "2026-04-31", "2026-06-31",
                     "2026-09-31", "2026-11-31", "2100-02-29"] {
            let month = String(date.prefix(7))
            let original = gateway(month, daily: [
                .init(date: month + "-01", deepSeek: 1, claude: 2),
                .init(date: date, deepSeek: 2, claude: 2)
            ])
            // Exercise the same Codable boundary as summaries transferred between devices.
            let decoded = try JSONDecoder().decode(SharedUsageSummary.Gateway.self,
                                                   from: JSONEncoder().encode(original))
            XCTAssertNil(decoded.recordedDays, date)
            XCTAssertEqual(decoded.deepSeek, original.deepSeek)
            XCTAssertEqual(decoded.claude, original.claude)
            XCTAssertEqual(decoded.daily, original.daily)
        }
    }

    func testGregorianLeapDaysAndValidMonthEndsKeepAmountsAndSortOrder() throws {
        for date in ["2024-02-29", "2000-02-29", "2026-02-28", "2026-04-30", "2026-12-31"] {
            let month = String(date.prefix(7))
            let rows: [SharedUsageSummary.Gateway.DailyCharge] = [
                .init(date: date, deepSeek: 2, claude: 2),
                .init(date: month + "-01", deepSeek: 1, claude: 2)
            ]
            XCTAssertEqual(gateway(month, daily: rows).recordedDays, rows.reversed(), date)
        }
    }

    func testAbsentEmptyAndInvalidDailySummariesKeepExistingBehavior() {
        XCTAssertNil(gateway("2026-11", daily: nil).recordedDays)
        XCTAssertEqual(gateway("2026-11", daily: []).recordedDays, [])
        for dates in [["2026-11-01", "2026-11-01"], ["2026-12-01"], ["2026-11-00"], ["2026-11-1"]] {
            XCTAssertNil(gateway("2026-11", daily: dates.map { .init(date: $0, deepSeek: 1, claude: 2) }).recordedDays)
        }
        for amount in [-1.0, .nan, .infinity] {
            XCTAssertNil(gateway("2026-11", daily: [.init(date: "2026-11-01", deepSeek: amount, claude: 0)]).recordedDays)
        }
    }
}
