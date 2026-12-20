#if os(macOS)
import SwiftUI
import TokenfieldCore

/// Mode 5 (2.9.2): API Pay-As-You-Go Budget Center.
/// Tracks direct read-only API balances (Keychain), org billing, daily burn rate, month-end projection,
/// soft budget cap, quick manual spend logs, and Push Sentinel low-balance/cap alerts.
struct APIBudgetCenterView: View {
    @Environment(AppStore.self) private var store
    @Environment(CodexQuotaHistoryStore.self) private var quotaHistory
    @Environment(DirectAPIBalanceStore.self) private var directBalances
    @Environment(RemoteSentinelStore.self) private var remoteSentinel
    @Environment(FolderSyncService.self) private var folderSync
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var organizations = OrganizationUsageStore()

    @AppStorage("api-budget.monthly-limit-cny.v1") private var monthlyLimitCNY: Double = 300
    @AppStorage("api-budget.low-balance-threshold-cny.v1") private var lowBalanceThresholdCNY: Double = 20
    @AppStorage("api-budget.manual-entries.v1") private var entriesJSON: String = "[]"

    @State private var draftProvider = "DeepSeek API"
    @State private var draftAmount = ""
    @State private var draftNote = ""
    @State private var showingQuickAdd = false
    @State private var feedbackText: String?

    @State private var editingKeyProvider: DirectBalanceProvider?
    @State private var draftAPIKey = ""

    private var manualEntries: [APIBudgetManualEntry] {
        guard let data = entriesJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([APIBudgetManualEntry].self, from: data) else {
            return []
        }
        return decoded
    }

    private func saveManualEntries(_ list: [APIBudgetManualEntry]) {
        if let data = try? JSONEncoder().encode(list), let str = String(data: data, encoding: .utf8) {
            entriesJSON = str
        }
    }

    private var orgSpendMapCNY: [String: Double] {
        var map: [String: Double] = [:]
        for (provider, usage) in organizations.values {
            var totalCNY = 0.0
            for (code, amount) in usage.costs {
                let doubleVal = NSDecimalNumber(decimal: amount).doubleValue
                guard doubleVal.isFinite, doubleVal > 0 else { continue }
                let currency = Currency(rawValue: code.uppercased()) ?? .usd
                totalCNY += Finance.cny(doubleVal, currency: currency, rate: store.settings.usdRate, jpyRate: store.settings.jpyRate)
            }
            if totalCNY > 0 {
                map["\(provider.title) (组织)"] = totalCNY
            }
        }
        return map
    }

    private func currentSnapshot(now: Date = Date()) -> APIBudgetSnapshot {
        APIBudgetEngine.analyze(
            accounts: store.accounts,
            manualEntries: manualEntries,
            orgSpendByProviderCNY: orgSpendMapCNY,
            directBalances: directBalances.allReadingsSorted,
            monthlyLimitCNY: monthlyLimitCNY,
            settings: store.settings,
            now: now
        )
    }

