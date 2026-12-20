import Foundation

/// A single team / studio AI subscription or API seat entry (privacy-safe: stores zero code or chat content).
public struct TeamMemberSeat: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var memberName: String
    public var role: String
    public var projectName: String
    public var toolName: String
    public var monthlyCostOriginal: Double
    public var currency: Currency
    public var apiSpendMonthlyCNY: Double
    public var activeDaysLast30: Int
    public var daysSinceLastActive: Int

    public init(
        id: String = UUID().uuidString,
        memberName: String,
        role: String = "研发",
        projectName: String,
        toolName: String,
        monthlyCostOriginal: Double,
        currency: Currency = .usd,
        apiSpendMonthlyCNY: Double = 0,
        activeDaysLast30: Int = 18,
        daysSinceLastActive: Int = 1
    ) {
        self.id = id
        self.memberName = memberName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.role = role.trimmingCharacters(in: .whitespacesAndNewlines)
        self.projectName = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.toolName = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.monthlyCostOriginal = monthlyCostOriginal.isFinite && monthlyCostOriginal >= 0 ? monthlyCostOriginal : 0
        self.currency = currency
        self.apiSpendMonthlyCNY = apiSpendMonthlyCNY.isFinite && apiSpendMonthlyCNY >= 0 ? apiSpendMonthlyCNY : 0
        self.activeDaysLast30 = min(max(activeDaysLast30, 0), 30)
        self.daysSinceLastActive = max(daysSinceLastActive, 0)
    }

    public func subscriptionCNY(settings: AppSettings) -> Double {
        Finance.cny(monthlyCostOriginal, currency: currency, rate: settings.usdRate, jpyRate: settings.jpyRate)
    }

    public func totalMonthlyCNY(settings: AppSettings) -> Double {
        subscriptionCNY(settings: settings) + apiSpendMonthlyCNY
    }
}

public struct TeamProjectAllocation: Equatable, Identifiable, Sendable {
    public var id: String { projectName }
    public var projectName: String
    public var seatCount: Int
    public var memberCount: Int
    public var subscriptionCNY: Double
    public var apiSpendCNY: Double
    public var totalCNY: Double
    public var shareRatio: Double

    public init(
        projectName: String,
        seatCount: Int,
        memberCount: Int,
        subscriptionCNY: Double,
        apiSpendCNY: Double,
        totalCNY: Double,
        shareRatio: Double
    ) {
        self.projectName = projectName
        self.seatCount = seatCount
        self.memberCount = memberCount
        self.subscriptionCNY = subscriptionCNY
        self.apiSpendCNY = apiSpendCNY
        self.totalCNY = totalCNY
        self.shareRatio = shareRatio
    }
}

public struct TeamMemberTotal: Equatable, Identifiable, Sendable {
    public var id: String { memberName }
    public var memberName: String
    public var role: String
    public var seatCount: Int
    public var totalMonthlyCNY: Double
    public var idleSeatCount: Int

    public init(
        memberName: String,
        role: String,
        seatCount: Int,
        totalMonthlyCNY: Double,
        idleSeatCount: Int
    ) {
        self.memberName = memberName
        self.role = role
        self.seatCount = seatCount
        self.totalMonthlyCNY = totalMonthlyCNY
        self.idleSeatCount = idleSeatCount
    }
}

public struct TeamIdleSeatFinding: Equatable, Identifiable, Sendable {
    public var id: String { seat.id }
    public var seat: TeamMemberSeat
    public var monthlyWasteCNY: Double
    public var yearlySavingCNY: Double
    public var recommendation: String

    public init(seat: TeamMemberSeat, monthlyWasteCNY: Double, yearlySavingCNY: Double, recommendation: String) {
        self.seat = seat
        self.monthlyWasteCNY = monthlyWasteCNY
        self.yearlySavingCNY = yearlySavingCNY
        self.recommendation = recommendation
    }
}

public struct TeamCostReport: Equatable, Sendable {
    public var generatedAt: Date
    public var idleThresholdDays: Int
    public var memberCount: Int
    public var seatCount: Int
    public var totalSubscriptionCNY: Double
    public var totalAPISpendCNY: Double
    public var totalMonthlyCNY: Double
    public var costPerMemberCNY: Double
    public var idleSeats: [TeamIdleSeatFinding]
    public var potentialMonthlySavingCNY: Double
    public var potentialYearlySavingCNY: Double
    public var projectAllocations: [TeamProjectAllocation]
    public var memberTotals: [TeamMemberTotal]

