import Foundation
import XCTest
@testable import TokenfieldCore

final class CodexAPIMeterTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_012_345)
    private var day: String { DateCodec.day(now) }
    private var route: CodexBillingRoute { .init(id: "local-1", provider: "relay", name: "Shared API")! }

    private func session(_ provider: String, offset: Double = 0, model: String = "unknown",
                         partial: Bool = false, total: Int = 1_050_000) throws -> CodexSessionSnapshot {
        let date = now.addingTimeInterval(offset).timeIntervalSinceReferenceDate
        let value: [String: Any] = [
            "id": UUID().uuidString, "title": "Demo", "modelProvider": provider, "lastActivityAt": date,
            "activities": [], "recordedPhase": "running", "isDailyUsagePartial": partial,
            "dailyUsage": [["day": date, "input": 1_000_000, "cachedInput": 600_000, "output": 50_000,
                            "total": total, "model": model, "isPartial": partial] as [String: Any]]
        ]
        return try JSONDecoder().decode(CodexSessionSnapshot.self, from: JSONSerialization.data(withJSONObject: value))
    }

    func testRouteUsesProviderNotUpstreamIdentitiesAndAcceptsOfficialOverride() throws {
        let sessions = try [session("openai", offset: -10), session("relay"), session("relay", offset: -1)]
        XCTAssertEqual(CodexBillingRoute.resolve(mode: .automatic, helper: nil, subscription: false, sessions: sessions)?.id, "relay")
        XCTAssertNil(CodexBillingRoute.resolve(mode: .automatic, helper: nil, subscription: true, sessions: sessions))
        XCTAssertNil(CodexBillingRoute.resolve(mode: .subscription, helper: route, subscription: false, sessions: sessions))
        XCTAssertEqual(CodexBillingRoute.resolve(mode: .automatic, helper: route, subscription: false, sessions: [])?.id, route.id)
        XCTAssertNil(CodexBillingRoute.resolve(mode: .automatic, helper: nil, subscription: false, sessions: [sessions[0]]))
        XCTAssertEqual(CodexBillingRoute.resolve(mode: .api, helper: nil, subscription: false, sessions: [sessions[0]])?.id, "openai")
    }

    func testOnlyThisProviderTodayAndCachedInputNotDoubleBilled() throws {
        let sessions = try [session("relay"), session("openai"), session("relay", offset: -86_400), session("elsewhere")]
        var policy = CodexBillingPolicy()
        policy.rates = .init(inputPerMillion: 2, cachedInputPerMillion: 0.5, outputPerMillion: 8)
        let result = CodexAPISpend.project(route: route, sessions: sessions, policy: policy, agent: nil, settings: .init(), now: now)
        XCTAssertEqual(result.tokens, 1_050_000)
        XCTAssertEqual(try XCTUnwrap(result.amount), 1.5, accuracy: 0.00001)
        XCTAssertEqual(result.source, .estimate)
        XCTAssertFalse(result.partial)
    }

    func testIncompleteTokenBreakdownNeverUsesEvenKnownUnitPrices() throws {
        var policy = CodexBillingPolicy()
        policy.rates = .init(inputPerMillion: 2, cachedInputPerMillion: 0.5, outputPerMillion: 8)
        let spend = CodexAPISpend.project(route: route, sessions: [try session("relay", partial: true)],
            policy: policy, agent: nil, settings: .init(), now: now)
        XCTAssertNil(spend.amount)
        XCTAssertEqual(spend.tokens, 1_050_000)
    }

    func testUnknownPricingDoesNotBecomeZeroOrGuess() throws {
        let spend = CodexAPISpend.project(route: route, sessions: [try session("relay", partial: true)], policy: .init(),
                                          agent: nil, settings: .init(), now: now)
        XCTAssertNil(spend.amount)
        XCTAssertTrue(spend.partial)
        XCTAssertTrue(spend.tokenLabel.hasPrefix("≥"))
        XCTAssertEqual(spend.source, .unavailable)
        let empty = CodexAPISpend.project(route: route, sessions: [], policy: .init(), agent: nil, settings: .init(), now: now)
        XCTAssertNil(empty.tokens)
        XCTAssertNil(empty.amount)
    }

    func testManualAndAgentTotalsReplaceEstimatesAndExpireAtMidnight() throws {
        var policy = CodexBillingPolicy()
        policy.currency = "CNY"
        policy.manualDay = day
        policy.manualAmount = 0
        let agent = CodexAgentBill(version: 1, route: route.id, day: day, amount: 4, currency: "USD")
        func read(_ when: Date) -> CodexAPISpend {
            .project(route: route, sessions: [], policy: policy, agent: agent, settings: .init(usdRate: 7), now: when)
        }
        XCTAssertEqual(read(now).amount, 0)
        XCTAssertEqual(read(now).source, .manual)
        policy.manualAmount = nil
        XCTAssertEqual(read(now).amount, 28)
        XCTAssertEqual(read(now), read(now))
        XCTAssertEqual(read(now).source, .agent)
        XCTAssertNil(read(now.addingTimeInterval(86_400)).amount)
    }

    func testOnlySmallMatchingAgentReportsAndNoSymlink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("local-1.json")
        let good: [String: Any] = ["version": 1, "route": "local-1", "day": day, "amount": 9.3, "currency": "USD"]
        func write(_ record: [String: Any]) throws { try JSONSerialization.data(withJSONObject: record).write(to: file) }
        func read() -> CodexAgentBill? { .read(from: root, route: "local-1", day: day) }
        try write(good)
        XCTAssertEqual(read()?.amount, 9.3)
        for patch: [String: Any] in [["route": "other"], ["version": 2], ["day": "2025-01-01"], ["amount": -1],
                                      ["amount": true], ["currency": "BTC"], ["extra": "not allowed"]] {
            try write(good.merging(patch) { _, new in new })
            XCTAssertNil(read())
        }
        try Data(repeating: 32, count: 4097).write(to: file)
        XCTAssertNil(read())
        try write(good)
        let target = root.appendingPathComponent("target")
        try FileManager.default.moveItem(at: file, to: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        XCTAssertNil(read())
        for id in ["../test", ".", "..", "", "sk-fake", "a/b"] { XCTAssertFalse(CodexBillingRoute.validID(id)) }
    }

    func testAlertAtExactThresholdIsScopedByDateRouteAndCurrency() {
        var policy = CodexBillingPolicy()
        policy.manualDay = day
        policy.threshold = 10
        func ids(_ amount: Double) -> [String] {
            policy.manualAmount = amount
            let spend = CodexAPISpend.project(route: route, sessions: [], policy: policy, agent: nil, settings: .init(), now: now)
            return SharedUsageNotice.evaluate(spend: spend, antigravity: nil, weeklyThreshold: 90, now: now).map(\.id)
        }
        XCTAssertEqual(ids(9.99), [])
        let first = ids(10)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(ids(11), first)
        policy.currency = "CNY"
        XCTAssertNotEqual(ids(10), first)
        policy.threshold = nil
        XCTAssertEqual(ids(100), [])
    }

    func testWeeklyAlertIgnoresShortWindowAndExpiredOrStaleReadings() {
        func notices(_ remainder: Double, reset: Double = 3600, age: Double = 0) -> [SharedUsageNotice] {
            let week = AntigravityQuotaWindow(remainingPercent: remainder, usedPercent: 100 - remainder,
                resetsAt: now.addingTimeInterval(reset), observedAt: now.addingTimeInterval(-age))
            let account = AntigravityAccountQuotaSnapshot(schemaVersion: 1, updatedAt: now, pools: [
                .init(id: "gemini", fiveHour: nil, weekly: week),
                .init(id: "3p", fiveHour: week, weekly: nil)])
            let quota = AntigravityLiveQuota(account: account, bridge: nil, now: now)
            return SharedUsageNotice.evaluate(spend: nil, antigravity: quota, weeklyThreshold: 80, now: now)
        }
        XCTAssertTrue(notices(21).isEmpty)
        XCTAssertEqual(notices(20).count, 1)
        XCTAssertTrue(notices(20)[0].text.contains("80%"))
        XCTAssertTrue(notices(0, reset: 0).isEmpty)
        XCTAssertTrue(notices(0, age: 50_000).isEmpty)
        XCTAssertTrue(notices(10, age: -1).isEmpty)
        XCTAssertNotEqual(notices(19).first?.id, notices(10, reset: 7200).first?.id)
    }
}