    var body: some View {
        let now = Date()
        let snapshot = currentSnapshot(now: now)
        let trendReport = APISpendAnomalyEngine.analyze(
            manualEntries: manualEntries,
            balanceDeltas: directBalances.balanceDeltas,
            monthlyLimitCNY: monthlyLimitCNY,
            windowDays: 14,
            now: now
        )

        ContinuumPageShell(
            eyebrow: "API · BUDGET GUARD",
            title: "API 按量预算中心",
            subtitle: "直连读取主流 API 实时余额，追踪每日燃尽率与月底红线预警"
        ) {
            if !directBalances.configuredProviders.isEmpty {
                Button {
                    Task { await refreshDirectBalancesAndNotify() }
                } label: {
                    Label(directBalances.isRefreshingAny ? "刷新中…" : "刷新直连余额", systemImage: "arrow.clockwise")
                }
                .buttonStyle(ContinuumGlassButtonStyle())
                .disabled(directBalances.isRefreshingAny)
            }

            Button {
                withAnimation(TokenfieldMotion.interactive(reduceMotion: reduceMotion)) {
                    showingQuickAdd.toggle()
                }
            } label: {
                Label(showingQuickAdd ? "收起记账" : "记一笔 API 花费", systemImage: showingQuickAdd ? "xmark" : "plus")
            }
            .buttonStyle(ContinuumGlassButtonStyle(prominent: !showingQuickAdd))

            NavigationLink(value: MacDetailRoute.aiServicesUsage) {
                Label("组织账单", systemImage: "chart.bar.xaxis")
            }
            .buttonStyle(ContinuumGlassButtonStyle())
        } content: { width in
            let wide = width >= 720
            VStack(alignment: .leading, spacing: 18) {
                budgetHeroCard(snapshot)

                if showingQuickAdd {
                    quickLogCard
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                spendTrendCard(trendReport)

                ActivityHeatmapCard(
                    observations: quotaHistory.observations,
                    usages: store.usage,
                    now: now,
                    showHourlyDistribution: true,
                    title: "近 12 周消耗热力图"
                )
                .continuumEntrance(index: 2)

                directBalanceConnectionsCard(wide: wide)

                AdaptiveColumns(wide: wide) {
                    providerBreakdownCard(snapshot)
                } trailing: {
                    recentLogsCard
                }
            }
        }
        .task {
            await organizations.loadSaved()
            await refreshDirectBalancesAndNotify()
        }
    }

    private func refreshDirectBalancesAndNotify() async {
        await directBalances.refreshAllConfigured(settings: store.settings)
        syncAndEvaluateAlerts()
    }

    private func syncAndEvaluateAlerts() {
        let now = Date()
        let snapshot = currentSnapshot(now: now)
        let summary = SharedUsageSummary.BudgetSummary(
            monthlyLimitCNY: snapshot.monthlyLimitCNY,
            monthSpendCNY: snapshot.monthSpendCNY,
            todaySpendCNY: snapshot.todaySpendCNY,
            dailyBurnRateCNY: snapshot.dailyBurnRateCNY,
            projectedMonthEndCNY: snapshot.projectedMonthEndCNY,
            directBalanceTotalCNY: snapshot.totalDirectBalanceCNY,
            providers: snapshot.providers.map {
                .init(name: $0.name, monthSpendCNY: $0.monthSpendCNY, remainingBalanceCNY: $0.remainingBalanceCNY)
            },
            observedAt: now
        )
        folderSync.publishInsights(budget: summary, heatmap: nil)
        WidgetSnapshotBridge.write(budget: summary, heatmap: folderSync.sharedUsage.heatmap)

        let alerts = directBalances.evaluateAlerts(
            snapshot: snapshot,
            lowBalanceThresholdCNY: lowBalanceThresholdCNY,
            settings: store.settings,
            now: now
        )
        for alert in alerts {
            remoteSentinel.sendBudgetAlert(id: alert.id, title: alert.title, body: alert.body)
        }

        let trend = APISpendAnomalyEngine.analyze(
            manualEntries: manualEntries,
            balanceDeltas: directBalances.balanceDeltas,
            monthlyLimitCNY: monthlyLimitCNY,
            windowDays: 14,
            now: now
        )
        if let spike = trend.spikeAlert, directBalances.shouldSendSpikeAlert(dayKey: spike.dayKey, now: now) {
            remoteSentinel.sendBudgetAlert(id: "spike-\(spike.dayKey)", title: spike.title, body: spike.body)
        }
    }

    private func spendTrendCard(_ report: APISpendTrendReport) -> some View {
        let maxSpend = max(report.days.map(\.totalCNY).max() ?? 0, 1)
        let hasData = report.windowTotalCNY > 0
        return ContinuumCard(padding: 20, cornerRadius: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("近 14 天每日消耗与异常检测")
                            .font(.headline)
                        Text("自动汇总手记 API 支出与直连余额日消耗，飙升超 7 日均值 2× 自动预警")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 14) {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("7 日日均")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(NativeFormat.displayMoney(cny: report.sevenDayBaselineAvgCNY, settings: store.settings))
                                .font(.caption.weight(.semibold).monospacedDigit())
                        }
                        if let peak = report.peakDay {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("单日峰值")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(NativeFormat.displayMoney(cny: peak.totalCNY, settings: store.settings))
                                    .font(.caption.weight(.semibold).monospacedDigit())
                            }
                        }
                    }
                }

                if let spike = report.spikeAlert {
                    HStack(alignment: .top, spacing: 10) {
                        Circle()
                            .fill(BrandPalette.warning)
                            .frame(width: 7, height: 7)
                            .padding(.top, 5)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(spike.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BrandPalette.warning)
                            Text(spike.body)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(BrandPalette.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if hasData {
                    HStack(alignment: .bottom, spacing: 8) {
                        ForEach(report.days) { point in
                            let ratio = point.totalCNY / maxSpend
                            let barHeight: CGFloat = point.totalCNY > 0 ? max(8, CGFloat(ratio) * 76) : 3
                            let isSpikeToday = point.isToday && report.spikeAlert != nil
                            let barColor: Color = isSpikeToday
                                ? BrandPalette.warning
                                : (point.isToday ? BrandPalette.accent : Color.primary.opacity(point.totalCNY > 0 ? 0.28 : 0.08))
                            VStack(spacing: 6) {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(barColor)
                                    .frame(height: barHeight)
                                Text(shortDayLabel(point.date, isToday: point.isToday))
                                    .font(.system(size: 10, weight: point.isToday ? .semibold : .regular))
                                    .monospacedDigit()
                                    .foregroundStyle(point.isToday ? .primary : .secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .help("\(point.dayKey)：\(NativeFormat.displayMoney(cny: point.totalCNY, settings: store.settings))")
                        }
                    }
                    .frame(height: 98)
                    .padding(.top, 4)
                } else {
                    Text("暂无近 14 天消费明细；连接上方 API 余额直连或点击「记一笔 API 花费」后将自动绘制每日燃尽趋势。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
            }
        }
    }

    private func shortDayLabel(_ date: Date, isToday: Bool) -> String {
        if isToday { return "今" }
        return String(Calendar.current.component(.day, from: date))
    }

    private func statusTint(_ status: APIBudgetStatus) -> Color {
        switch status {
        case .healthy: return BrandPalette.signal
        case .caution: return BrandPalette.warning
        case .exceeded: return BrandPalette.critical
        }
    }

    private func budgetHeroCard(_ s: APIBudgetSnapshot) -> some View {
        let tint = statusTint(s.status)
        let clampedProgress = min(max(s.utilizationRatio, 0), 1)
        return ContinuumCard(padding: 20, cornerRadius: 20) {
            HStack(alignment: .center, spacing: 20) {
                ZStack {
                    ContinuumRingGauge(
                        progress: clampedProgress,
                        tint: tint,
                        size: 74,
                        lineWidth: 7
                    )
                    Text("\(Int((s.utilizationRatio * 100).rounded()))%")
                        .font(.system(size: 16, weight: .bold, design: .default))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text("本月按量累计")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        CraftStatusDotLabel(text: s.status.label, color: tint)
                    }
                    Text(NativeFormat.displayMoney(cny: s.monthSpendCNY, settings: store.settings))
                        .font(.system(size: 32, weight: .bold, design: .default))
                        .monospacedDigit()
                    Text("自动汇聚 Keychain 直连余额、组织账单、按量账户与快捷记账")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 6) {
                    Text("月软预算红线")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Text("¥")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField("300", value: $monthlyLimitCNY, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 84)
                            .onSubmit { syncAndEvaluateAlerts() }
                    }
                    if let days = s.daysUntilLimit {
                        Text(days == 0 ? "已触及本月红线" : "按当前速率约 \(days) 天触线")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(days <= 5 ? BrandPalette.warning : .secondary)
                    }
                }
            }

            Divider()

            CraftMetricStrip(items: [
                CraftMetricItem("今日已消耗", value: NativeFormat.displayMoney(cny: s.todaySpendCNY, settings: store.settings)),
                CraftMetricItem("日均燃尽率", value: "\(NativeFormat.displayMoney(cny: s.dailyBurnRateCNY, settings: store.settings))/天"),
                CraftMetricItem(
                    "月底预测花费",
                    value: NativeFormat.displayMoney(cny: s.projectedMonthEndCNY, settings: store.settings),
                    tone: s.projectedMonthEndCNY > s.monthlyLimitCNY ? BrandPalette.warning : .primary
                ),
                s.totalDirectBalanceCNY.map { total in
                    CraftMetricItem(
                        "直连余额合计",
                        value: NativeFormat.displayMoney(cny: total, settings: store.settings),
                        tone: total <= lowBalanceThresholdCNY ? BrandPalette.warning : .primary
                    )
                } ?? CraftMetricItem(
                    s.remainingBudgetCNY >= 0 ? "本月剩余预算" : "已超出预算",
                    value: NativeFormat.displayMoney(cny: abs(s.remainingBudgetCNY), settings: store.settings),
                    tone: s.remainingBudgetCNY >= 0 ? .primary : BrandPalette.critical
                )
            ])
        }
    }

    private func directBalanceConnectionsCard(wide: Bool) -> some View {
        ContinuumCard(padding: 20, cornerRadius: 20) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("API 余额只读直连")
                        .font(.headline)
                    Text("直接请求官方只读接口，API Key 仅保存在本机 macOS 钥匙串。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Text("低余额预警 ≤ ¥")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("20", value: $lowBalanceThresholdCNY, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 60)
                }
            }

            Divider()

            VStack(spacing: 0) {
                ForEach(Array(DirectBalanceProvider.allCases.enumerated()), id: \.element.id) { index, provider in
                    if index > 0 {
                        Divider().padding(.vertical, 10)
                    }
                    directProviderRow(provider)
                }
            }

            Divider()

            HStack(spacing: 6) {
                Circle()
                    .fill(remoteSentinel.config.enabled ? BrandPalette.signal : Color.secondary.opacity(0.4))
                    .frame(width: 6, height: 6)
                Text(remoteSentinel.config.enabled
                     ? "已联动手机推送哨兵：余额 ≤ ¥\(Int(max(0, lowBalanceThresholdCNY).rounded())) 或超出月软预算时自动推送（12h 冷却）"
                     : "如需低余额自动推送到手机，可在「效率与体检 → 手机哨兵」开启 Webhook")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func directProviderRow(_ provider: DirectBalanceProvider) -> some View {
        let reading = directBalances.readings[provider]
        let isConfigured = directBalances.configuredProviders.contains(provider)
        let isRefreshing = directBalances.refreshingProviders.contains(provider)
        let isEditing = editingKeyProvider == provider
        let errorText = directBalances.errors[provider]

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(provider.title)
                            .font(.subheadline.weight(.semibold))
                        if isRefreshing {
                            ProgressView().controlSize(.mini)
                        } else if isConfigured {
                            CraftStatusDotLabel(text: "已直连", color: BrandPalette.signal)
                        }
                    }
                    if let reading {
                        let cny = reading.balanceInCNY(settings: store.settings)
                        let sub = reading.currency != .cny
                            ? "≈ \(NativeFormat.displayMoney(cny: cny, settings: store.settings)) · 更新于 \(reading.checkedAt.formatted(date: .omitted, time: .shortened))"
                            : "更新于 \(reading.checkedAt.formatted(date: .omitted, time: .shortened))"
                        Text(AppLocalization.localize(sub))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("未连接 · 支持只读查询账户可用余额")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 12)

                if let reading {
                    let isLow = reading.balanceInCNY(settings: store.settings) <= lowBalanceThresholdCNY
                    Text(Finance.formatMoney(reading.balanceAmount, currency: reading.currency))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isLow ? BrandPalette.warning : .primary)
                }

                if !isEditing {
                    if isConfigured {
                        Button("刷新") {
                            Task {
                                await directBalances.refresh(provider: provider)
                                syncAndEvaluateAlerts()
                            }
                        }
                        .buttonStyle(ContinuumGlassButtonStyle())
                        .controlSize(.small)
                        .disabled(isRefreshing)

                        Button("解绑") {
                            directBalances.disconnect(provider: provider)
                            syncAndEvaluateAlerts()
                        }
                        .buttonStyle(WorkspacePressStyle())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    } else {
                        Button("获取 Key ↗") {
                            openURL(provider.consoleURL)
                        }
                        .buttonStyle(WorkspacePressStyle())
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        Button("连接") {
                            draftAPIKey = ""
                            editingKeyProvider = provider
                        }
                        .buttonStyle(ContinuumGlassButtonStyle())
                        .controlSize(.small)
                    }
                }
            }

            if isEditing {
                HStack(spacing: 8) {
                    SecureField("粘贴 \(provider.shortName) 只读 API Key（\(provider.keyHint)）", text: $draftAPIKey)
                        .textFieldStyle(.roundedBorder)
                    Button("验证并保存") {
                        let keyToSave = draftAPIKey
                        Task {
                            let ok = await directBalances.connect(provider: provider, apiKey: keyToSave)
                            if ok {
                                draftAPIKey = ""
                                editingKeyProvider = nil
                                syncAndEvaluateAlerts()
                            }
                        }
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                    .controlSize(.small)
                    .disabled(isRefreshing || draftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("取消") {
                        editingKeyProvider = nil
                        draftAPIKey = ""
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .controlSize(.small)
                }
            }

            if let errorText {
                Text(errorText)
                    .font(.caption2)
                    .foregroundStyle(BrandPalette.critical)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var quickLogCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            Text("快速记录一笔 API 按量消耗")
                .font(.headline)
            HStack(spacing: 10) {
                TextField("服务商（如 DeepSeek / OpenRouter）", text: $draftProvider)
                    .textFieldStyle(.roundedBorder)
                TextField("金额（人民币 ¥）", text: $draftAmount)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                TextField("备注（选填）", text: $draftNote)
                    .textFieldStyle(.roundedBorder)
                Button("记入本月") {
                    guard let value = Double(draftAmount.trimmingCharacters(in: .whitespaces)), value.isFinite, value > 0 else {
                        feedbackText = "请输入大于 0 的金额。"
                        return
                    }
                    var list = manualEntries
                    list.insert(
                        APIBudgetManualEntry(
                            providerName: draftProvider.trimmingCharacters(in: .whitespacesAndNewlines),
                            amountCNY: value,
                            recordedAt: Date(),
                            note: draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
                        ),
                        at: 0
                    )
                    saveManualEntries(Array(list.prefix(80)))
                    draftAmount = ""
                    draftNote = ""
                    feedbackText = "已记入本月 API 预算。"
                    showingQuickAdd = false
                    syncAndEvaluateAlerts()
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
            }
            if let feedbackText {
                Text(feedbackText).font(.caption).foregroundStyle(BrandPalette.accent)
            }
        }
    }

    private func providerBreakdownCard(_ s: APIBudgetSnapshot) -> some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            Text("各平台 API 消耗占比")
                .font(.headline)
            if s.providers.isEmpty {
                Text("暂无按量 API 花费记录。点击上方「连接只读 Key」或「记一笔 API 花费」，即可自动统计消耗与余额。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 12) {
                    ForEach(s.providers) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(item.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(NativeFormat.displayMoney(cny: item.monthSpendCNY, settings: store.settings))
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(BrandPalette.accent)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(BrandPalette.accent)
                                        .frame(width: max(8, geo.size.width * min(max(item.shareRatio, 0), 1)))
                                }
                            }
                            .frame(height: 6)
                            HStack {
                                Text("占比 \(Int((item.shareRatio * 100).rounded()))%")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if let bal = item.remainingBalanceCNY {
                                    Text("账户余额 \(NativeFormat.displayMoney(cny: bal, settings: store.settings))")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(BrandPalette.signal)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var recentLogsCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            HStack {
                Text("近期快捷记账")
                    .font(.headline)
                Spacer()
                if !manualEntries.isEmpty {
                    Text("共 \(manualEntries.count) 条")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if manualEntries.isEmpty {
                Text("还没有快捷记账记录。适合临时跑脚本、Batch API 或第三方网关扣费的随手登记。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 8) {
                    ForEach(manualEntries.prefix(8)) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.providerName).font(.subheadline.weight(.medium))
                                Text(entry.note.isEmpty ? entry.recordedAt.formatted(date: .abbreviated, time: .shortened) : "\(entry.note) · \(entry.recordedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(NativeFormat.displayMoney(cny: entry.amountCNY, settings: store.settings))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                            Button {
                                saveManualEntries(manualEntries.filter { $0.id != entry.id })
                                syncAndEvaluateAlerts()
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(WorkspacePressStyle())
                            .help("删除此记录")
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
    }
}
#endif