    public init(
        generatedAt: Date,
        idleThresholdDays: Int,
        memberCount: Int,
        seatCount: Int,
        totalSubscriptionCNY: Double,
        totalAPISpendCNY: Double,
        totalMonthlyCNY: Double,
        costPerMemberCNY: Double,
        idleSeats: [TeamIdleSeatFinding],
        potentialMonthlySavingCNY: Double,
        potentialYearlySavingCNY: Double,
        projectAllocations: [TeamProjectAllocation],
        memberTotals: [TeamMemberTotal]
    ) {
        self.generatedAt = generatedAt
        self.idleThresholdDays = idleThresholdDays
        self.memberCount = memberCount
        self.seatCount = seatCount
        self.totalSubscriptionCNY = totalSubscriptionCNY
        self.totalAPISpendCNY = totalAPISpendCNY
        self.totalMonthlyCNY = totalMonthlyCNY
        self.costPerMemberCNY = costPerMemberCNY
        self.idleSeats = idleSeats
        self.potentialMonthlySavingCNY = potentialMonthlySavingCNY
        self.potentialYearlySavingCNY = potentialYearlySavingCNY
        self.projectAllocations = projectAllocations
        self.memberTotals = memberTotals
    }
}

/// Fill 3.0 Alpha — Team & Studio AI Cost Allocation, Idle Seat Reclamation, and Reimbursement Export Engine.
public enum TeamCostLedgerEngine {
    public static func analyze(
        seats: [TeamMemberSeat],
        settings: AppSettings,
        idleThresholdDays: Int = 21,
        now: Date = Date()
    ) -> TeamCostReport {
        let threshold = min(max(idleThresholdDays, 7), 90)
        var totalSub = 0.0
        var totalAPI = 0.0
        var idleFindings: [TeamIdleSeatFinding] = []

        struct ProjectAcc {
            var seats = 0
            var members = Set<String>()
            var sub = 0.0
            var api = 0.0
        }
        struct MemberAcc {
            var role = ""
            var seats = 0
            var total = 0.0
            var idle = 0
        }

        var byProject: [String: ProjectAcc] = [:]
        var byMember: [String: MemberAcc] = [:]

        for seat in seats {
            let memberKey = seat.memberName.isEmpty ? "未命名成员" : seat.memberName
            let projectKey = seat.projectName.isEmpty ? "公共研发" : seat.projectName
            let subCNY = seat.subscriptionCNY(settings: settings)
            let apiCNY = seat.apiSpendMonthlyCNY
            let seatTotal = subCNY + apiCNY

            totalSub += subCNY
            totalAPI += apiCNY

            var p = byProject[projectKey] ?? ProjectAcc()
            p.seats += 1
            p.members.insert(memberKey)
            p.sub += subCNY
            p.api += apiCNY
            byProject[projectKey] = p

            let isIdle = subCNY > 0 && seat.daysSinceLastActive >= threshold
            if isIdle {
                let rec = seat.daysSinceLastActive >= 30
                    ? "超过 30 天未活跃，建议立即回收固定席位，改用按量 API"
                    : "已连续 \(seat.daysSinceLastActive) 天未活跃，建议确认需求或降级席位"
                idleFindings.append(TeamIdleSeatFinding(
                    seat: seat,
                    monthlyWasteCNY: subCNY,
                    yearlySavingCNY: subCNY * 12,
                    recommendation: rec
                ))
            }

            var m = byMember[memberKey] ?? MemberAcc(role: seat.role.isEmpty ? "成员" : seat.role)
            if m.role.isEmpty && !seat.role.isEmpty { m.role = seat.role }
            m.seats += 1
            m.total += seatTotal
            if isIdle { m.idle += 1 }
            byMember[memberKey] = m
        }

        let totalMonthly = totalSub + totalAPI
        let memberCount = byMember.count
        let costPerMember = memberCount > 0 ? totalMonthly / Double(memberCount) : 0
        let monthlySaving = idleFindings.reduce(0) { $0 + $1.monthlyWasteCNY }

        let projects = byProject.map { name, acc in
            let total = acc.sub + acc.api
            return TeamProjectAllocation(
                projectName: name,
                seatCount: acc.seats,
                memberCount: acc.members.count,
                subscriptionCNY: acc.sub,
                apiSpendCNY: acc.api,
                totalCNY: total,
                shareRatio: totalMonthly > 0 ? total / totalMonthly : 0
            )
        }.sorted { lhs, rhs in
            if lhs.totalCNY != rhs.totalCNY { return lhs.totalCNY > rhs.totalCNY }
            return lhs.projectName < rhs.projectName
        }

        let members = byMember.map { name, acc in
            TeamMemberTotal(
                memberName: name,
                role: acc.role,
                seatCount: acc.seats,
                totalMonthlyCNY: acc.total,
                idleSeatCount: acc.idle
            )
        }.sorted { lhs, rhs in
            if lhs.totalMonthlyCNY != rhs.totalMonthlyCNY { return lhs.totalMonthlyCNY > rhs.totalMonthlyCNY }
            return lhs.memberName < rhs.memberName
        }

        idleFindings.sort { lhs, rhs in
            if lhs.monthlyWasteCNY != rhs.monthlyWasteCNY { return lhs.monthlyWasteCNY > rhs.monthlyWasteCNY }
            return lhs.seat.daysSinceLastActive > rhs.seat.daysSinceLastActive
        }

        return TeamCostReport(
            generatedAt: now,
            idleThresholdDays: threshold,
            memberCount: memberCount,
            seatCount: seats.count,
            totalSubscriptionCNY: totalSub,
            totalAPISpendCNY: totalAPI,
            totalMonthlyCNY: totalMonthly,
            costPerMemberCNY: costPerMember,
            idleSeats: idleFindings,
            potentialMonthlySavingCNY: monthlySaving,
            potentialYearlySavingCNY: monthlySaving * 12,
            projectAllocations: projects,
            memberTotals: members
        )
    }

