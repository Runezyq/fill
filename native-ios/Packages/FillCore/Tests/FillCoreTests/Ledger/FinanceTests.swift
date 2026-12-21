import XCTest
@testable import FillCore

final class FinanceTests: XCTestCase {
    var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }
    func testBundledCatalogSupportsPricingAndBlankAccount() throws {
        let catalog = Catalog.bundled
        XCTAssertNotNil(DateCodec.date(catalog.latestCheck))
        XCTAssertFalse(catalog.provider("deepseek").hasSubscription)
        XCTAssertTrue(catalog.plans(for: "deepseek").isEmpty)
        XCTAssertEqual(catalog.provider("missing").key, "custom")
        XCTAssertFalse(catalog.models(for: "claude").isEmpty)
        let blank = Account.blank(now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(blank.planId, "chatgpt-plus")
        XCTAssertEqual(blank.monthlyCost, 20)
        XCTAssertEqual(blank.createdAt, "1970-01-01T00:00:00.000Z")
        XCTAssertEqual(try JSONDecoder().decode(Catalog.self, from: JSONEncoder().encode(catalog)), catalog)
    }
    func testBlankAccountSetsRenewalWithoutGuessingAModel() throws {
        let originalZone = NSTimeZone.default
        NSTimeZone.default = TimeZone(secondsFromGMT: 0)!
        defer { NSTimeZone.default = originalZone }
        let now = try XCTUnwrap(DateCodec.date("2026-10-15T13:45:00Z"))
        let blank = Account.blank(now: now)
        XCTAssertEqual(blank.renewAt, "2026-11-15T00:00:00.000Z")
        XCTAssertNil(blank.modelId)
        XCTAssertEqual(Schedule.timeline(accounts: [blank], expiries: [], now: now, calendar: calendar).map(\.kind), [.renew])
    }

    func testBlankAccountUsesCurrentCatalogInsteadOfMissingDefaultPrice() throws {
        let catalog = Catalog(providers: [Provider(key: "sample", name: "示例", color: "#123456",
            hasSubscription: true, defaultBilling: .subscription, currency: .cny)],
            plans: [Plan(id: "sample-plan", provider: "sample", name: "Standard", price: 42, currency: .cny,
                limits: "Test", resetKind: .weekly, source: "https://example.com/pricing", checked: "2026-10-31")],
            models: [APIModel(id: "sample-model", provider: "sample", name: "Example", input: 1, output: 2,
                currency: .cny, tier: "balanced", source: "https://example.com/pricing", checked: "2026-10-31")])
        let blank = Account.blank(catalog: catalog)
        XCTAssertEqual(blank.name, "示例 Standard")
        XCTAssertEqual(blank.provider, "sample")
        XCTAssertEqual(blank.planId, "sample-plan")
        XCTAssertNil(blank.modelId)
        XCTAssertEqual(blank.monthlyCost, 42)
        XCTAssertEqual(blank.currency, .cny)
        XCTAssertEqual(blank.resetKind, .weekly)
        let noPrices = Account.blank(catalog: Catalog())
        XCTAssertEqual(noPrices.monthlyCost, 0)
        XCTAssertNil(noPrices.planId)
    }
    func testPriceFixturesAndSpendSorting() throws {
        let catalog = Catalog.bundled
        let max5 = try XCTUnwrap(catalog.plans.first { $0.id == "claude-max5" })
        let glm = try XCTUnwrap(catalog.plans.first { $0.id == "glm-lite" })
        XCTAssertEqual(Finance.cny(max5.price, currency: max5.currency, rate: 7.1), 710)
        XCTAssertEqual(glm.price, 118)
        let slices = Finance.monthlySpend(accounts: [Account(id: 1, monthlyCost: 118, currency: .cny), Account(id: 2, provider: "claude", monthlyCost: 100)], settings: AppSettings())
        XCTAssertEqual(slices.map(\.id), [2, 1])
        XCTAssertEqual(slices.map(\.cny), [710, 118])
        XCTAssertEqual(try XCTUnwrap(slices.first).color, "#d97757")
    }

    func testRestoredCountsAndModelDoNotAffectMonthlyFee() throws {
        let account = Account(id: 3, name: "Old", provider: "chatgpt", billing: .subscription,
                              monthlyCost: 20, currency: .usd, modelId: "legacy-selection")
        let counts = [Usage(id: 8, accountId: 3, day: "2026-12-01", count: 10, intensity: .code)]
        let saved = Backup(accounts: [account], usage: counts, settings: AppSettings(usdRate: 7.1))
        let reopened = try JSONDecoder().decode(Backup.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(reopened.usage, counts)
        XCTAssertEqual(reopened.accounts.first?.modelId, "legacy-selection")
        XCTAssertEqual(Finance.monthlySpend(accounts: reopened.accounts, settings: reopened.settings).first?.cny, 142)
    }
}
