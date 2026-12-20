#if os(macOS)
import AppKit
import SwiftUI
import TokenfieldCore
import UniformTypeIdentifiers

/// Mode 7 (Fill 3.0 Beta): Team & Studio AI Cost Allocation, Budget Guard,
/// Idle Seat Reclamation, Batch CSV / Personal Ledger Import, and @2x PNG Executive Report Export.
/// Stored strictly locally in `Application Support/Tokenfield/team-seats-v1.json` with zero source code or chat uploads.
struct TeamStudioDashboardView: View {
    @Environment(AppStore.self) private var store
    @Environment(DirectAPIBalanceStore.self) private var directBalances
    @Environment(RemoteSentinelStore.self) private var remoteSentinel
    @Environment(FolderSyncService.self) private var folderSync
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("team-studio.idle-threshold-days.v1") private var idleThresholdDays: Int = 21
    @AppStorage("team-studio.monthly-budget-cny.v1") private var teamMonthlyBudgetCNY: Double = 2000
    @AppStorage("api-budget.manual-entries.v1") private var apiEntriesJSON: String = "[]"

    @State private var seats: [TeamMemberSeat] = []
    @State private var showingAddSeat = false
    @State private var feedbackText: String?

    @State private var draftMember = ""
    @State private var draftRole = "全栈研发"
    @State private var draftProject = "核心产品"
    @State private var draftTool = "Cursor Business"
    @State private var draftSubCost = "40"
    @State private var draftCurrency: Currency = .usd
    @State private var draftAPISpend = "0"
    @State private var draftActiveDays = "18"
    @State private var draftDaysSinceActive = "1"

    static var storageURL: URL {
        URL.applicationSupportDirectory
            .appendingPathComponent("Tokenfield", isDirectory: true)
            .appendingPathComponent("team-seats-v1.json")
    }