    /// Exports an RFC-4180 CSV with UTF-8 BOM suitable for Excel / Numbers / Feishu Bitable reimbursement.
    public static func exportReimbursementCSV(
        seats: [TeamMemberSeat],
        report: TeamCostReport,
        settings: AppSettings,
        monthLabel: String
    ) -> String {
        func csvCell(_ raw: String) -> String {
            let needsQuotes = raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r")
            if !needsQuotes { return raw }
            return "\"\(raw.replacingOccurrences(of: "\"", with: "\"\""))\""
        }

        var lines: [String] = []
        lines.append("月份,成员,角色,归属项目,AI 工具,订阅原币月费,原币种,折合人民币订阅(¥),本月 API 按量(¥),月度合计(¥),近30天活跃天数,距上次活跃(天),席位状态")

        for seat in seats {
            let subCNY = seat.subscriptionCNY(settings: settings)
            let totalCNY = subCNY + seat.apiSpendMonthlyCNY
            let isIdle = subCNY > 0 && seat.daysSinceLastActive >= report.idleThresholdDays
            let status = isIdle ? "疑似闲置(建议回收)" : "正常活跃"
            let row = [
                monthLabel,
                seat.memberName.isEmpty ? "未命名成员" : seat.memberName,
                seat.role.isEmpty ? "研发" : seat.role,
                seat.projectName.isEmpty ? "公共研发" : seat.projectName,
                seat.toolName,
                String(format: "%.2f", seat.monthlyCostOriginal),
                seat.currency.rawValue,
                String(format: "%.2f", subCNY),
                String(format: "%.2f", seat.apiSpendMonthlyCNY),
                String(format: "%.2f", totalCNY),
                "\(seat.activeDaysLast30)",
                "\(seat.daysSinceLastActive)",
                status
            ].map(csvCell).joined(separator: ",")
            lines.append(row)
        }

        lines.append([
            monthLabel,
            "合计（\(report.memberCount)人 / \(report.seatCount)席位）",
            "",
            "",
            "",
            "",
            "CNY",
            String(format: "%.2f", report.totalSubscriptionCNY),
            String(format: "%.2f", report.totalAPISpendCNY),
            String(format: "%.2f", report.totalMonthlyCNY),
            "",
            "",
            "回收闲置年可省 ¥\(String(format: "%.0f", report.potentialYearlySavingCNY))"
        ].map(csvCell).joined(separator: ","))

        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    public static func exportSanitizedSummaryMarkdown(report: TeamCostReport, monthLabel: String) -> String {
        var lines: [String] = []
        lines.append("# Fill Team 月度 AI 成本与席位复盘（\(monthLabel)）")
        lines.append("")
        lines.append("> 已脱敏：仅含团队订阅与 API 聚合账单及活跃天数，不含任何源码、提示词或对话正文。")
        lines.append("")
        lines.append("## 费用总览")
        lines.append("- **团队总支出**：¥\(String(format: "%.2f", report.totalMonthlyCNY))（订阅 ¥\(String(format: "%.2f", report.totalSubscriptionCNY)) + API 按量 ¥\(String(format: "%.2f", report.totalAPISpendCNY))）")
        lines.append("- **规模与人均**：\(report.memberCount) 位成员 · \(report.seatCount) 个席位 · 人均 ¥\(String(format: "%.2f", report.costPerMemberCNY))/月")
        if !report.idleSeats.isEmpty {
            lines.append("- **闲置席位回收机会（≥\(report.idleThresholdDays) 天未活跃）**：\(report.idleSeats.count) 个席位，回收后预计月省 **¥\(String(format: "%.2f", report.potentialMonthlySavingCNY))**（年省 **¥\(String(format: "%.0f", report.potentialYearlySavingCNY))**）")
        }
        lines.append("")
        lines.append("## 按项目成本分摊")
        for p in report.projectAllocations {
            lines.append("- **\(p.projectName)**：¥\(String(format: "%.2f", p.totalCNY))（占比 \(Int((p.shareRatio * 100).rounded()))%，\(p.memberCount) 人 / \(p.seatCount) 席位）")
        }
        if !report.idleSeats.isEmpty {
            lines.append("")
            lines.append("## 建议回收的闲置席位")
            for item in report.idleSeats {
                lines.append("- \(item.seat.memberName) · `\(item.seat.toolName)`（\(item.seat.projectName)）：已 \(item.seat.daysSinceLastActive) 天未活跃，月费 ¥\(String(format: "%.2f", item.monthlyWasteCNY)) — \(item.recommendation)")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func sampleStudioSeats() -> [TeamMemberSeat] {
        return [
            TeamMemberSeat(memberName: "林晨", role: "全栈主程", projectName: "核心客户端", toolName: "Cursor Business", monthlyCostOriginal: 40, currency: .usd, apiSpendMonthlyCNY: 165, activeDaysLast30: 26, daysSinceLastActive: 0),
            TeamMemberSeat(memberName: "林晨", role: "全栈主程", projectName: "核心客户端", toolName: "ChatGPT Team (Codex)", monthlyCostOriginal: 30, currency: .usd, apiSpendMonthlyCNY: 0, activeDaysLast30: 24, daysSinceLastActive: 0),
            TeamMemberSeat(memberName: "苏晴", role: "前端 / 设计", projectName: "官网与增长", toolName: "Claude Team", monthlyCostOriginal: 30, currency: .usd, apiSpendMonthlyCNY: 88, activeDaysLast30: 19, daysSinceLastActive: 1),
            TeamMemberSeat(memberName: "周宇", role: "后端架构", projectName: "数据中台", toolName: "DeepSeek / OpenRouter API", monthlyCostOriginal: 0, currency: .cny, apiSpendMonthlyCNY: 310, activeDaysLast30: 22, daysSinceLastActive: 0),
            TeamMemberSeat(memberName: "陈默", role: "产品经理", projectName: "官网与增长", toolName: "Cursor Business", monthlyCostOriginal: 40, currency: .usd, apiSpendMonthlyCNY: 0, activeDaysLast30: 1, daysSinceLastActive: 27),
            TeamMemberSeat(memberName: "陆遥", role: "测试工程师", projectName: "核心客户端", toolName: "Claude Team", monthlyCostOriginal: 30, currency: .usd, apiSpendMonthlyCNY: 0, activeDaysLast30: 0, daysSinceLastActive: 34)
        ]
    }

    /// Converts the local user's personal ledger accounts + API spend into privacy-safe TeamMemberSeat entries.
    public static func seatsFromPersonalLedger(
        memberName: String,
        role: String = "负责人",
        projectName: String = "个人主力工作台",
        accounts: [Account],
        apiMonthSpendCNY: Double = 0
    ) -> [TeamMemberSeat] {
        let cleanMember = memberName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "我（本机）" : memberName
        var result: [TeamMemberSeat] = []
        for account in accounts {
            let cost = account.monthlyCost
            guard cost.isFinite, cost > 0 else { continue }
            let tool = account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? account.provider : account.name
            result.append(TeamMemberSeat(
                memberName: cleanMember,
                role: role,
                projectName: projectName,
                toolName: tool,
                monthlyCostOriginal: cost,
                currency: account.currency,
                apiSpendMonthlyCNY: 0,
                activeDaysLast30: 20,
                daysSinceLastActive: 0
            ))
        }
        if apiMonthSpendCNY.isFinite && apiMonthSpendCNY > 0 {
            result.append(TeamMemberSeat(
                memberName: cleanMember,
                role: role,
                projectName: projectName,
                toolName: "API 按量消耗汇总",
                monthlyCostOriginal: 0,
                currency: .cny,
                apiSpendMonthlyCNY: apiMonthSpendCNY,
                activeDaysLast30: 20,
                daysSinceLastActive: 0
            ))
        }
        return result
    }

    /// Parses an RFC-4180 CSV (with optional UTF-8 BOM) exported by Fill or Excel / Feishu into TeamMemberSeat rows.
    /// Supports both the 13-column Fill export format and compact 6-column format:
    /// `成员,角色,归属项目,AI 工具,订阅原币月费,原币种[,本月 API 按量(¥),近30天活跃天数,距上次活跃(天)]`.
    public static func importSeatsFromCSV(_ rawText: String) -> [TeamMemberSeat] {
        let cleaned = rawText.hasPrefix("\u{FEFF}") ? String(rawText.dropFirst()) : rawText
        let rows = parseCSVRows(cleaned)
        guard !rows.isEmpty else { return [] }

        var results: [TeamMemberSeat] = []
        var isTokenfieldExportFormat = false
        var startIndex = 0

        let firstRowJoined = rows[0].joined(separator: ",")
        if firstRowJoined.contains("成员") || firstRowJoined.lowercased().contains("member") {
            startIndex = 1
            if rows[0].first?.contains("月份") == true || rows[0].first?.lowercased() == "month" {
                isTokenfieldExportFormat = true
            }
        }

        for row in rows.dropFirst(startIndex) {
            let trimmed = row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard trimmed.count >= 5 else { continue }

            let member: String
            let role: String
            let project: String
            let tool: String
            let subCostStr: String
            let currencyStr: String
            let apiCostStr: String
            let activeDaysStr: String
            let idleDaysStr: String

            if isTokenfieldExportFormat && trimmed.count >= 12 {
                member = trimmed[1]
                role = trimmed[2]
                project = trimmed[3]
                tool = trimmed[4]
                subCostStr = trimmed[5]
                currencyStr = trimmed[6]
                apiCostStr = trimmed[8]
                activeDaysStr = trimmed[10]
                idleDaysStr = trimmed[11]
            } else {
                member = trimmed[0]
                role = trimmed[1]
                project = trimmed[2]
                tool = trimmed[3]
                subCostStr = trimmed[4]
                currencyStr = trimmed.count > 5 ? trimmed[5] : "USD"
                apiCostStr = trimmed.count > 6 ? trimmed[6] : "0"
                activeDaysStr = trimmed.count > 7 ? trimmed[7] : "18"
                idleDaysStr = trimmed.count > 8 ? trimmed[8] : "1"
            }

            if member.isEmpty || member.hasPrefix("合计") || tool.isEmpty { continue }
            let currency = Currency(rawValue: currencyStr.uppercased()) ?? .usd
            results.append(TeamMemberSeat(
                memberName: member,
                role: role.isEmpty ? "研发" : role,
                projectName: project.isEmpty ? "公共研发" : project,
                toolName: tool,
                monthlyCostOriginal: Double(subCostStr) ?? 0,
                currency: currency,
                apiSpendMonthlyCNY: Double(apiCostStr) ?? 0,
                activeDaysLast30: Int(activeDaysStr) ?? 18,
                daysSinceLastActive: Int(idleDaysStr) ?? 0
            ))
        }
        return results
    }

    private static func parseCSVRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    currentField.append(c)
                }
            } else {
                if c == "\"" {
                    inQuotes = true
                } else if c == "," {
                    currentRow.append(currentField)
                    currentField = ""
                } else if c == "\r\n" || c == "\n" || c == "\r" {
                    currentRow.append(currentField)
                    if !currentRow.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                        rows.append(currentRow)
                    }
                    currentRow = []
                    currentField = ""
                } else {
                    currentField.append(c)
                }
            }
            i += 1
        }
        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            if !currentRow.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                rows.append(currentRow)
            }
        }
        return rows
    }
}
