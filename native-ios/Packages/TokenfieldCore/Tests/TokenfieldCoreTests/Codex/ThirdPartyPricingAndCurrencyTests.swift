import XCTest
@testable import TokenfieldCore

final class ThirdPartyPricingAndCurrencyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Item 5: DisplayCurrency & ExchangeRateTable & Legacy JPY Migration

    func testLegacyJPYSettingsAutoMigratesToCustomDisplayCurrencyWhilePreservingLedgerAccounts() throws {
        let legacyJSON = """
        {
          "id": "main",
          "usdRate": 7.1,
          "jpyRate": 0.045,
          "displayCurrency": "JPY",
          "remindHours": 24,
          "handle": ""
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.useCustomDisplayCurrency)
        XCTAssertEqual(decoded.customDisplayCurrency?.code, "JPY")
        XCTAssertEqual(decoded.effectiveDisplayCurrency.code, "JPY")
        XCTAssertEqual(decoded.effectiveDisplayCurrency.resolvedSymbol, "JP¥")

        // Ledger account with Currency.jpy still decodes and calculates spend properly.
        let account = Account(id: 1, name: "JP Plan", provider: "custom", billing: .subscription, monthlyCost: 2000, currency: .jpy)
        let cny = Finance.cny(account.monthlyCost, currency: account.currency, rate: decoded.usdRate, jpyRate: decoded.jpyRate)
        XCTAssertEqual(cny, 90.0, accuracy: 0.0001)
    }

    func testFrankfurterExchangeRateTableDecodingManualOverrideAndFallback() throws {
        let payload = """
        {
          "amount": 1.0,
          "base": "USD",
          "date": "2027-01-14",
          "rates": {
            "CNY": 6.80,
            "EUR": 0.92,
            "GBP": 0.79,
            "JPY": 152.0,
            "KRW": 1380.0
          }
        }
        """
        let table = try ExchangeRateTable.decode(Data(payload.utf8), now: now)
        XCTAssertEqual(table.usdToCNY, 6.80, accuracy: 0.0001)
        XCTAssertEqual(table.rates["EUR"] ?? 0, 0.92, accuracy: 0.0001)
        XCTAssertEqual(table.rates["USD"] ?? 0, 1.0, accuracy: 0.0001)

        var settings = AppSettings(
            usdRate: table.usdToCNY,
            jpyRate: table.jpyToCNY,
            exchangeRatesPerUSD: table.rates,
            customCurrencyRatesPerUSD: ["TWD": 32.5, "EUR": 0.95]
        )
        // Manual override takes priority over ECB rate.
        let eur = Finance.convertFromUSD(10.0, to: DisplayCurrency(code: "EUR", symbol: "€"), settings: settings)
        XCTAssertFalse(eur.isFallbackUSD)
        XCTAssertEqual(eur.amount, 9.5, accuracy: 0.0001)
        XCTAssertEqual(Finance.formatMoney(eur.amount, displayCurrency: eur.currency), "€9.50")

        // Non-ECB currency with manual rate converts cleanly.
        let twd = Finance.convertFromUSD(10.0, to: DisplayCurrency(code: "TWD", symbol: "NT$"), settings: settings)
        XCTAssertFalse(twd.isFallbackUSD)
        XCTAssertEqual(twd.amount, 325.0, accuracy: 0.0001)

        // Zero-fraction currency (KRW) formats without decimals.
        let krw = Finance.convertFromUSD(10.0, to: DisplayCurrency(code: "KRW", symbol: "₩"), settings: settings)
        XCTAssertEqual(Finance.formatMoney(krw.amount, displayCurrency: krw.currency, grouped: true), "₩13,800")

        // Unsupported currency without manual rate falls back to USD (never 0).
        settings.customCurrencyRatesPerUSD.removeValue(forKey: "TWD")
        let missing = Finance.convertFromUSD(10.0, to: DisplayCurrency(code: "TWD", symbol: "NT$"), settings: settings)
        XCTAssertTrue(missing.isFallbackUSD)
        XCTAssertEqual(missing.currency.code, "USD")
        XCTAssertEqual(missing.amount, 10.0, accuracy: 0.0001)
    }

    // MARK: - Item 3: Third-Party Agent Four-Tier Pricing Resolution & AI JSON Validation

    func testThirdPartyAgentCostResolverFourTiersAndUnpricedReturnsNil() {
        let settings = AppSettings(usdRate: 7.0)
        let usageWithAll = AgentBridgeReport.DailyUsage(
            date: "2026-12-15",
            totalTokens: 1_000_000,
            requests: 10,
            inputTokens: 800_000,
            cachedTokens: 600_000,
            outputTokens: 200_000,
            model: "deepseek-chat",
            costUSD: 1.23
        )
        let reportWithHint = AgentBridgeReport(
            id: "opencode",
            displayName: "OpenCode",
            updatedAt: now,
            providesSessionStatus: true,
            sessions: [],
            quotaWindows: [],
            dailyUsage: [usageWithAll],
            pricing: .init(model: "bridge-model", inputPerMillion: 5.0, cachedInputPerMillion: 0.5, outputPerMillion: 15.0, currency: "USD")
        )

        // Tier 1: Bridge direct costUSD wins over user custom config.
        let customCfg = ThirdPartyAgentPricingConfig(
            mode: .custom,
            customPricing: .init(inputPerMillion: 10, cachedInputPerMillion: 1, outputPerMillion: 30, currencyCode: "USD"),
            customModelName: "My Custom"
        )
        let tier1 = AgentCostResolver.resolve(usage: usageWithAll, report: reportWithHint, userConfig: customCfg, settings: settings)
        XCTAssertEqual(tier1?.source, .bridgeReportedCost)
        XCTAssertEqual(tier1?.costUSD ?? -1, 1.23, accuracy: 0.0001)
        XCTAssertEqual(tier1?.isEstimated, false)

        // Tier 2: User custom pricing beats bridge hint & built-in model.
        // inputTokens(800k) includes cached(600k) -> uncached=200k * 10 + cached=600k * 1 + output=200k * 30 = 2 + 0.6 + 6 = $8.60
        let usageNoDirectCost = AgentBridgeReport.DailyUsage(
            date: "2026-12-15",
            totalTokens: 1_000_000,
            requests: 10,
            inputTokens: 800_000,
            cachedTokens: 600_000,
            outputTokens: 200_000,
            model: "deepseek-chat"
        )
        let tier2 = AgentCostResolver.resolve(usage: usageNoDirectCost, report: reportWithHint, userConfig: customCfg, settings: settings)
        XCTAssertEqual(tier2?.source, .userCustomPricing)
        XCTAssertEqual(tier2?.costUSD ?? -1, 8.60, accuracy: 0.0001)

        // Tier 3: Bridge pricing hint beats built-in model when user config is auto.
        // 200k * 5 + 600k * 0.5 + 200k * 15 = 1.0 + 0.3 + 3.0 = $4.30
        let tier3 = AgentCostResolver.resolve(usage: usageNoDirectCost, report: reportWithHint, userConfig: .auto, settings: settings)
        XCTAssertEqual(tier3?.source, .bridgePricingHint)
        XCTAssertEqual(tier3?.costUSD ?? -1, 4.30, accuracy: 0.0001)

        // Tier 4: Built-in model catalog match when no bridge pricing hint.
        let reportNoHint = AgentBridgeReport(
            id: "opencode",
            displayName: "OpenCode",
            updatedAt: now,
            providesSessionStatus: true,
            sessions: [],
            quotaWindows: [],
            dailyUsage: [usageNoDirectCost],
            pricing: nil
        )
        let tier4 = AgentCostResolver.resolve(usage: usageNoDirectCost, report: reportNoHint, userConfig: .auto, settings: settings)
        XCTAssertEqual(tier4?.source, .autoMatchedModel)
        XCTAssertGreaterThan(tier4?.costUSD ?? 0, 0)

        // Unpriced multi-model agent with no model name returns nil (never 0).
        let unpricedUsage = AgentBridgeReport.DailyUsage(date: "2026-12-15", totalTokens: 500_000, requests: 5)
        let tierNil = AgentCostResolver.resolve(usage: unpricedUsage, report: reportNoHint, userConfig: .auto, settings: settings)
        XCTAssertNil(tierNil)
    }

    func testAgentPricingAIPromptJSONValidation() {
        let validReply = """
        这是最新定价：
        ```json
        {
          "model": "DeepSeek V4.1 Flash",
          "currency": "CNY",
          "inputPerMillion": 2.0,
          "cachedInputPerMillion": 0.04,
          "outputPerMillion": 8.0,
          "extraUnknown": true
        }
        ```
        """
        let parsed = AgentPricingAIPromptHelper.parseAIJSON(validReply)
        XCTAssertEqual(parsed?.modelName, "DeepSeek V4.1 Flash")
        XCTAssertEqual(parsed?.pricing.currencyCode, "CNY")
        XCTAssertEqual(parsed?.pricing.inputPerMillion, 2.0)
        XCTAssertEqual(parsed?.pricing.cachedInputPerMillion, 0.04)
        XCTAssertEqual(parsed?.pricing.outputPerMillion, 8.0)

        // Reject negative prices & absurdly large values.
        XCTAssertNil(AgentPricingAIPromptHelper.parseAIJSON(#"{"inputPerMillion": -1, "outputPerMillion": 5}"#))
        XCTAssertNil(AgentPricingAIPromptHelper.parseAIJSON(#"{"inputPerMillion": 9999999, "outputPerMillion": 5}"#))
        XCTAssertNil(AgentPricingAIPromptHelper.parseAIJSON(#"{"inputPerMillion": 0, "outputPerMillion": 0}"#))
    }

    // MARK: - Item 6: GitHub Card Independent Currency & SVG Escaping

    func testGitHubCardIndependentCurrencyOverrideAndXMLEscaping() {
        let settings = AppSettings(
            usdRate: 7.0,
            displayCurrency: .cny,
            exchangeRatesPerUSD: ["CNY": 7.0, "EUR": 0.90]
        )
        let customCurrency = DisplayCurrency(code: "EUR", symbol: "€&")
        let records = [
            GitHubCardDailyRecord(date: "2026-12-15", codex: 100_000, estimatedCostUSD: 10.0)
        ]
        var config = GitHubCardConfig(enabled: true, showAPIValue: true, cardCurrencyChoice: .fixed(customCurrency))
        let opts = config.renderOptions(availableThirdPartyAgents: [], settings: settings)
        let summary = GitHubCardAggregator.summarize(records: records, settings: settings, options: opts, now: now)
        XCTAssertEqual(summary.resolvedDisplayCurrency.code, "EUR")
        XCTAssertEqual(summary.equivalentAPIValue ?? 0, 9.0, accuracy: 0.001)

        let svg = GitHubCardSVGRenderer.renderStatsCard(summary: summary, theme: .light, options: opts)
        XCTAssertTrue(svg.contains("€&amp;9.00"), "Custom symbol must be XML-escaped in SVG")

        // Switch to USD fixed
        config.cardCurrencyChoice = .fixed(.usd)
        let usdSummary = GitHubCardAggregator.summarize(
            records: records,
            settings: settings,
            options: config.renderOptions(availableThirdPartyAgents: [], settings: settings),
            now: now
        )
        XCTAssertEqual(usdSummary.resolvedDisplayCurrency.code, "USD")
        XCTAssertEqual(usdSummary.equivalentAPIValue ?? 0, 10.0, accuracy: 0.001)
    }

    // MARK: - Item 1: RemoteSentinelEngine Strict 3-State Gate

    func testRemoteSentinelDoesNotFireFalseRecoveryWhenWeeklyMissingOrStaleExhausted() {
        let config = SentinelRuleConfig(enabled: true, channelKind: .bark, webhookURL: "https://api.day.app/test/", notifyQuotaRecovered: true)
        var state = SentinelTrackerState()

        // Step 1: Weekly exhausted at t0, resets in 4 days.
        let blockedSummary = CodexStatusSummary(
            remainingPercent: 0,
            windowMinutes: 10_080,
            phase: .quiet,
            activeTasks: 0,
            fiveHour: .init(
                observation: .init(remaining: 100, resetsAt: now.addingTimeInterval(3_600), observedAt: now),
                durationMinutes: 300,
                source: .account,
                validUntil: now.addingTimeInterval(300),
                isCurrent: true
            ),
            weekly: .init(
                observation: .init(remaining: 0, resetsAt: now.addingTimeInterval(4 * 86_400), observedAt: now),
                durationMinutes: 10_080,
                source: .account,
                validUntil: now.addingTimeInterval(300),
                isCurrent: true
            )
        )
        let ev1 = RemoteSentinelEngine.evaluate(sessions: [], statusSummary: blockedSummary, config: config, state: &state, now: now)
        XCTAssertTrue(ev1.isEmpty)
        XCTAssertTrue(state.wasQuotaBlocked)

        // Step 2: 20 minutes later, weekly reading has isCurrent=false (past 300s report age) but resetsAt is still 4 days away.
        // Even if 5h is fresh & 100%, weekly is STILL blocked — must NOT send recovery!
        let later = now.addingTimeInterval(1_200)
        let staleWeeklyBlocked = CodexStatusSummary(
            remainingPercent: 100,
            windowMinutes: 300,
            phase: .quiet,
            activeTasks: 0,
            fiveHour: .init(
                observation: .init(remaining: 100, resetsAt: later.addingTimeInterval(18_000), observedAt: later),
                durationMinutes: 300,
                source: .account,
                validUntil: later.addingTimeInterval(300),
                isCurrent: true
            ),
            weekly: .init(
                observation: .init(remaining: 0, resetsAt: now.addingTimeInterval(4 * 86_400), observedAt: now),
                durationMinutes: 10_080,
                source: .account,
                validUntil: now.addingTimeInterval(300),
                isCurrent: false
            )
        )
        let ev2 = RemoteSentinelEngine.evaluate(sessions: [], statusSummary: staleWeeklyBlocked, config: config, state: &state, now: later)
        XCTAssertTrue(ev2.isEmpty)
        XCTAssertTrue(state.wasQuotaBlocked)

        // Step 3: Weekly is nil (unknown) while 5h is 100% — must stay unknown, NEVER default weekUsable to true!
        let missingWeekly = CodexStatusSummary(
            remainingPercent: 100,
            windowMinutes: 300,
            phase: .quiet,
            activeTasks: 0,
            fiveHour: staleWeeklyBlocked.fiveHour,
            weekly: nil
        )
        let ev3 = RemoteSentinelEngine.evaluate(sessions: [], statusSummary: missingWeekly, config: config, state: &state, now: later)
        XCTAssertTrue(ev3.isEmpty)
        XCTAssertTrue(state.wasQuotaBlocked)

        // Step 4: Both windows present, current, and > 0% -> NOW fire genuine recovery!
        let unlocked = now.addingTimeInterval(4 * 86_400 + 60)
        let bothUsable = CodexStatusSummary(
            remainingPercent: 100,
            windowMinutes: 300,
            phase: .quiet,
            activeTasks: 0,
            fiveHour: .init(
                observation: .init(remaining: 100, resetsAt: unlocked.addingTimeInterval(18_000), observedAt: unlocked),
                durationMinutes: 300,
                source: .account,
                validUntil: unlocked.addingTimeInterval(300),
                isCurrent: true
            ),
            weekly: .init(
                observation: .init(remaining: 100, resetsAt: unlocked.addingTimeInterval(7 * 86_400), observedAt: unlocked),
                durationMinutes: 10_080,
                source: .account,
                validUntil: unlocked.addingTimeInterval(300),
                isCurrent: true
            )
        )
        let ev4 = RemoteSentinelEngine.evaluate(sessions: [], statusSummary: bothUsable, config: config, state: &state, now: unlocked)
        XCTAssertEqual(ev4.count, 1)
        XCTAssertEqual(ev4.first?.kind, .quotaRecovered)
        XCTAssertFalse(state.wasQuotaBlocked)
    }
}