    private var currentMonthLabel: String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM"
        return fmt.string(from: Date())
    }

    var body: some View {
        let report = TeamCostLedgerEngine.analyze(
            seats: seats,
            settings: store.settings,
            idleThresholdDays: idleThresholdDays
        )

        ContinuumPageShell(
            eyebrow: "TEAM · STUDIO 3.0",
            title: "团队与工作室成本看板",
            subtitle: "按成员与项目分摊 AI 成本、回收闲置付费席位并导出合规报销账单"
        ) {
            Menu {
                Button { importPersonalLedgerIntoTeam() } label: {
                    Label("导入本机个人订阅与 API", systemImage: "person.crop.circle.badge.plus")
                }
                Button { importTeamCSV() } label: {
                    Label("批量导入 CSV 席位表", systemImage: "square.and.arrow.down")
                }
                Button { importTeamJSON() } label: {
                    Label("导入团队 JSON 清单", systemImage: "doc.badge.arrow.up")
                }
                Divider()
                Button { exportPNGReportCard(report: report) } label: {
                    Label("导出 @2x 高清 PNG 汇报卡", systemImage: "photo")
                }
                .disabled(seats.isEmpty)
                Button { exportCSV(report: report) } label: {
                    Label("导出财务报销 CSV", systemImage: "tablecells")
                }
                .disabled(seats.isEmpty)
                Button { copyMarkdownSummary(report: report) } label: {
                    Label("复制脱敏月报 Markdown", systemImage: "doc.on.doc")
                }
                .disabled(seats.isEmpty)
                Button { exportTeamJSON() } label: {
                    Label("导出团队 JSON 清单", systemImage: "square.and.arrow.up")
                }
                .disabled(seats.isEmpty)
            } label: {
                Label("导入与导出", systemImage: "ellipsis.circle")
            }
            .buttonStyle(ContinuumGlassButtonStyle())

            Button {
                withAnimation(TokenfieldMotion.interactive(reduceMotion: reduceMotion)) {
                    showingAddSeat.toggle()
                }
            } label: {
                Label(showingAddSeat ? "收起表单" : "新增席位", systemImage: showingAddSeat ? "xmark" : "plus")
            }
            .buttonStyle(ContinuumGlassButtonStyle(prominent: !showingAddSeat))
        } content: { width in
            let wide = width >= 720
            VStack(alignment: .leading, spacing: 18) {
                if let feedbackText {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(BrandPalette.signal)
                        Text(feedbackText)
                            .font(.caption.weight(.medium))
                        Spacer()
                        Button("关闭") { self.feedbackText = nil }
                            .buttonStyle(.plain)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .continuumGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                heroSummaryCard(report)

                if showingAddSeat {
                    addSeatCard
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if seats.isEmpty {
                    emptyStarterCard
                } else {
                    AdaptiveColumns(wide: wide) {
                        projectAllocationCard(report)
                    } trailing: {
                        idleSeatReclamationCard(report)
                    }

                    seatRosterCard(report)
                }

                Text("所有团队席位数据仅存于本机，不包含任何源码与对话正文；通过右上角「导入与导出」可随时交换 CSV / JSON 或生成周会汇报图。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            loadSeats()
            publishTeamDigest()
        }
    }

    private func heroSummaryCard(_ r: TeamCostReport) -> some View {
        let safeBudget = max(teamMonthlyBudgetCNY, 1)
        let ratio = min(max(r.totalMonthlyCNY / safeBudget, 0), 9.99)
        let ringTint: Color = ratio >= 1.0 ? BrandPalette.critical : (ratio >= 0.8 ? BrandPalette.warning : BrandPalette.signal)

        return ContinuumCard(padding: 20, cornerRadius: 20) {
            HStack(alignment: .center, spacing: 20) {
                ZStack {
                    ContinuumRingGauge(
                        progress: min(ratio, 1.0),
                        tint: ringTint,
                        size: 74,
                        lineWidth: 7
                    )
                    Text("\(Int((ratio * 100).rounded()))%")
                        .font(.system(size: 15, weight: .bold, design: .default))
                        .monospacedDigit()
                        .foregroundStyle(ringTint)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text("\(currentMonthLabel) 团队总支出")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        CraftStatusDotLabel(
                            text: ratio >= 1.0 ? "已超预算" : (ratio >= 0.8 ? "接近预算红线" : "预算健康"),
                            color: ringTint
                        )
                    }
                    Text(NativeFormat.displayMoney(cny: r.totalMonthlyCNY, settings: store.settings))
                        .font(.system(size: 32, weight: .bold, design: .default))
                        .monospacedDigit()
                    Text("固定订阅 \(NativeFormat.displayMoney(cny: r.totalSubscriptionCNY, settings: store.settings)) · 按量 API \(NativeFormat.displayMoney(cny: r.totalAPISpendCNY, settings: store.settings))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 6) {
                    Text("月度预算红线")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Text("¥").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        TextField("2000", value: $teamMonthlyBudgetCNY, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 88)
                            .onSubmit {
                                publishTeamDigest()
                                evaluateTeamSentinelAlert(report: r)
                            }
                    }
                }
            }

            Divider()

            CraftMetricStrip(items: [
                CraftMetricItem("团队成员", value: "\(r.memberCount) 人"),
                CraftMetricItem("付费席位", value: "\(r.seatCount) 个"),
                CraftMetricItem("人均月成本", value: NativeFormat.displayMoney(cny: r.costPerMemberCNY, settings: store.settings)),
                CraftMetricItem(
                    r.idleSeats.isEmpty ? "归属项目" : "闲置可年省",
                    value: r.idleSeats.isEmpty ? "\(r.projectAllocations.count) 个" : NativeFormat.displayMoney(cny: r.potentialYearlySavingCNY, settings: store.settings),
                    tone: r.idleSeats.isEmpty ? .primary : BrandPalette.warning
                )
            ])
        }
    }

    private var emptyStarterCard: some View {
        ContinuumCard(padding: 22, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text("快速初始化你的团队 / 工作室看板")
                    .font(.headline)
                Text("适用于 5–30 人研发团队或独立工作室：可直接一键引入你本机的 AI 订阅与 API 账单、批量导入 Excel/飞书 CSV 席位表，或先载入 6 席位示例体验。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button {
                        importPersonalLedgerIntoTeam()
                    } label: {
                        Label("一键导入本机个人订阅与 API", systemImage: "person.crop.circle.badge.plus")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))

                    Button {
                        seats = TeamCostLedgerEngine.sampleStudioSeats()
                        saveAndSync()
                        feedbackText = "已载入 6 个工作室示例席位（含 2 个闲置席位演示），可直接体验项目分摊、PNG 汇报卡与导出 CSV。"
                    } label: {
                        Label("载入 6 席位示例工作室", systemImage: "sparkles")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())

                    Button {
                        importTeamCSV()
                    } label: {
                        Label("批量导入 CSV", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                }
            }
        }
    }

    private var addSeatCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            Text("新增团队 AI 席位 / 成员分摊")
                .font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    TextField("成员姓名（如 林晨）", text: $draftMember).textFieldStyle(.roundedBorder)
                    TextField("角色（如 后端研发）", text: $draftRole).textFieldStyle(.roundedBorder)
                    TextField("归属项目（如 核心客户端）", text: $draftProject).textFieldStyle(.roundedBorder)
                    TextField("AI 工具（如 Cursor Business）", text: $draftTool).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    HStack(spacing: 6) {
                        Picker("", selection: $draftCurrency) {
                            ForEach(Currency.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 72)
                        TextField("订阅月费", text: $draftSubCost).textFieldStyle(.roundedBorder)
                    }
                    TextField("本月 API 按量 (¥)", text: $draftAPISpend).textFieldStyle(.roundedBorder)
                    TextField("近30天活跃天数", text: $draftActiveDays).textFieldStyle(.roundedBorder)
                    TextField("距上次活跃天数", text: $draftDaysSinceActive).textFieldStyle(.roundedBorder)
                }
            }
            HStack {
                Button("保存到团队看板") {
                    let name = draftMember.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else {
                        feedbackText = "请填写成员姓名。"
                        return
                    }
                    let seat = TeamMemberSeat(
                        memberName: name,
                        role: draftRole,
                        projectName: draftProject,
                        toolName: draftTool,
                        monthlyCostOriginal: Double(draftSubCost) ?? 0,
                        currency: draftCurrency,
                        apiSpendMonthlyCNY: Double(draftAPISpend) ?? 0,
                        activeDaysLast30: Int(draftActiveDays) ?? 15,
                        daysSinceLastActive: Int(draftDaysSinceActive) ?? 0
                    )
                    seats.insert(seat, at: 0)
                    saveAndSync()
                    draftMember = ""
                    showingAddSeat = false
                    feedbackText = "已新增 \(seat.memberName) · \(seat.toolName)。"
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: true))

                Button("取消") { showingAddSeat = false }
                    .buttonStyle(ContinuumGlassButtonStyle())
            }
        }
    }

    private func projectAllocationCard(_ r: TeamCostReport) -> some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            Text("按项目成本分摊")
                .font(.headline)
            VStack(spacing: 12) {
                ForEach(r.projectAllocations) { project in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(project.projectName).font(.subheadline.weight(.semibold))
                            Text("\(project.memberCount) 人 · \(project.seatCount) 席")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(NativeFormat.displayMoney(cny: project.totalCNY, settings: store.settings))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(BrandPalette.accent)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(BrandPalette.accent)
                                    .frame(width: max(8, geo.size.width * min(max(project.shareRatio, 0), 1)))
                            }
                        }
                        .frame(height: 6)
                        HStack {
                            Text("占比 \(Int((project.shareRatio * 100).rounded()))%")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("订阅 \(NativeFormat.displayMoney(cny: project.subscriptionCNY, settings: store.settings)) · API \(NativeFormat.displayMoney(cny: project.apiSpendCNY, settings: store.settings))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func idleSeatReclamationCard(_ r: TeamCostReport) -> some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            HStack {
                Text("闲置付费席位回收提醒")
                    .font(.headline)
                Spacer()
                CohesiveSegmentedBar(items: [14, 21, 30].map { .init($0, "\($0) 天") },
                                     selection: $idleThresholdDays, expandsHorizontally: true, label: "阈值", compact: true)
                .frame(width: 170)
            }

            if r.idleSeats.isEmpty {
                Label("所有付费席位近 \(idleThresholdDays) 天内均保持活跃，暂无吃灰浪费。", systemImage: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(BrandPalette.signal)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(r.idleSeats.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Divider().padding(.vertical, 10)
                        }
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(item.seat.memberName).font(.subheadline.weight(.semibold))
                                    Text("· \(item.seat.toolName)").font(.caption).foregroundStyle(.secondary)
                                }
                                Text("\(item.seat.projectName) · 已 \(item.seat.daysSinceLastActive) 天未活跃 · 月费 \(NativeFormat.displayMoney(cny: item.monthlyWasteCNY, settings: store.settings))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(BrandPalette.warning)
                            }
                            Spacer()
                            Button("回收") {
                                seats.removeAll { $0.id == item.seat.id }
                                saveAndSync()
                                feedbackText = "已标记回收 \(item.seat.memberName) 的 \(item.seat.toolName) 席位。"
                            }
                            .buttonStyle(ContinuumGlassButtonStyle())
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    private func seatRosterCard(_ r: TeamCostReport) -> some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            HStack {
                Text("全部成员席位明细")
                    .font(.headline)
                Spacer()
                Text("共 \(seats.count) 条 · 仅存本机")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 8) {
                ForEach(seats) { seat in
                    let subCNY = seat.subscriptionCNY(settings: store.settings)
                    let isIdle = subCNY > 0 && seat.daysSinceLastActive >= r.idleThresholdDays
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(seat.memberName).font(.subheadline.weight(.semibold))
                                Text(seat.role).font(.caption2).foregroundStyle(.secondary)
                                Text("· \(seat.projectName)").font(.caption2).foregroundStyle(BrandPalette.accent)
                            }
                            Text("\(seat.toolName) · 近30天活跃 \(seat.activeDaysLast30) 天 · \(seat.daysSinceLastActive == 0 ? "今日活跃" : "\(seat.daysSinceLastActive) 天前活跃")")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(isIdle ? BrandPalette.warning : .secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(NativeFormat.displayMoney(cny: seat.totalMonthlyCNY(settings: store.settings), settings: store.settings))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                            if seat.apiSpendMonthlyCNY > 0 {
                                Text("含 API ¥\(String(format: "%.0f", seat.apiSpendMonthlyCNY))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button {
                            seats.removeAll { $0.id == seat.id }
                            saveAndSync()
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("删除席位")
                    }
                    .padding(.vertical, 4)
                    Divider()
                }
            }
        }
    }

    // MARK: - Persistence, Sync, Alert & Exports

    private func loadSeats() {
        #if DEBUG
        if Bundle.main.bundleIdentifier == "app.fill.quota.localrun",
           ProcessInfo.processInfo.environment["TOKENFIELD_SNAPSHOT_FILE"] != nil {
            seats = TeamCostLedgerEngine.sampleStudioSeats()
            return
        }
        #endif
        guard let data = try? Data(contentsOf: Self.storageURL),
              let decoded = try? JSONDecoder().decode([TeamMemberSeat].self, from: data) else {
            return
        }
        seats = decoded
    }

    private func saveAndSync() {
        do {
            let dir = Self.storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(seats)
            try data.write(to: Self.storageURL, options: .atomic)
        } catch {
            feedbackText = "保存团队席位失败：\(error.localizedDescription)"
        }
        publishTeamDigest()
        let report = TeamCostLedgerEngine.analyze(seats: seats, settings: store.settings, idleThresholdDays: idleThresholdDays)
        evaluateTeamSentinelAlert(report: report)
    }

    private func publishTeamDigest() {
        let report = TeamCostLedgerEngine.analyze(seats: seats, settings: store.settings, idleThresholdDays: idleThresholdDays)
        let digest = SharedUsageSummary.TeamSummary(
            memberCount: report.memberCount,
            seatCount: report.seatCount,
            totalMonthlyCNY: report.totalMonthlyCNY,
            monthlyBudgetCNY: teamMonthlyBudgetCNY,
            idleSeatCount: report.idleSeats.count,
            potentialYearlySavingCNY: report.potentialYearlySavingCNY,
            topProjectName: report.projectAllocations.first?.projectName,
            observedAt: Date()
        )
        folderSync.publishInsights(budget: nil, heatmap: nil, team: digest)
    }

    private func evaluateTeamSentinelAlert(report: TeamCostReport) {
        guard teamMonthlyBudgetCNY > 0, report.totalMonthlyCNY > teamMonthlyBudgetCNY else { return }
        remoteSentinel.sendBudgetAlert(
            id: "team-budget-overrun-\(currentMonthLabel)",
            title: "团队月度 AI 预算已超红线",
            body: "\(currentMonthLabel) 团队合计支出 ¥\(String(format: "%.2f", report.totalMonthlyCNY))，已超出设定的 ¥\(Int(teamMonthlyBudgetCNY.rounded())) 预算（含 \(report.idleSeats.count) 个疑似闲置席位）。"
        )
    }

    private func importPersonalLedgerIntoTeam() {
        let manualEntries: [APIBudgetManualEntry] = {
            guard let data = apiEntriesJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([APIBudgetManualEntry].self, from: data) else { return [] }
            return decoded
        }()
        let apiSnap = APIBudgetEngine.analyze(
            accounts: store.accounts,
            manualEntries: manualEntries,
            directBalances: directBalances.allReadingsSorted,
            monthlyLimitCNY: 300,
            settings: store.settings
        )
        let ownerName = store.settings.handle.trimmingCharacters(in: .whitespacesAndNewlines)
        let imported = TeamCostLedgerEngine.seatsFromPersonalLedger(
            memberName: ownerName.isEmpty ? "我（本机）" : ownerName,
            accounts: store.accounts,
            apiMonthSpendCNY: apiSnap.monthSpendCNY
        )
        guard !imported.isEmpty else {
            feedbackText = "本机账本暂无付费订阅或 API 消耗记录，可先手动新增或载入示例工作室。"
            return
        }
        seats.insert(contentsOf: imported, at: 0)
        saveAndSync()
        feedbackText = "已将本机 \(imported.count) 条个人订阅/API 记录导入团队看板。"
    }

    private func importTeamCSV() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let raw = try String(contentsOf: url, encoding: .utf8)
                let imported = TeamCostLedgerEngine.importSeatsFromCSV(raw)
                guard !imported.isEmpty else {
                    feedbackText = "CSV 中未解析到有效席位行，请确认列顺序（成员,角色,归属项目,AI 工具,订阅月费,原币种）。"
                    return
                }
                seats.insert(contentsOf: imported, at: 0)
                saveAndSync()
                feedbackText = "已从 CSV 批量导入 \(imported.count) 条团队席位记录。"
            } catch {
                feedbackText = "读取 CSV 失败：\(error.localizedDescription)"
            }
        }
    }

    private func exportCSV(report: TeamCostReport) {
        let csv = TeamCostLedgerEngine.exportReimbursementCSV(
            seats: seats,
            report: report,
            settings: store.settings,
            monthLabel: currentMonthLabel
        )
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Fill-团队AI报销账单-\(currentMonthLabel).csv"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try Data(csv.utf8).write(to: url, options: .atomic)
                feedbackText = "已导出合规报销 CSV（支持 Excel / Numbers / 飞书多维表格直开）。"
            } catch {
                feedbackText = "导出 CSV 失败：\(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func exportPNGReportCard(report: TeamCostReport) {
        let card = TeamExecutiveShareCard(
            monthLabel: currentMonthLabel,
            report: report,
            budgetCNY: teamMonthlyBudgetCNY,
            settings: store.settings
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            feedbackText = "生成汇报图片失败。"
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Fill-团队AI成本汇报-\(currentMonthLabel).png"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try png.write(to: url, options: .atomic)
                feedbackText = "已导出高清 @2x 团队月度脱敏汇报 PNG 卡片。"
            } catch {
                feedbackText = "保存汇报图片失败：\(error.localizedDescription)"
            }
        }
    }

    private func copyMarkdownSummary(report: TeamCostReport) {
        let md = TeamCostLedgerEngine.exportSanitizedSummaryMarkdown(report: report, monthLabel: currentMonthLabel)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        feedbackText = "已复制 \(currentMonthLabel) 脱敏月报 Markdown 到剪贴板。"
    }

    private func exportTeamJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Fill-Team-Seats-\(currentMonthLabel).json"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(seats).write(to: url, options: .atomic)
                feedbackText = "已导出团队脱敏 JSON 清单。"
            } catch {
                feedbackText = "导出 JSON 失败：\(error.localizedDescription)"
            }
        }
    }

    private func importTeamJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                let decoded = try JSONDecoder().decode([TeamMemberSeat].self, from: data)
                seats = decoded
                saveAndSync()
                feedbackText = "已导入 \(decoded.count) 条团队席位记录。"
            } catch {
                feedbackText = "导入失败：JSON 格式不匹配。"
            }
        }
    }
}

