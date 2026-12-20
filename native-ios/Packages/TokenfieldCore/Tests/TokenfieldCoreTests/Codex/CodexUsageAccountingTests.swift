import Foundation
import XCTest
@testable import TokenfieldCore

final class CodexUsageAccountingTests: XCTestCase {
    private let midnight = "2033-05-18T18:30:00Z"
    private let beforeMidnight = "2033-05-18T18:29:59Z"
    private let afterMidnight = "2033-05-18T18:30:01Z"

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 19_800)!
        return calendar
    }

    private func event(_ type: String, _ payload: String, at timestamp: String) -> Data {
        Data(#"{"timestamp":"\#(timestamp)","type":"\#(type)","payload":\#(payload)}"#.utf8)
    }

    private func usage(input: Int, cached: Int, output: Int) -> String {
        #"{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"output_tokens":\#(output),"total_tokens":\#(input + output)}"#
    }

    private func legacy(_ counts: String, at timestamp: String) -> Data {
        event("event_msg", #"{"type":"token_count","info":{"total_token_usage":\#(counts)}}"#, at: timestamp)
    }

    private func response(_ counts: String, cumulative: String? = nil, id: String,
                          model: String = "gpt-5.2", at timestamp: String) -> Data {
        event("token_usage_record", #"{"response_id":"\#(id)","model":"\#(model)","usage":\#(counts),"thread_token_usage":\#(cumulative ?? "null")}"#,
              at: timestamp)
    }

    private func date(_ timestamp: String) -> Date {
        ISO8601DateFormatter().date(from: timestamp)!
    }

    private func pricedSession(id: String, provider: String = "relay", model: String = "gpt-5.2",
                               subscription: String? = nil, output: Int = 100_000) -> CodexSessionSnapshot {
        var accumulator = CodexTelemetryAccumulator(fileID: id, calendar: calendar)
        let metadata = subscription.map { #","creator_account_id":\#($0)"# } ?? ""
        accumulator.consume(line: event("session_meta", #"{"id":"\#(id)","model_provider":"\#(provider)","account_scoped":true\#(metadata)}"#,
                                        at: midnight))
        accumulator.consume(line: response(usage(input: 800_000, cached: 500_000, output: output), id: "response",
                                           model: model, at: afterMidnight))
        return accumulator.snapshot()
    }

    private func records(_ sessions: [CodexSessionSnapshot], visible: [CodexSessionSnapshot]? = nil,
                         scanLimited: Bool = false) -> [GitHubCardDailyRecord] {
        let now = date(afterMidnight)
        let snapshot = CodexMonitorSnapshot(sessions: visible ?? sessions, quota: nil, scannedAt: now,
                                            warnings: 0, bytesRead: 0, usageSessions: sessions, isUsageScanLimited: scanLimited)
        return GitHubCardAggregator.aggregate(input: .init(codexSnapshot: snapshot), now: now, calendar: calendar)
    }

    private func spend(_ sessions: [CodexSessionSnapshot], route: CodexBillingRoute,
                       policy: CodexBillingPolicy = .init(), scanLimited: Bool = false) -> CodexAPISpend {
        CodexAPISpend.project(route: route, sessions: sessions, policy: policy, agent: nil, settings: .init(),
                              now: date(afterMidnight), calendar: calendar, isUsageScanLimited: scanLimited)
    }

    func testLaterLegacyOnlyTurnUsesDetailedCheckpointAcrossLocalMidnight() throws {
        var accumulator = CodexTelemetryAccumulator(fileID: "mixed-streams", calendar: calendar)
        accumulator.consume(line: event("session_meta", #"{"model_provider":"relay"}"#, at: beforeMidnight))
        let first = usage(input: 80, cached: 20, output: 20)
        accumulator.consume(line: response(first, cumulative: first, id: "response-1", at: beforeMidnight))
        accumulator.consume(line: event("event_msg", #"{"type":"turn_started","turn_id":"second","model":"gpt-5.2"}"#, at: midnight))
        accumulator.consume(line: legacy(usage(input: 120, cached: 25, output: 30), at: afterMidnight))

        let session = accumulator.snapshot()
        XCTAssertFalse(session.isDailyUsagePartial)
        XCTAssertEqual(session.tokens?.total, 150)
        XCTAssertEqual(records([session]).map(\.codex), [100, 50])
        let route = try XCTUnwrap(CodexBillingRoute(id: "relay", provider: "relay", name: "Relay"))
        let today = spend([session], route: route)
        XCTAssertEqual(today.tokens, 50)
        XCTAssertNotNil(today.amount)
    }

    func testDetailedDuplicateAfterMidnightKeepsTheDayAlreadyObserved() throws {
        var accumulator = CodexTelemetryAccumulator(fileID: "midnight", calendar: calendar)
        let first = usage(input: 80, cached: 20, output: 20)
        accumulator.consume(line: legacy(first, at: beforeMidnight))
        let previouslyStored = records([accumulator.snapshot()])

        accumulator.consume(line: response(first, cumulative: first, id: "response-1", at: midnight))
        accumulator.consume(line: response(first, cumulative: first, id: "response-1", at: afterMidnight))
        let session = accumulator.snapshot()
        XCTAssertFalse(session.isDailyUsagePartial)
        XCTAssertEqual(session.tokens?.total, 100)
        let refreshed = records([session])
        XCTAssertEqual(refreshed.map(\.date), ["2033-05-18"])
        XCTAssertEqual(refreshed.map(\.codex), [100])
        XCTAssertEqual(GitHubCardLedger.upsert(existing: previouslyStored, updates: refreshed).map(\.codex), [100])
        XCTAssertEqual(try XCTUnwrap(refreshed.first?.sourceEstimates["codex"]).pricedTokens, 100)
    }

    func testUnresolvedOverlapMarksBothDaysWithoutGuessingAnIndependentResponse() {
        var accumulator = CodexTelemetryAccumulator(fileID: "partial-overlap", calendar: calendar)
        let first = usage(input: 80, cached: 20, output: 20)
        accumulator.consume(line: legacy(first, at: beforeMidnight))
        accumulator.consume(line: response(first, id: "response-1", at: midnight))
        let session = accumulator.snapshot()
        XCTAssertTrue(session.isDailyUsagePartial)
        XCTAssertEqual(session.dailyUsage.map(\.total), [100])
        let days = records([session])
        XCTAssertTrue(days.allSatisfy(\.hasPartialCodexUsage))
        XCTAssertEqual(days.map(\.codex), [100, 0])
    }

    func testCumulativeResponsePreservesDistinctEarlierUsageAndDoesNotPriceAnUnmeasuredSplit() {
        var accumulator = CodexTelemetryAccumulator(fileID: "partial-overlap-range", calendar: calendar)
        accumulator.consume(line: legacy(usage(input: 120, cached: 20, output: 30), at: beforeMidnight))
        accumulator.consume(line: response(usage(input: 60, cached: 15, output: 10),
                                           cumulative: usage(input: 160, cached: 30, output: 40),
                                           id: "response-1", at: midnight))
        let session = accumulator.snapshot()
        let days = records([session])
        XCTAssertEqual(days.map(\.codex), [150, 50])
        XCTAssertTrue(days.allSatisfy(\.hasPartialCodexUsage))
        XCTAssertTrue(days.allSatisfy { $0.estimatedCostUSD == nil })
    }

    func testCardReadsChildUsageAndOnlyPricesCompleteRowsWithExactModelRates() throws {
        var parent = CodexTelemetryAccumulator(fileID: "parent", calendar: calendar)
        parent.consume(line: legacy(#"{"input_tokens":40,"output_tokens":10,"total_tokens":50}"#, at: midnight))
        parent.consume(line: event("turn_context", #"{"model":"gpt-5.2"}"#, at: afterMidnight))
        let partial = parent.snapshot()
        XCTAssertEqual(partial.model, "gpt-5.2")
        XCTAssertNil(partial.dailyUsage.first?.model)

        var child = CodexTelemetryAccumulator(fileID: "child", calendar: calendar)
        child.markUsageGap()
        let observed = usage(input: 800_000, cached: 500_000, output: 100_000)
        child.consume(line: response(observed, cumulative: observed, id: "child-response", at: midnight))
        let childSession = child.snapshot()
        XCTAssertEqual(childSession.dailyUsage.first?.hasCompleteBreakdown, true)
        XCTAssertEqual(childSession.dailyUsage.first?.isPartial, true)
        let similarlyNamedModel = pricedSession(id: "unknown", model: "gpt-5.2-custom")
        let notAPricedAlias = pricedSession(id: "mini", model: "gpt-4.1-mini")
        let row = try XCTUnwrap(records([partial, childSession, similarlyNamedModel, notAPricedAlias], visible: [partial]).first)
        XCTAssertEqual(row.codex, 2_700_050)
        XCTAssertTrue(row.hasPartialCodexUsage)
        let estimate = try XCTUnwrap(row.sourceEstimates["codex"])
        XCTAssertEqual(estimate.pricedTokens, 900_000)
        XCTAssertEqual(estimate.usd, 2.0125, accuracy: 0.000_001)
    }

    func testScopesFollowProviderIDsAndIgnoreAccountScopedOnAThirdParty() throws {
        let sharedA = try XCTUnwrap(CodexBillingRoute(id: "external-a", provider: "relay", name: "Relay"))
        let sharedB = try XCTUnwrap(CodexBillingRoute(id: "external-b", provider: "relay", name: "Relay"))
        let managed = try XCTUnwrap(CodexBillingRoute(id: "managed-a", provider: "tokenfield-a", name: "Managed", scope: .managedAccount))
        let sessions = [
            pricedSession(id: "relay-one", subscription: #""synthetic-account""#),
            pricedSession(id: "relay-two"),
            pricedSession(id: "managed-one", provider: "tokenfield-a"),
            pricedSession(id: "managed-two", provider: "tokenfield-b"),
        ]
        XCTAssertEqual(spend(sessions, route: sharedA).tokens, 1_800_000)
        XCTAssertEqual(spend(sessions, route: sharedB).tokens, 1_800_000)
        XCTAssertEqual(spend(sessions, route: sharedA).route.scope, .provider)
        XCTAssertEqual(spend(sessions, route: managed).tokens, 900_000)
        XCTAssertEqual(spend(sessions, route: managed).route.scope, .managedAccount)
        XCTAssertNil(spend([pricedSession(id: "unknown", model: "gpt-5.2-unknown")], route: sharedA).amount)
    }

    func testOpenAICostRequiresUnambiguousAPIMetadata() throws {
        let route = try XCTUnwrap(CodexBillingRoute(id: "openai", provider: "openai", name: "OpenAI API"))
        let legacy = pricedSession(id: "legacy", provider: "openai")
        let subscription = pricedSession(id: "subscription", provider: "openai", subscription: #""synthetic-account""#)
        XCTAssertNil(spend([legacy, subscription], route: route).amount)
        XCTAssertNil(spend([legacy, subscription], route: route).tokens)
        let api = pricedSession(id: "api", provider: "openai", subscription: "null")
        XCTAssertEqual(spend([legacy, subscription, api], route: route).tokens, 900_000)
        XCTAssertTrue(spend([legacy, subscription, api], route: route).partial)
        XCTAssertEqual(records([legacy, subscription, api]).first?.codex, 2_700_000)
    }

    func testProviderChangeKeepsActivityTotalsWithoutMovingSpendBetweenRoutes() throws {
        var accumulator = CodexTelemetryAccumulator(fileID: "mixed-provider", calendar: calendar)
        accumulator.consume(line: event("session_meta", #"{"model_provider":"tokenfield-a"}"#, at: midnight))
        let first = usage(input: 80, cached: 20, output: 20)
        accumulator.consume(line: response(first, cumulative: first, id: "a", at: midnight))
        accumulator.consume(line: event("session_meta", #"{"model_provider":"tokenfield-b"}"#, at: afterMidnight))
        let session = accumulator.snapshot()
        let b = try XCTUnwrap(CodexBillingRoute(id: "b", provider: "tokenfield-b", name: "B", scope: .managedAccount))
        XCTAssertNil(spend([session], route: b).tokens)
        XCTAssertNil(spend([session], route: b).amount)
        XCTAssertTrue(spend([session], route: b).partial)
        XCTAssertEqual(records([session]).first?.codex, 100)
    }

    func testPartialFlagUsesActualCandidateLimitInsteadOfVisibleSessionCount() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("sessions/2033/05/18")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func writeRollout(_ index: Int) throws {
            let header = event("session_meta", #"{"id":"demo-\#(index)","model_provider":"relay"}"#, at: midnight)
            try (header + Data([10])).write(to: folder.appendingPathComponent("rollout-\(index).jsonl"))
        }
        for index in 0..<60 { try writeRollout(index) }
        let reader = CodexLogReader(rootURL: root, calendar: calendar)
        let exact = try await reader.refresh(now: date(afterMidnight))
        XCTAssertEqual(exact.sessions.count, 30)
        XCTAssertEqual(exact.usageSessions.count, 60)
        XCTAssertFalse(exact.isUsageScanLimited)
        try writeRollout(60)
        let truncated = try await reader.refresh(now: date(afterMidnight).addingTimeInterval(6))
        XCTAssertTrue(truncated.isUsageScanLimited)
        XCTAssertTrue(truncated.withoutQuota().isUsageScanLimited)

        let session = pricedSession(id: "sample")
        let route = try XCTUnwrap(CodexBillingRoute(id: "relay", provider: "relay", name: "Relay"))
        XCTAssertFalse(spend([session], route: route).partial)
        XCTAssertTrue(spend([session], route: route, scanLimited: true).partial)
        XCTAssertTrue(records([session], scanLimited: true).first?.hasPartialCodexUsage == true)
    }
}
