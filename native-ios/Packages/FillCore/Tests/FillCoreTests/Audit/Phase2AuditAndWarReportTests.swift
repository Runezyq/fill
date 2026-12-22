import Foundation
import XCTest
@testable import FillCore

final class Phase2AuditAndWarReportTests: XCTestCase {
    private var shanghaiCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return cal
    }

    // MARK: - Top 1: Data Transparency Audit & Bridge Validator

    func testReadContractsCoverAllSourcesAndListNeverReadGuarantees() {
        let sources: [AgentSourceAuditID] = [
            .codex, .antigravity, .claudeCode, .geminiCLI, .cursor,
            .localAgent("deepseek-harness"), .bridge("opencode")
        ]
        for id in sources {
            let contract = AgentSourceReadContract.contract(for: id)
            XCTAssertFalse(contract.defaultPaths.isEmpty, "Missing default path for \(id.rawKey)")
            XCTAssertFalse(contract.readFields.isEmpty, "Missing readFields for \(id.rawKey)")
            XCTAssertFalse(contract.neverReadFields.isEmpty, "Missing neverReadFields for \(id.rawKey)")
            // Ensure no path leaks raw /Users/
            for path in contract.defaultPaths {
                XCTAssertFalse(path.contains("/Users/"))
            }
        }
    }

    func testBridgeValidatorAcceptsValidReportWithZeroDiagnostics() throws {
        let now = try Date("2026-12-15T12:00:00Z", strategy: .iso8601)
        let json = """
        {
          "schemaVersion": 1,
          "agentId": "opencode",
          "displayName": "OpenCode",
          "updatedAt": "2026-12-15T11:55:00Z",
          "sessions": [
            { "id": "ses-1", "phase": "running", "startedAt": "2026-12-15T11:50:00Z", "updatedAt": "2026-12-15T11:55:00Z", "activity": "command" }
          ],
          "quotaWindows": [
            { "id": "5h", "label": "5h", "observedAt": "2026-12-15T11:55:00Z", "remainingPercent": 80 }
          ],
          "dailyUsage": [
            { "date": "2026-12-15", "totalTokens": 120000, "requests": 4, "costUSD": 0.42 }
          ],
          "pricing": { "model": "deepseek-chat", "inputPerMillion": 0.28, "outputPerMillion": 0.42 }
        }
        """
        let diags = BridgeValidator.validate(Data(json.utf8), fileName: "opencode.json", expectedAgentID: "opencode", now: now)
        XCTAssertTrue(diags.isEmpty, "Expected no diagnostics, got: \(diags)")
    }

    func testBridgeValidatorDetectsFieldErrorsWithoutLeakingRawValues() throws {
        let now = try Date("2026-12-15T12:00:00Z", strategy: .iso8601)
        let secretSentinel = "SECRET_PROMPT_SENTINEL_999"
        let json = """
        {
          "schemaVersion": 1,
          "agentId": "other-agent",
          "displayName": 12345,
          "updatedAt": "\(secretSentinel)",
          "sessions": [
            { "id": "dup-1", "phase": "running", "updatedAt": "2026-12-15T11:00:00Z" },
            { "id": "dup-1", "phase": "bogus", "updatedAt": "2026-12-15T11:00:00Z" }
          ],
          "quotaWindows": [
            { "id": "q1", "label": "5h", "observedAt": "2026-12-15T11:00:00Z", "remainingPercent": -5 }
          ],
          "dailyUsage": [
            { "date": "2026-12-15", "totalTokens": -100, "requests": "\(secretSentinel)" },
            { "date": "2026-12-15", "totalTokens": 50 }
          ]
        }
        """
        let diags = BridgeValidator.validate(Data(json.utf8), fileName: "/Users/alice/.fill/agent-bridge/opencode.json", expectedAgentID: "opencode", now: now)
        let codes = Set(diags.map(\.code))
        XCTAssertTrue(codes.contains(.agentIDMismatch))
        XCTAssertTrue(codes.contains(.typeMismatch))
        XCTAssertTrue(codes.contains(.invalidTimestamp))
        XCTAssertTrue(codes.contains(.duplicateID))
        XCTAssertTrue(codes.contains(.negativeValue))

        XCTAssertTrue(diags.contains { $0.fieldPath == "dailyUsage[0].totalTokens" && $0.code == .negativeValue })
        XCTAssertTrue(diags.contains { $0.fieldPath == "dailyUsage[0].requests" && $0.code == .typeMismatch && $0.actualType == "String" })
        XCTAssertTrue(diags.contains { $0.fieldPath == "dailyUsage[1].date" && $0.code == .duplicateID })
        XCTAssertTrue(diags.contains { $0.fieldPath == "sessions[1].id" && $0.code == .duplicateID })

        // Verify sentinel value and user path NEVER appear anywhere in diagnostics
        for d in diags {
            XCTAssertFalse(d.actualType.contains(secretSentinel))
            XCTAssertFalse(d.shortSummary.contains(secretSentinel))
            XCTAssertFalse(d.fileName.contains("/Users/"))
            XCTAssertEqual(d.fileName, "opencode.json")
        }
    }

    func testBridgeValidatorUnknownSchemaVersionFailsImmediatelyWithoutPartialGuesses() {
        let json = """
        {
          "schemaVersion": 99,
          "agentId": 123,
          "dailyUsage": "broken"
        }
        """
        let diags = BridgeValidator.validate(Data(json.utf8), fileName: "future.json")
        XCTAssertEqual(diags.count, 1)
        XCTAssertEqual(diags.first?.code, .unsupportedSchemaVersion)
        XCTAssertEqual(diags.first?.fieldPath, "schemaVersion")
    }

    func testBridgeValidatorMalformedJSONAndOversizedFile() {
        let badDiags = BridgeValidator.validate(Data("{not json".utf8), fileName: "broken.json")
        XCTAssertEqual(badDiags.first?.code, .malformedJSON)

        let hugeData = Data(repeating: 0x20, count: AgentBridgeReport.maximumFileBytes + 1)
        let sizeDiags = BridgeValidator.validate(hugeData, fileName: "huge.json")
        XCTAssertEqual(sizeDiags.first?.code, .fileTooLarge)
    }

    func testDiagnosticRedactorStripsHomePathsEmailsAndCapsAt50() {
        var manyDiags: [BridgeValidationDiagnostic] = []
        for i in 0..<65 {
            manyDiags.append(.init(
                fileName: "test.json",
                fieldPath: "dailyUsage[\(i)].totalTokens",
                code: .negativeValue,
                expected: "Int >= 0",
                actualType: "NegativeInt"
            ))
        }
        let probe = AgentSourceProbe(
            id: .bridge("test"),
            displayName: "TestAgent",
            status: .parseError,
            resolvedPaths: ["/Users/secretuser/.fill/agent-bridge/test.json"],
            recordCount: 0,
            issueSummary: "Owner secret.person@example.com path /private/Users/secretuser/work",
            diagnostics: manyDiags
        )
        let report = AgentDataAuditor.makeReport(probes: [probe], disabled: [])
        let text = DiagnosticRedactor.plainText(report, appVersion: "1.1.2beta3")

        XCTAssertFalse(text.contains("/Users/secretuser"))
        XCTAssertFalse(text.contains("secret.person@example.com"))
        XCTAssertTrue(text.contains("~/.fill/agent-bridge/test.json"))
        XCTAssertTrue(text.contains("<redacted-email>"))
        XCTAssertTrue(text.contains("另有 15 条诊断已省略"))
    }

    func testDisabledSourceProducesZeroRecordsAndHidesDiagnostics() {
        let diag = BridgeValidationDiagnostic(
            fileName: "opencode.json",
            fieldPath: "schemaVersion",
            code: .missingField,
            expected: "1",
            actualType: "Missing"
        )
        let probe = AgentSourceProbe(
            id: .bridge("opencode"),
            displayName: "OpenCode",
            status: .parseError,
            resolvedPaths: ["/Users/demo/.fill/agent-bridge/opencode.json"],
            lastModified: Date(),
            recordCount: 42,
            issueSummary: "broken",
            diagnostics: [diag]
        )
        let report = AgentDataAuditor.makeReport(probes: [probe], disabled: [.bridge("opencode")])
        let item = try! XCTUnwrap(report.sources.first)
        XCTAssertFalse(item.isEnabled)
        XCTAssertEqual(item.recordCount, 0)
        XCTAssertTrue(item.diagnostics.isEmpty)
        XCTAssertNil(item.lastModified)
        XCTAssertFalse(report.hasIssues)
    }

    // MARK: - Top 2: Annual / Monthly AI War Report

    func testWarReportYearAndMonthBoundariesAndStreakClamping() throws {
        let cal = shanghaiCalendar
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 21, minute: 30))!
        let records: [GitHubCardDailyRecord] = [
            // Prior year Dec 30-31 should NOT leak into 2026 streak or totals
            .init(date: "2025-12-30", codex: 500_000, estimatedCostUSD: 5.0),
            .init(date: "2025-12-31", codex: 500_000, estimatedCostUSD: 5.0),
            // 2026 Jan 1-3 streak (3 days in 2026)
            .init(date: "2026-01-01", codex: 1_000_000, antigravity: 2_000_000, estimatedCostUSD: 12.0),
            .init(date: "2026-01-02", codex: 1_500_000, estimatedCostUSD: 6.0),
            .init(date: "2026-01-03", antigravity: 3_500_000, estimatedCostUSD: 10.0),
            // 2026 Dec 14-15 (2 days in Dec)
            .init(date: "2026-12-14", codex: 4_000_000, estimatedCostUSD: 15.0),
            .init(date: "2026-12-15", codex: 6_000_000, antigravity: 2_000_000, estimatedCostUSD: 25.0)
        ]

        // Annual 2026
        let annualOpts = WarReportOptions(period: .year(2026), currency: .cny, amountMode: .showAmount)
        let annual = try XCTUnwrap(WarReportCalculator.compute(
            records: records,
            settings: AppSettings(usdRate: 7.1, displayCurrency: .cny),
            options: annualOpts,
            calendar: cal,
            now: now
        ))
        XCTAssertEqual(annual.totalTokens, 20_000_000)
        XCTAssertEqual(annual.activeDays, 5)
        XCTAssertEqual(annual.longestStreak?.days, 3)
        XCTAssertEqual(annual.longestStreak?.startDate, "2026-01-01")
        XCTAssertEqual(annual.busiestDay?.date, "2026-12-15")
        XCTAssertEqual(annual.busiestDay?.tokens, 8_000_000)
        XCTAssertEqual(annual.coverageEnd, now)
        XCTAssertEqual(annual.coverageLabel, "截至 12-15")

        // Monthly 2026-12
        let monthlyOpts = WarReportOptions(period: .month(year: 2026, month: 12), currency: .usd, amountMode: .showAmount)
        let monthly = try XCTUnwrap(WarReportCalculator.compute(
            records: records,
            settings: AppSettings(usdRate: 7.1, displayCurrency: .usd),
            options: monthlyOpts,
            calendar: cal,
            now: now
        ))
        XCTAssertEqual(monthly.totalTokens, 12_000_000)
        XCTAssertEqual(monthly.activeDays, 2)
        XCTAssertEqual(monthly.longestStreak?.days, 2)
    }

    func testReportIncludesSmallSharesInTopAgentCaption() throws {
        let cal = shanghaiCalendar
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        let records = [GitHubCardDailyRecord(date: "2026-12-14", claudeCode: 1, codex: 999_999)]
        let metrics = try XCTUnwrap(WarReportCalculator.compute(
            records: records, options: .init(period: .year(2026)), calendar: cal, now: now))
        let primary = try XCTUnwrap(metrics.allFactTags.first { $0.id == "primary-agent" })
        XCTAssertTrue(primary.text.hasSuffix(">99%"), primary.text)
    }

    func testCompactReportNumbersFitThePrintedColumns() {
        let compact = WarReportCalculator.formatCompactTokens
        XCTAssertEqual(compact(.min), "0")
        XCTAssertEqual(compact(999), "999")
        XCTAssertEqual(compact(999_950), "1.0M")
        XCTAssertEqual(compact(999_950_000), "1.00B")
        XCTAssertEqual(compact(999_995_000_000), "1.00T")
        XCTAssertEqual(compact(2_200_000_000_000), "2.20T")
        XCTAssertEqual(compact(.max), "9.22e+18")
        for power in 0...62 {
            XCTAssertLessThanOrEqual(compact(1 << power).count, 8)
        }
    }

    func testReportUsesTheSamePercentageForLabelsAndBars() {
        func share(_ ratio: Double, count: Int = 2) -> String {
            WarReportAgentShare(id: "a", displayName: "A", tokens: ratio > 0 ? 1 : 0, ratio: ratio)
                .percentage(among: count)
        }
        XCTAssertEqual(share(1, count: 1), "100%")
        XCTAssertEqual(share(1), ">99%")
        XCTAssertEqual(share(0.99), "99%")
        XCTAssertEqual(share(0.01), "1%")
        XCTAssertEqual(share(0.00001), "<1%")
        XCTAssertEqual(share(0), "0%")
    }

    func testEnglishReportKeepsTheSameScopeAndDoesNotRevealCost() throws {
        let cal = shanghaiCalendar
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        let records = [
            GitHubCardDailyRecord(date: "2026-12-14", claudeCode: 4, codex: 30),
            GitHubCardDailyRecord(date: "2026-12-15", claudeCode: 2, codex: 70)
        ]
        var options = WarReportOptions(period: .month(year: 2026, month: 12),
                                       amountMode: .shareOnly, includedBuiltInSources: [.codex])
        func make() throws -> WarReportMetrics {
            try XCTUnwrap(WarReportCalculator.compute(records: records, options: options, calendar: cal, now: now))
        }
        let original = try make()
        options.language = .en
        let english = try make()
        XCTAssertEqual(english.totalTokens, 100)
        XCTAssertEqual(english.totalTokens, original.totalTokens)
        XCTAssertEqual(english.chartSeries, original.chartSeries)
        XCTAssertEqual(english.visibleFactTags.map(\.id), original.visibleFactTags.map(\.id))
        XCTAssertEqual(english.coverageLabel, "Through 12-15")
        XCTAssertEqual(english.rhythm.peakWeekdayLabel, "Tue")
        XCTAssertEqual(english.resolvedTitle, "2026-12 · AI usage")
        XCTAssertNil(english.cost)
        XCTAssertNil(english.formattedCost)
        let copy = english.allFactTags.map(\.text) + [try XCTUnwrap(english.selectionFootnote)]
        XCTAssertFalse(copy.joined().contains { !$0.isASCII })
        options.customTitle = "山行"
        options.period = .year(2026)
        XCTAssertEqual(try make().resolvedTitle, "山行")
    }

    func testWarReportSubsetAgentsNormalizeSharesAndShowHonestFootnote() throws {
        let cal = shanghaiCalendar
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        let records = [
            GitHubCardDailyRecord(
                date: "2026-12-15",
                claudeCode: 1_000_000,
                codex: 3_000_000,
                antigravity: 6_000_000,
                thirdParty: ["deepseek-harness": 2_000_000]
            )
        ]
        let thirdParty = [GitHubCardThirdPartyAgent(id: "deepseek-harness", displayName: "DeepSeek Harness")]
        let opts = WarReportOptions(
            period: .year(2026),
            includedBuiltInSources: [.codex],
            includedThirdPartyIDs: ["deepseek-harness"],
            showSelectionScopeFootnote: true
        )
        let metrics = try XCTUnwrap(WarReportCalculator.compute(
            records: records,
            availableBuiltIn: GitHubCardSource.allCases,
            availableThirdParty: thirdParty,
            options: opts,
            calendar: cal,
            now: now
        ))
        XCTAssertEqual(metrics.totalTokens, 5_000_000)
        XCTAssertEqual(metrics.agentShares.count, 2)
        let ratioSum = metrics.agentShares.reduce(0.0) { $0 + $1.ratio }
        XCTAssertEqual(ratioSum, 1.0, accuracy: 0.000_001)
        XCTAssertEqual(metrics.selectionFootnote, "统计范围：已选 2 / 6 个 Agent")
    }

    func testWarReportRhythmOnlyIncludesSelectedCodexAndPastObservationsInThePeriod() throws {
        let cal = shanghaiCalendar
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        let morning = now.addingTimeInterval(-4 * 3600)
        let reset = now.addingTimeInterval(3600)
        let observations = [
            CodexQuotaObservation(scopeID: "fixture", kind: .primary, reportedAt: morning,
                                  remainingPercent: 0, durationMinutes: 300, resetsAt: reset),
            CodexQuotaObservation(scopeID: "fixture", kind: .primary, reportedAt: morning.addingTimeInterval(60),
                                  remainingPercent: 0, durationMinutes: 300, resetsAt: reset.addingTimeInterval(30)),
            CodexQuotaObservation(scopeID: "fixture", kind: .secondary, reportedAt: morning,
                                  remainingPercent: 0, durationMinutes: 10_080, resetsAt: reset.addingTimeInterval(60)),
            CodexQuotaObservation(scopeID: "fixture", kind: .primary, reportedAt: now.addingTimeInterval(60),
                                  remainingPercent: 0, durationMinutes: 300, resetsAt: reset.addingTimeInterval(120)),
            CodexQuotaObservation(scopeID: "fixture", kind: .primary, reportedAt: now.addingTimeInterval(86_400),
                                  remainingPercent: 0, durationMinutes: 300, resetsAt: reset.addingTimeInterval(86_400)),
            CodexQuotaObservation(scopeID: "fixture", kind: .primary, reportedAt: now.addingTimeInterval(-30 * 86_400),
                                  remainingPercent: 0, durationMinutes: 300, resetsAt: reset.addingTimeInterval(-30 * 86_400))
        ]
        let records = [GitHubCardDailyRecord(date: "2026-12-15", codex: 5, cursor: 10)]
        var options = WarReportOptions(period: .month(year: 2026, month: 12), includedBuiltInSources: [.cursor])

        let hidden = try XCTUnwrap(WarReportCalculator.compute(
            records: records, observations: observations, options: options, calendar: cal, now: now
        ))
        XCTAssertEqual(hidden.totalTokens, 10)
        XCTAssertNotNil(hidden.rhythm.peakWeekdayLabel)
        XCTAssertNil(hidden.rhythm.peakHourRange)
        XCTAssertEqual(hidden.rhythm.fiveHourHitCount, 0)
        XCTAssertTrue(Set(hidden.allFactTags.map(\.id)).isDisjoint(with: ["peak-hour", "five-hour-hits"]))

        options.includedBuiltInSources.insert(.codex)
        let visible = try XCTUnwrap(WarReportCalculator.compute(
            records: records, observations: observations, options: options, calendar: cal, now: now
        ))
        XCTAssertEqual(visible.rhythm.peakHourRange, "07:00–09:00")
        XCTAssertEqual(visible.rhythm.fiveHourHitCount, 1)
        XCTAssertTrue(Set(["peak-hour", "five-hour-hits"]).isSubset(of: visible.visibleFactTags.map(\.id)))

        let unavailable = try XCTUnwrap(WarReportCalculator.compute(
            records: records, availableBuiltIn: [.cursor], observations: observations,
            options: options, calendar: cal, now: now
        ))
        XCTAssertEqual(unavailable.rhythm, hidden.rhythm)
    }

    func testWarReportSaturatesTokenTotalsAndKeepsSharesNormalized() throws {
        let cal = shanghaiCalendar
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        let agentID = "fixture-agent"
        let records = [
            GitHubCardDailyRecord(date: "2026-12-01", codex: .max, cursor: .max, thirdParty: [agentID: .max]),
            GitHubCardDailyRecord(date: "2026-12-01", codex: 1, cursor: 1, thirdParty: [agentID: 1]),
            GitHubCardDailyRecord(date: "2026-12-08", codex: .max, cursor: .max, thirdParty: [agentID: .max])
        ]
        let options = WarReportOptions(
            period: .year(2026), includedBuiltInSources: [.codex, .cursor], includedThirdPartyIDs: [agentID]
        )
        let metrics = try XCTUnwrap(WarReportCalculator.compute(
            records: records, availableThirdParty: [GitHubCardThirdPartyAgent(id: agentID, displayName: "Fixture")],
            options: options, calendar: cal, now: now
        ))
        XCTAssertEqual(metrics.totalTokens, .max)
        XCTAssertEqual(metrics.busiestDay?.tokens, .max)
        XCTAssertEqual(metrics.chartSeries.last?.tokens, .max)
        XCTAssertEqual(metrics.rhythm.peakWeekdayLabel, "周二")
        XCTAssertEqual(metrics.agentShares.map(\.tokens), [.max, .max, .max])
        for share in metrics.agentShares {
            XCTAssertEqual(share.ratio, 1.0 / 3, accuracy: 0.000_001)
        }
    }

    func testWarReportShareOnlyModeStripsCostAndCurrencySymbols() throws {
        let cal = shanghaiCalendar
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        let records = [
            GitHubCardDailyRecord(date: "2026-12-15", codex: 5_000_000, estimatedCostUSD: 88.88)
        ]
        let opts = WarReportOptions(period: .year(2026), currency: .cny, amountMode: .shareOnly)
        let metrics = try XCTUnwrap(WarReportCalculator.compute(
            records: records,
            ledgerActualCostUSD: Decimal(string: "200.00"),
            settings: AppSettings(usdRate: 7.2),
            options: opts,
            calendar: cal,
            now: now
        ))
        XCTAssertNil(metrics.cost)
        XCTAssertNil(metrics.formattedCost)
        XCTAssertNil(metrics.exchangeRateNote)
        for tag in metrics.allFactTags {
            XCTAssertFalse(tag.text.contains("¥"))
            XCTAssertFalse(tag.text.contains("$"))
            XCTAssertFalse(tag.text.contains("€"))
        }
    }

    func testWarReportDecimalCurrencyConversionHasExactPrecision() throws {
        let cal = shanghaiCalendar
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        let records = [
            GitHubCardDailyRecord(date: "2026-12-15", codex: 1_000_000)
        ]
        let opts = WarReportOptions(period: .month(year: 2026, month: 12), currency: .cny, amountMode: .showAmount)
        let metrics = try XCTUnwrap(WarReportCalculator.compute(
            records: records,
            ledgerActualCostUSD: Decimal(string: "100.10"),
            settings: AppSettings(usdRate: 7.25),
            options: opts,
            calendar: cal,
            now: now
        ))
        // 100.10 * 7.25 = 725.725 -> plain rounded to 725.73
        XCTAssertEqual(metrics.cost, Decimal(string: "725.73"))
        XCTAssertEqual(metrics.formattedCost, "¥725.73")
        XCTAssertEqual(metrics.costSourceLabel, "账本实付折算")
    }

    func testWarReportEmptyPeriodReturnsNil() {
        let cal = shanghaiCalendar
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        let records = [GitHubCardDailyRecord(date: "2025-06-01", codex: 1_000_000)]
        let opts = WarReportOptions(period: .year(2026))
        XCTAssertNil(WarReportCalculator.compute(records: records, options: opts, calendar: cal, now: now))
    }

    func testWarReportTitleAndSignatureSanitizationStripsNewlinesAndClampsLength() throws {
        let cal = shanghaiCalendar
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        let records = [GitHubCardDailyRecord(date: "2026-12-15", codex: 1_000_000)]
        let opts = WarReportOptions(
            period: .year(2026),
            customTitle: "  一二三四五六七八九十\n一二三四五六七八九十一二三四五六七八九十  ",
            signature: "第一行\n第二行超长署名测试一二三四五六七八九十一二三四五六七八九十"
        )
        let metrics = try XCTUnwrap(WarReportCalculator.compute(records: records, options: opts, calendar: cal, now: now))
        XCTAssertFalse(metrics.resolvedTitle.contains("\n"))
        XCTAssertLessThanOrEqual(metrics.resolvedTitle.count, WarReportOptions.maxTitleLength)
        let sig = try XCTUnwrap(metrics.resolvedSignature)
        XCTAssertFalse(sig.contains("\n"))
        XCTAssertLessThanOrEqual(sig.count, WarReportOptions.maxSignatureLength)
    }
}
