import XCTest
@testable import TokenfieldCore

final class TeamCostLedgerEngineTests: XCTestCase {
    func testTeamCostLedgerAggregatesProjectsAndDetectsIdleSeats() {
        let settings = AppSettings(usdRate: 7.2, jpyRate: 0.048, displayCurrency: .cny, remindHours: 1)
        let seats = [
            TeamMemberSeat(memberName: "Alice", role: "全栈", projectName: "CoreApp", toolName: "Cursor Business", monthlyCostOriginal: 40, currency: .usd, apiSpendMonthlyCNY: 100, activeDaysLast30: 25, daysSinceLastActive: 0),
            TeamMemberSeat(memberName: "Bob", role: "产品", projectName: "Growth", toolName: "Claude Team", monthlyCostOriginal: 30, currency: .usd, apiSpendMonthlyCNY: 0, activeDaysLast30: 0, daysSinceLastActive: 28),
            TeamMemberSeat(memberName: "Carol", role: "研发", projectName: "CoreApp", toolName: "JP Tool", monthlyCostOriginal: 2000, currency: .jpy, apiSpendMonthlyCNY: 50, activeDaysLast30: 12, daysSinceLastActive: 2)
        ]

        let report = TeamCostLedgerEngine.analyze(seats: seats, settings: settings, idleThresholdDays: 21)

        // Sub: 40*7.2 (288) + 30*7.2 (216) + 2000*0.048 (96) = 600 CNY
        XCTAssertEqual(report.totalSubscriptionCNY, 600.0, accuracy: 0.01)
        // API: 100 + 0 + 50 = 150 CNY
        XCTAssertEqual(report.totalAPISpendCNY, 150.0, accuracy: 0.01)
        XCTAssertEqual(report.totalMonthlyCNY, 750.0, accuracy: 0.01)
        XCTAssertEqual(report.memberCount, 3)
        XCTAssertEqual(report.costPerMemberCNY, 250.0, accuracy: 0.01)

        // Only Bob (>= 21 days idle with paid subscription) should be flagged
        XCTAssertEqual(report.idleSeats.count, 1)
        XCTAssertEqual(report.idleSeats[0].seat.memberName, "Bob")
        XCTAssertEqual(report.potentialMonthlySavingCNY, 216.0, accuracy: 0.01)
        XCTAssertEqual(report.potentialYearlySavingCNY, 2592.0, accuracy: 0.01)

        // CoreApp should be first project (288+100+96+50 = 534 vs Growth 216)
        XCTAssertEqual(report.projectAllocations.count, 2)
        XCTAssertEqual(report.projectAllocations[0].projectName, "CoreApp")
        XCTAssertEqual(report.projectAllocations[0].totalCNY, 534.0, accuracy: 0.01)
    }

    func testReimbursementCSVExportHandlesUTF8BOMAndEscaping() {
        let settings = AppSettings(usdRate: 7.2, jpyRate: 0.048, displayCurrency: .cny, remindHours: 1)
        let seats = [
            TeamMemberSeat(memberName: "张三, \"Lead\"", role: "架构", projectName: "Core, App", toolName: "Cursor", monthlyCostOriginal: 20, currency: .usd, apiSpendMonthlyCNY: 30, activeDaysLast30: 20, daysSinceLastActive: 1)
        ]
        let report = TeamCostLedgerEngine.analyze(seats: seats, settings: settings)
        let csv = TeamCostLedgerEngine.exportReimbursementCSV(seats: seats, report: report, settings: settings, monthLabel: "2026-11")

        XCTAssertTrue(csv.hasPrefix("\u{FEFF}月份,成员,角色,归属项目"))
        XCTAssertTrue(csv.contains("\"张三, \"\"Lead\"\"\""))
        XCTAssertTrue(csv.contains("\"Core, App\""))
        XCTAssertTrue(csv.contains("合计（1人 / 1席位）"))
    }

