#if os(iOS)
import SwiftUI
import TokenfieldCore
import UIKit

struct MobileQuotaView: View {
    enum SectionMode: String, CaseIterable, Identifiable {
        case quota = "额度速览"
        case apiBudget = "API 预算"
        case heatmap = "热力复盘"
        var id: String { rawValue }
    }

    @Environment(AppStore.self) private var store
    @Environment(FolderSyncService.self) private var sync
    @Environment(NotificationService.self) private var notifications
    @Environment(\.openURL) private var openURL
    @AppStorage("mobile-usage-reminders") private var remindersEnabled = false
    @AppStorage("features.pro-workspace.enabled.v1") private var proWorkspaceEnabled = true
    @AppStorage("features.api-budget.enabled.v1") private var apiBudgetEnabled = true
    @AppStorage("features.team-studio.enabled.v1") private var teamStudioEnabled = false
    @AppStorage("api-budget.monthly-limit-cny.v1") private var monthlyLimitCNY: Double = 300
    @AppStorage("api-budget.manual-entries.v1") private var entriesJSON: String = "[]"

    @State private var selectedSection: SectionMode = .quota
    @State private var showingPromptSheet = false
    @State private var showingQuickAddAPI = false
    @State private var draftProvider = "DeepSeek API"
    @State private var draftAmount = ""
    @State private var renderedShareImage: UIImage?

    let onShowSettings: () -> Void

    private var availableSections: [SectionMode] {
        var list: [SectionMode] = [.quota]
        if apiBudgetEnabled { list.append(.apiBudget) }
        if proWorkspaceEnabled { list.append(.heatmap) }
        return list
    }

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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if availableSections.count > 1 {
                    CohesiveSegmentedBar(items: availableSections.map { .init($0, $0.rawValue) },
                                         selection: $selectedSection, expandsHorizontally: true, label: "额度模块")
                    .accessibilityIdentifier("mobile-usage.section-picker")
                }

