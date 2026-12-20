import Foundation
import XCTest
@testable import TokenfieldCore

final class MultiCurrencyAndPromptTests: XCTestCase {
    func testExplicitNoResetSurvivesRenewalAndAnchorInKeyValueReply() throws {
        let now = try XCTUnwrap(DateCodec.date("2026-11-23T00:00:00Z"))
        let reply = """
        service: Fixture Subscription
        reset_cycle: none
        renew_date: 2026-12-01
        reset_anchor: 2026-12-01T08:00:00+08:00
        """
        let parsed = try XCTUnwrap(AISubscriptionPromptParser.parse(reply, now: now))
        XCTAssertEqual(parsed.resetKind, ResetKind.none)
        XCTAssertEqual(parsed.renewAt, "2026-12-01")
        XCTAssertEqual(parsed.resetAnchor, "2026-12-01T08:00:00+08:00")

        let account = parsed.applying(to: nil, now: now)
        XCTAssertFalse(account.notifyReset)
        XCTAssertNil(Schedule.nextReset(account, now: now))
        XCTAssertNotNil(Schedule.nextRenewal(account, now: now))
        XCTAssertEqual(Schedule.timeline(accounts: [account], expiries: [], now: now).map(\.kind), [.renew])
    }

    func testExplicitNoResetSurvivesDatesInJSONAndChineseReplies() throws {
        let replies = [
            #"{"service":"Fixture Subscription","reset_cycle":"none","renew_date":"2026-12-01"}"#,
            #"{"service":"Fixture Subscription","reset_cycle":" NONE ","reset_anchor":"2026-12-01T08:00:00+08:00"}"#,
            "服务：测试订阅\n重置周期：不追踪\n续费日期：2026-12-01"
        ]
        for reply in replies {
            let parsed = try XCTUnwrap(AISubscriptionPromptParser.parse(reply))
            XCTAssertEqual(parsed.resetKind, ResetKind.none, reply)
        }
    }

    func testExplicitNoResetDisablesExistingScheduleWithoutChangingOriginalAccount() throws {
        let now = try XCTUnwrap(DateCodec.date("2026-11-23T00:00:00Z"))
        let existing = Account(id: 42, name: "Fixture Subscription", resetKind: .weekly,
                               resetAnchor: "2026-11-24T00:00:00Z", notifyReset: true,
                               createdAt: DateCodec.iso(now))
        let parsed = try XCTUnwrap(AISubscriptionPromptParser.parse("""
        service: Fixture Subscription
        reset_cycle: none
        renew_date: 2026-12-01
        """, now: now))
        let updated = parsed.applying(to: existing, now: now)
        XCTAssertEqual(updated.id, existing.id)
        XCTAssertEqual(updated.resetKind, ResetKind.none)
        XCTAssertEqual(updated.resetAnchor, existing.resetAnchor)
        XCTAssertEqual(updated.notifyReset, existing.notifyReset)
        XCTAssertNil(Schedule.nextReset(updated, now: now))
        XCTAssertNotNil(Schedule.nextRenewal(updated, now: now))
        XCTAssertEqual(existing.resetKind, .weekly)
        XCTAssertNotNil(Schedule.nextReset(existing, now: now))
    }

    func testOmittedResetCycleStillDefaultsToMonthlyWithDates() throws {
        let parsed = try XCTUnwrap(AISubscriptionPromptParser.parse("""
        service: Fixture Subscription
        renew_date: 2026-12-01
        reset_anchor: 2026-12-01T08:00:00+08:00
        """))
        XCTAssertEqual(parsed.resetKind, .monthly)
    }