    func testSanitizedMarkdownSummaryAndSampleStudioDataset() throws {
        let settings = AppSettings(usdRate: 7.2, jpyRate: 0.048, displayCurrency: .cny, remindHours: 1)
        let sample = TeamCostLedgerEngine.sampleStudioSeats()
        XCTAssertGreaterThanOrEqual(sample.count, 5)

        let data = try JSONEncoder().encode(sample)
        let decoded = try JSONDecoder().decode([TeamMemberSeat].self, from: data)
        XCTAssertEqual(decoded, sample)

        let report = TeamCostLedgerEngine.analyze(seats: decoded, settings: settings, idleThresholdDays: 21)
        XCTAssertGreaterThanOrEqual(report.idleSeats.count, 2)

        let md = TeamCostLedgerEngine.exportSanitizedSummaryMarkdown(report: report, monthLabel: "2026-11")
        XCTAssertTrue(md.contains("Fill Team 月度 AI 成本与席位复盘"))
        XCTAssertTrue(md.contains("建议回收的闲置席位"))
    }

    func testCSVImportRoundTripAndPersonalLedgerImport() throws {
        let settings = AppSettings(usdRate: 7.2, jpyRate: 0.048, displayCurrency: .cny, remindHours: 1)
        let original = TeamCostLedgerEngine.sampleStudioSeats()
        let report = TeamCostLedgerEngine.analyze(seats: original, settings: settings)
        let csv = TeamCostLedgerEngine.exportReimbursementCSV(seats: original, report: report, settings: settings, monthLabel: "2026-11")

        let reimported = TeamCostLedgerEngine.importSeatsFromCSV(csv)
        XCTAssertEqual(reimported.count, original.count)
        XCTAssertEqual(reimported[0].memberName, "林晨")
        XCTAssertEqual(reimported[0].monthlyCostOriginal, 40, accuracy: 0.01)
        XCTAssertEqual(reimported[0].apiSpendMonthlyCNY, 165, accuracy: 0.01)
        XCTAssertEqual(reimported.last?.daysSinceLastActive, 34)

        let compactCSV = """
        成员,角色,归属项目,AI 工具,订阅原币月费,原币种,本月 API 按量(¥),近30天活跃天数,距上次活跃(天)
        "王明, 后端",架构师,支付中台,Cursor Business,40,USD,95,22,0
        """
        let compact = TeamCostLedgerEngine.importSeatsFromCSV(compactCSV)
        XCTAssertEqual(compact.count, 1)
        XCTAssertEqual(compact[0].memberName, "王明, 后端")
        XCTAssertEqual(compact[0].apiSpendMonthlyCNY, 95, accuracy: 0.01)

        let personalAcc = Account(id: 1, name: "ChatGPT Plus", provider: "openai", billing: .subscription, monthlyCost: 20, currency: .usd)
        let personalSeats = TeamCostLedgerEngine.seatsFromPersonalLedger(
            memberName: "我",
            accounts: [personalAcc],
            apiMonthSpendCNY: 88
        )
        XCTAssertEqual(personalSeats.count, 2)
        XCTAssertEqual(personalSeats[0].toolName, "ChatGPT Plus")
        XCTAssertEqual(personalSeats[1].apiSpendMonthlyCNY, 88, accuracy: 0.01)

        let teamDigest = SharedUsageSummary.TeamSummary(
            memberCount: report.memberCount,
            seatCount: report.seatCount,
            totalMonthlyCNY: report.totalMonthlyCNY,
            monthlyBudgetCNY: 2000,
            idleSeatCount: report.idleSeats.count,
            potentialYearlySavingCNY: report.potentialYearlySavingCNY,
            topProjectName: report.projectAllocations.first?.projectName,
            observedAt: Date(timeIntervalSince1970: 1_795_850_000)
        )
        let summary = SharedUsageSummary(team: teamDigest)
        let decodedSummary = try JSONDecoder().decode(SharedUsageSummary.self, from: JSONEncoder().encode(summary))
        XCTAssertEqual(decodedSummary.team, teamDigest)
    }
}