                TimelineView(.periodic(from: .now, by: 30)) { context in
                    switch effectiveSection {
                    case .quota:
                        quotaOverviewSection(now: context.date)
                    case .apiBudget:
                        mobileAPIBudgetSection(now: context.date)
                    case .heatmap:
                        mobileHeatmapAndShareSection(now: context.date)
                    }
                }
                .switchingPane(effectiveSection)
            }
            .frame(maxWidth: 660)
            .padding(.horizontal, NativeLayoutMetrics.pageInset)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await refresh() }
        .background { AppBackdrop() }
        .accessibilityIdentifier("mobile-usage")
        .localizedNavigationTitle("额度与效率")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await refresh() } } label: {
                    if sync.isSyncing { ProgressView() }
                    else { Label("刷新额度", systemImage: "arrow.clockwise") }
                }
                .disabled(sync.folderName == nil || sync.isSyncing)
                .accessibilityLabel(sync.isSyncing ? "正在刷新额度" : "刷新额度")
                .accessibilityIdentifier("mobile-usage.refresh")
            }
        }
        .task { await refresh() }
        .onChange(of: remindersEnabled) { _, enabled in
            Task { await notifications.refreshMobileUsage(sync.sharedUsage, enabled: enabled, requestPermission: enabled) }
        }
        .sheet(isPresented: $showingPromptSheet) {
            AISubscriptionPromptSheet()
        }
    }

    private var effectiveSection: SectionMode {
        availableSections.contains(selectedSection) ? selectedSection : .quota
    }

    private func refresh() async { await sync.sync(store: store) }

    // MARK: - Section 1: Quota Overview

    @ViewBuilder
    private func quotaOverviewSection(now: Date) -> some View {
        if sync.folderName == nil {
            NativeCard {
                VStack(alignment: .leading, spacing: 10) {
                    Label("尚未连接 Mac 同步文件夹", systemImage: "folder")
                        .font(.headline)
                    Text(verbatim: AppLocalization.isEnglish()
                         ? "Choose the same iCloud Drive folder on both devices to sync usage and reset times."
                         : "两端选择同一个 iCloud 云盘文件夹，即可同步用量和重置时间。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("前往设置连接", action: onShowSettings)
                        .buttonStyle(.borderedProminent)
                }
            }
            antigravitySchedule(now: now)
        } else {
            dashboard(now: now)
        }
    }

    private func dashboard(now: Date) -> some View {
        let usage = sync.sharedUsage
        return VStack(alignment: .leading, spacing: 14) {
            MobileQuotaSummary(usage: usage, now: now, lastSync: sync.lastSynced)
            if let gateway = usage.gateway {
                VStack(alignment: .leading, spacing: 12) {
                    WorkspaceBudgetReadout(gateway: gateway, now: now)
                    MobileGatewayBalances(gateway: gateway)
                }
                .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 10)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
            }
            reminders
            antigravitySchedule(now: now)

            mobileInsightsCard(codexQuota: .init(syncedUsage: usage, now: now), now: now)

            if teamStudioEnabled, let team = usage.team {
                mobileTeamSummaryCard(team: team)
            }
        }
    }

    // MARK: - Section 2: Mobile API Budget Center (2.9.2 Mac-Synced + Local)

    private func mobileAPIBudgetSection(now: Date) -> some View {
        let localSnapshot = APIBudgetEngine.analyze(
            accounts: store.accounts,
            manualEntries: manualEntries,
            monthlyLimitCNY: monthlyLimitCNY,
            settings: store.settings,
            now: now
        )
        let synced = sync.sharedUsage.budget
        let useSynced = synced != nil && (synced!.monthSpendCNY > 0 || (synced!.directBalanceTotalCNY ?? 0) > 0)
        let displayLimit = useSynced ? synced!.monthlyLimitCNY : localSnapshot.monthlyLimitCNY
        let displaySpend = useSynced ? synced!.monthSpendCNY : localSnapshot.monthSpendCNY
        let displayBurn = useSynced ? synced!.dailyBurnRateCNY : localSnapshot.dailyBurnRateCNY
        let displayProjected = useSynced ? synced!.projectedMonthEndCNY : localSnapshot.projectedMonthEndCNY
        let displayDirectBalance = useSynced ? synced!.directBalanceTotalCNY : localSnapshot.totalDirectBalanceCNY
        let utilization = min(max(displaySpend / max(displayLimit, 1), 0), 9.99)
        let tint: Color = {
            if displaySpend >= displayLimit { return BrandPalette.critical }
            if utilization >= 0.8 || displayProjected >= displayLimit { return BrandPalette.warning }
            return BrandPalette.signal
        }()
        let providerRows: [(id: String, name: String, spend: Double, balance: Double?)] = useSynced
            ? synced!.providers.map { ($0.id, $0.name, $0.monthSpendCNY, $0.remainingBalanceCNY) }
            : localSnapshot.providers.map { ($0.id, $0.name, $0.monthSpendCNY, $0.remainingBalanceCNY) }

        return VStack(alignment: .leading, spacing: 14) {
            NativeCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text("本月 API 按量累计").font(.caption).foregroundStyle(.secondary)
                                if useSynced {
                                    CraftStatusDotLabel(text: "已同步 Mac", color: BrandPalette.accent, pulsing: sync.isSyncing)
                                }
                            }
                            Text(NativeFormat.displayMoney(cny: displaySpend, settings: store.settings))
                                .font(.title.bold().monospacedDigit())
                        }
                        Spacer()
                        ZStack {
                            ContinuumRingGauge(progress: min(max(utilization, 0), 1), tint: tint, size: 58, lineWidth: 6)
                            Text("\(Int((utilization * 100).rounded()))%")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(tint)
                        }
                    }

                    CraftMetricStrip(items: [
                        CraftMetricItem("日均燃尽", value: "\(NativeFormat.displayMoney(cny: displayBurn, settings: store.settings))/天"),
                        CraftMetricItem(
                            "月底预测",
                            value: NativeFormat.displayMoney(cny: displayProjected, settings: store.settings),
                            tone: displayProjected >= displayLimit ? BrandPalette.warning : .primary
                        ),
                    ])

                    if let directBal = displayDirectBalance {
                        HStack {
                            Label("直连 API 实时余额合计", systemImage: "bolt.shield.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(NativeFormat.displayMoney(cny: directBal, settings: store.settings))
                                .font(.subheadline.bold().monospacedDigit())
                                .foregroundStyle(BrandPalette.signal)
                        }
                        .padding(10)
                        .background(BrandPalette.signal.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Divider()

                    HStack {
                        Text("本机月软预算红线 (¥)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        TextField("300", value: $monthlyLimitCNY, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 84)
                            .textFieldStyle(.roundedBorder)
                    }

                    Button {
                        withAnimation { showingQuickAddAPI.toggle() }
                    } label: {
                        Label(showingQuickAddAPI ? "收起记账" : "记一笔 API 花费", systemImage: showingQuickAddAPI ? "xmark" : "plus.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            if showingQuickAddAPI {
                NativeCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("快捷记入本月 API 预算").font(.subheadline.weight(.semibold))
                        TextField("服务商（如 DeepSeek / OpenRouter）", text: $draftProvider)
                            .textFieldStyle(.roundedBorder)
                        TextField("金额（人民币 ¥）", text: $draftAmount)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.roundedBorder)
                        Button("保存记录") {
                            guard let val = Double(draftAmount.trimmingCharacters(in: .whitespaces)), val.isFinite, val > 0 else { return }
                            var list = manualEntries
                            list.insert(APIBudgetManualEntry(providerName: draftProvider, amountCNY: val, recordedAt: Date()), at: 0)
                            saveManualEntries(Array(list.prefix(80)))
                            draftAmount = ""
                            showingQuickAddAPI = false
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            if !providerRows.isEmpty {
                NativeCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("各平台 API 消耗与余额").font(.subheadline.weight(.bold))
                        ForEach(providerRows, id: \.id) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).font(.caption.weight(.semibold))
                                    if let bal = item.balance {
                                        Text("剩余余额 \(NativeFormat.displayMoney(cny: bal, settings: store.settings))")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(BrandPalette.signal)
                                    }
                                }
                                Spacer()
                                Text(NativeFormat.displayMoney(cny: item.spend, settings: store.settings))
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(BrandPalette.accent)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Section 3: Mobile 12-Week Heatmap (Mac-Synced + Local) + PNG Share Card

    private func mobileHeatmapAndShareSection(now: Date) -> some View {
        let localHeatmap = QuotaHeatmapEngine.build(observations: [], usages: store.usage, weeks: 12, now: now)
        let syncedHeatmap = sync.sharedUsage.heatmap
        let useSynced = syncedHeatmap != nil && !(syncedHeatmap!.levels.isEmpty)
        let activeDays = useSynced ? syncedHeatmap!.activeDaysCount : localHeatmap.activeDaysCount
        let streakDays = useSynced ? syncedHeatmap!.currentStreakDays : localHeatmap.currentStreakDays
        let peakHour = useSynced ? syncedHeatmap!.peakHourLabel : localHeatmap.peakHourLabel
        let displayLevels = useSynced ? syncedHeatmap!.levels : localHeatmap.cells.map(\.level)
        let roi = SubscriptionROIAuditEngine.audit(accounts: store.accounts, usages: store.usage, settings: store.settings, now: now)
        let shareUIImage = renderMobileDigestUIImage(activeDays: activeDays, streakDays: streakDays, roi: roi, now: now)

        return VStack(alignment: .leading, spacing: 14) {
            NativeCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        HStack(spacing: 6) {
                            Text("近 12 周用量热力图").font(.subheadline.weight(.bold))
                            if useSynced {
                                Text("Mac 同步")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(BrandPalette.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(BrandPalette.accent.opacity(0.14), in: Capsule())
                            }
                        }
                        Spacer()
                        Text("活跃 \(activeDays) 天 · 连续 \(streakDays) 天")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    let columns = Array(repeating: GridItem(.flexible(minimum: 10), spacing: 3), count: 12)
                    LazyVGrid(columns: columns, spacing: 3) {
                        ForEach(Array(displayLevels.enumerated()), id: \.offset) { _, level in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(mobileHeatColor(level))
                                .frame(height: 12)
                        }
                    }

                    if let peak = peakHour {
                        Text("高频时段：\(peak)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            NativeCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("高清脱敏复盘图片").font(.subheadline.weight(.bold))
                    Text("导出不含聊天正文与账号详情的复盘摘要卡片，可直接保存到相册或分享。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let img = shareUIImage {
                        let swiftUIImage = Image(uiImage: img)
                        ShareLink(
                            item: swiftUIImage,
                            preview: SharePreview("Fill 复盘摘要", image: swiftUIImage)
                        ) {
                            Label("导出 / 分享复盘图片", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }

    private func mobileHeatColor(_ level: Int) -> Color {
        switch level {
        case 1: return BrandPalette.accent.opacity(0.24)
        case 2: return BrandPalette.accent.opacity(0.46)
        case 3: return BrandPalette.accent.opacity(0.72)
        case 4...: return BrandPalette.accent
        default: return Color.primary.opacity(0.08)
        }
    }

    @MainActor
    private func renderMobileDigestUIImage(activeDays: Int, streakDays: Int, roi: SubscriptionROIAuditReport, now: Date) -> UIImage? {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let card = VStack(alignment: .leading, spacing: 14) {
            Text("Fill AI 用量复盘")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color(red: 0.10, green: 0.14, blue: 0.22))
            Text("日期：\(fmt.string(from: now)) · 仅含脱敏汇总指标")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("月度估算支出").font(.caption2).foregroundStyle(.secondary)
                    Text(Finance.formatMoney(roi.totalMonthlySpend, currency: roi.displayCurrency))
                        .font(.headline.bold().monospacedDigit())
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 4) {
                    Text("近 12 周活跃").font(.caption2).foregroundStyle(.secondary)
                    Text("\(activeDays) 天 · 连用 \(streakDays) 天").font(.headline.bold().monospacedDigit())
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
            }
            Text("盏 · Fill")
                .font(.caption2.monospaced())
                .foregroundStyle(BrandPalette.accent)
        }
        .padding(20)
        .frame(width: 380, alignment: .leading)
        .background(Color(red: 0.94, green: 0.96, blue: 0.99))

        let renderer = ImageRenderer(content: card)
        renderer.scale = 3.0
        return renderer.uiImage
    }

    private func mobileMiniMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.bold().monospacedDigit())
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func antigravitySchedule(now: Date) -> some View {
        let accounts = store.accounts.filter {
            $0.provider == "gemini"
                || $0.name.localizedCaseInsensitiveContains("antigravity")
                || $0.name.localizedCaseInsensitiveContains("gemini")
        }
        let hourly = accounts.first { $0.resetKind == .hours }.flatMap { Schedule.nextReset($0, now: now) }
        let weekly = accounts.first { $0.weeklyResetAnchor != nil || $0.resetKind == .weekly }
            .flatMap { Schedule.nextWeeklyReset($0, now: now) }
        let english = AppLocalization.isEnglish()
        let hasPlan = hourly != nil || weekly != nil
        return Button {
            showingPromptSheet = true
        } label: {
            HStack(spacing: 12) {
                ToolMark(id: "antigravity", size: 34)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Antigravity").font(.headline)
                    if let hourly {
                        let time = WorkspaceUsageLabel.time(hourly, now: now)
                        Text(verbatim: english ? "Short window · \(time)" : "短周期预计 \(time) 重置")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let weekly {
                        let time = WorkspaceUsageLabel.time(weekly, now: now)
                        Text(verbatim: english ? "Week · \(time)" : "周额度预计 \(time) 重置")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !hasPlan {
                        Text(verbatim: english ? "Set a reset schedule" : "设置短周期和周额度的重置时间")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.medium)).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mobile-usage.reset-plan")
    }

    private func mobileTeamSummaryCard(team: SharedUsageSummary.TeamSummary) -> some View {
        NativeCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("团队 / 工作室月度摘要").font(.subheadline.weight(.bold))
                    Spacer()
                    Text("\(team.memberCount)人 · \(team.seatCount)席")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("团队月度总支出").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(NativeFormat.displayMoney(cny: team.totalMonthlyCNY, settings: store.settings))
                        .font(.subheadline.bold().monospacedDigit())
                }

                if let top = team.topProjectName {
                    HStack {
                        Text("最高投入项目").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(top).font(.caption.weight(.semibold))
                    }
                }

                if team.idleSeatCount > 0 {
                    HStack {
                        Text("疑似闲置 \(team.idleSeatCount) 席 · 回收年省")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Text(NativeFormat.displayMoney(cny: team.potentialYearlySavingCNY, settings: store.settings))
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private func mobileInsightsCard(codexQuota: CodexWorkspaceQuota, now: Date) -> some View {
        let timeline = AvailabilityTimelineEngine.build(
            codexQuota: codexQuota,
            codexConnected: sync.sharedUsage.codex != nil || sync.sharedUsage.codexWeekly != nil,
            antigravityConnected: true,
            claudeCodeConnected: false,
            accounts: store.accounts,
            now: now
        )
        let roi = SubscriptionROIAuditEngine.audit(
            accounts: store.accounts,
            usages: store.usage,
            settings: store.settings,
            now: now
        )

        return NativeCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("随身摘要").font(.subheadline.weight(.bold))
                }

                if let rec = timeline.recommendedTool {
                    HStack {
                        Label("推荐主力：\(rec.name)", systemImage: rec.symbol)
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(rec.level.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BrandPalette.accent)
                    }
                }

                Divider()

                HStack {
                    Text("月度订阅支出").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(Finance.formatMoney(roi.totalMonthlySpend, currency: roi.displayCurrency))
                        .font(.caption.weight(.bold).monospacedDigit())
                }

                if roi.underusedCount > 0 {
                    HStack {
                        Text("疑似吃灰 \(roi.underusedCount) 项 · 年可省")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Text(Finance.formatMoney(roi.potentialYearlySavings, currency: roi.displayCurrency))
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private var reminders: some View {
        NativeCard {
            Toggle(isOn: $remindersEnabled) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("额度恢复可用提醒").font(.subheadline.weight(.semibold))
                    Text("仅在受限窗口全部重置、额度真正恢复可用时通知你。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("mobile-usage.reminders")
            if remindersEnabled && notifications.authorization == .denied {
                Button("打开系统通知设置") { PlatformSettings.openNotifications(using: openURL) }
            }
            if let issue = notifications.mobileUsageReminderIssue {
                Label(issue, systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// The gateway's CNY charges and USD wallet readings are two independent observations.
/// Only the supplied monthly charges count toward this budget. Never add a balance or re-sum days.
private struct MobileGatewayBalances: View {
    let gateway: SharedUsageSummary.Gateway
    private var english: Bool { AppLocalization.isEnglish() }

    var body: some View {
        ForEach(["deepseek", "claude"], id: \.self) { group in
            if let reading = gateway.accounts?[group] {
                let amount = reading.wallet ? reading.balance : reading.remaining
                if let amount, amount.isFinite {
                    LabeledContent {
                        Text(verbatim: "\(WorkspaceUsageLabel.money(amount)) USD")
                            .monospacedDigit().foregroundStyle(.primary)
                    } label: {
                        HStack(spacing: 8) {
                            ToolMark(id: group, size: 20)
                            let name = group == "deepseek" ? "DeepSeek" : "Claude"
                            let type = reading.wallet ? (english ? "balance" : "余额") : (english ? "remaining" : "剩余")
                            Text(verbatim: "\(name) \(type)")
                        }
                    }
                    .font(.subheadline)
                }
            }
        }
        Divider()
        NavigationLink {
            MobileGatewayReview(gateway: gateway)
        } label: {
            HStack {
                Text(english ? "Spending details" : "扣费复盘")
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("mobile-usage.spending")
    }
}

private struct MobileGatewayReview: View {
    let gateway: SharedUsageSummary.Gateway
    private var english: Bool { AppLocalization.isEnglish() }

    var body: some View {
        List {
            Section {
                provider("deepseek", "DeepSeek", amount: gateway.deepSeek)
                provider("claude", "Claude", amount: gateway.claude)
            } header: {
                Text(verbatim: gateway.month)
            } footer: {
                Text(verbatim: WorkspaceUsageLabel.observation(gateway.observedAt, now: Date()))
            }
            Section {
                if let days = gateway.recordedDays, !days.isEmpty {
                    ForEach(days.reversed()) { day in
                        let deepSeek = WorkspaceUsageLabel.money(day.deepSeek)
                        let claude = WorkspaceUsageLabel.money(day.claude)
                        VStack(alignment: .leading, spacing: 6) {
                            LabeledContent(day.date) {
                                Text(verbatim: "¥\(WorkspaceUsageLabel.money(day.deepSeek + day.claude))")
                                    .fontWeight(.medium).foregroundStyle(.primary)
                            }
                            Text(verbatim: "DeepSeek ¥\(deepSeek)   ·   Claude ¥\(claude)")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .monospacedDigit()
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    Text(english ? "No daily charges reported." : "尚未同步有效的每日明细。")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(english ? "Daily charges" : "每日明细").textCase(nil)
            }
        }
        .navigationTitle(english ? "Spending details" : "扣费复盘")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func provider(_ id: String, _ name: String, amount: Double) -> some View {
        LabeledContent {
            Text(verbatim: "¥\(WorkspaceUsageLabel.money(amount))")
                .monospacedDigit().foregroundStyle(.primary)
        } label: {
            HStack {
                ToolMark(id: id, size: 26)
                Text(verbatim: name)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("spending.\(id)")
    }
}
#endif