    func testAppSettingsDecodesLegacyJSONWithoutJPYOrDisplayCurrency() throws {
        let legacy = Data(#"{"id":"main","usdRate":7.2,"remindHours":24,"handle":"Alice"}"#.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacy)
        XCTAssertEqual(decoded.usdRate, 7.2)
        XCTAssertEqual(decoded.jpyRate, AppSettings.defaultJPYRate)
        XCTAssertEqual(decoded.displayCurrency, .cny)
        XCTAssertEqual(decoded.handle, "Alice")
    }

    func testMultiCurrencyConversionAcrossCNYUSDAndJPY() {
        let settings = AppSettings(usdRate: 7.2, jpyRate: 0.048, displayCurrency: .jpy)
        // 3000 JPY -> 144 CNY -> 20 USD
        let cny = Finance.cny(3000, currency: .jpy, rate: settings.usdRate, jpyRate: settings.jpyRate)
        XCTAssertEqual(cny, 144.0, accuracy: 0.001)

        let usd = Finance.convert(3000, from: .jpy, to: .usd, settings: settings)
        XCTAssertEqual(usd, 20.0, accuracy: 0.001)

        let backToJPY = Finance.fromCNY(144.0, to: .jpy, settings: settings)
        XCTAssertEqual(backToJPY, 3000.0, accuracy: 0.001)
    }

    func testMultiCurrencyExchangeRateQuoteDecoding() throws {
        let now = try XCTUnwrap(DateCodec.date("2026-11-23T00:00:00Z"))
        let payload = Data(#"{"amount":1.0,"base":"USD","date":"2026-11-20","rates":{"CNY":7.20,"JPY":150.0}}"#.utf8)
        let quote = try MultiCurrencyExchangeRateQuote.decode(payload, now: now)
        XCTAssertEqual(quote.date, "2026-11-20")
        XCTAssertEqual(quote.usdToCNY, 7.20, accuracy: 0.0001)
        XCTAssertEqual(quote.jpyToCNY, 0.048, accuracy: 0.0001)
    }

    func testParsesPromptKeyValueWithJPYAndResetSchedule() throws {
        let reply = """
        TOKENFIELD_SUBSCRIPTION
        service: Antigravity (Google AI Pro 日区)
        provider: gemini
        cost: 2900
        currency: JPY
        billing: subscription
        reset_cycle: monthly
        reset_hours: 5
        renew_date: 2026-12-15
        note: 日区 Google One 扣款
        """
        let parsed = try XCTUnwrap(AISubscriptionPromptParser.parse(reply))
        XCTAssertEqual(parsed.name, "Antigravity (Google AI Pro 日区)")
        XCTAssertEqual(parsed.provider, "gemini")
        XCTAssertEqual(parsed.monthlyCost, 2900)
        XCTAssertEqual(parsed.currency, .jpy)
        XCTAssertEqual(parsed.resetKind, .monthly)
        XCTAssertEqual(parsed.renewAt, "2026-12-15")
        XCTAssertEqual(parsed.note, "日区 Google One 扣款")
    }

    func testParsesFencedJSONAndChineseKeys() throws {
        let jsonReply = """
        ```json
        {"service":"Claude Pro","cost":20,"currency":"USD","reset_cycle":"weekly","renew_date":"2026-12-01"}
        ```
        """
        let parsedJSON = try XCTUnwrap(AISubscriptionPromptParser.parse(jsonReply))
        XCTAssertEqual(parsedJSON.provider, "claude")
        XCTAssertEqual(parsedJSON.monthlyCost, 20)
        XCTAssertEqual(parsedJSON.currency, .usd)
        XCTAssertEqual(parsedJSON.resetKind, .weekly)

        let chineseReply = """
        服务名：Antigravity
        费用：¥140
        重置周期：每周
        续费日期：2026-12-10
        """
        let parsedCN = try XCTUnwrap(AISubscriptionPromptParser.parse(chineseReply))
        XCTAssertEqual(parsedCN.provider, "gemini")
        XCTAssertEqual(parsedCN.monthlyCost, 140)
        XCTAssertEqual(parsedCN.currency, .cny)
        XCTAssertEqual(parsedCN.resetKind, .weekly)
        XCTAssertEqual(parsedCN.renewAt, "2026-12-10")
    }
}