private struct TeamExecutiveShareCard: View {
    let monthLabel: String
    let report: TeamCostReport
    let budgetCNY: Double
    let settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("TOKENFIELD TEAM · \(monthLabel)")
                        .font(.system(size: 11, weight: .bold, design: .default))
                        .foregroundStyle(Color(red: 0.14, green: 0.41, blue: 0.73))
                    Text("团队 AI 算力成本与席位月报")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Color(red: 0.10, green: 0.14, blue: 0.22))
                }
                Spacer()
                Text("脱敏汇总 · 零源码")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red: 0.14, green: 0.41, blue: 0.73))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(red: 0.14, green: 0.41, blue: 0.73).opacity(0.12), in: Capsule())
            }

            HStack(spacing: 12) {
                cardStat(title: "团队月度总支出", value: NativeFormat.displayMoney(cny: report.totalMonthlyCNY, settings: settings), sub: "预算红线 ¥\(Int(budgetCNY.rounded()))")
                cardStat(title: "规模与人均", value: "\(report.memberCount) 人 · \(report.seatCount) 席", sub: "人均 \(NativeFormat.displayMoney(cny: report.costPerMemberCNY, settings: settings))/月")
                cardStat(
                    title: "闲置席位优化",
                    value: report.idleSeats.isEmpty ? "0 闲置" : "年省 \(NativeFormat.displayMoney(cny: report.potentialYearlySavingCNY, settings: settings))",
                    sub: report.idleSeats.isEmpty ? "全员高活跃" : "\(report.idleSeats.count) 席 ≥\(report.idleThresholdDays) 天未用"
                )
            }

            if !report.projectAllocations.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("项目成本分摊 TOP 4")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0.34, green: 0.40, blue: 0.50))
                    ForEach(report.projectAllocations.prefix(4)) { project in
                        HStack {
                            Text(project.projectName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color(red: 0.10, green: 0.14, blue: 0.22))
                            Spacer()
                            Text("\(Int((project.shareRatio * 100).rounded()))% · \(NativeFormat.displayMoney(cny: project.totalCNY, settings: settings))")
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(Color(red: 0.14, green: 0.41, blue: 0.73))
                        }
                    }
                }
                .padding(14)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            HStack {
                Text("盏 · Fill · 本地只读核算")
                    .font(.caption2.monospaced())
                    .foregroundStyle(Color(red: 0.40, green: 0.47, blue: 0.57))
                Spacer()
                Text("Fill")
                    .font(.caption2.monospaced())
                    .foregroundStyle(Color(red: 0.14, green: 0.41, blue: 0.73))
            }
        }
        .padding(26)
        .frame(width: 640, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color(red: 0.94, green: 0.96, blue: 0.99), Color(red: 0.89, green: 0.93, blue: 0.98)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    private func cardStat(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(AppLocalization.localize(title)).font(.caption2).foregroundStyle(Color(red: 0.38, green: 0.44, blue: 0.54))
            Text(AppLocalization.localize(value)).font(.headline.bold().monospacedDigit()).foregroundStyle(Color(red: 0.10, green: 0.14, blue: 0.22))
            Text(AppLocalization.localize(sub)).font(.caption2.monospacedDigit()).foregroundStyle(Color(red: 0.42, green: 0.49, blue: 0.59))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
#endif
