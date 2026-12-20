#if os(macOS)
import AppKit
import SwiftUI
import TokenfieldCore
import UniformTypeIdentifiers

/// Subscription ROI Audit + Privacy-Safe Work Digest Exporter.
struct ProInsightsView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case roi = "订阅 ROI 体检"
        case digest = "脱敏工作复盘"
        var id: String { rawValue }
    }

    @Environment(AppStore.self) private var store
    @Environment(CodexMonitorStore.self) private var codexMonitor
    @Environment(AntigravityMonitorStore.self) private var antigravityMonitor
    @Environment(ClaudeCodeMonitorStore.self) private var claudeCodeMonitor
    @Environment(GeminiCLIMonitorStore.self) private var geminiCLIMonitor
    @Environment(CursorMonitorStore.self) private var cursorMonitor
    @Environment(CustomAgentPluginStore.self) private var customPlugins
    @Environment(CodexQuotaHistoryStore.self) private var quotaHistory
    @Environment(TelemetryHub.self) private var telemetryHub
    @Environment(AgentVisibilityPreferences.self) private var agentVisibility

    let onOpenQuickSwitcher: () -> Void

    @State private var mode: Mode = .roi
    @State private var digestPeriod: WorkDigestPeriod = .daily
    @State private var copiedToast = false
    @State private var exportFeedback: String?

    var body: some View {
        let now = Date()

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    CohesiveSegmentedBar(
                        items: [
                            .init(Mode.roi, title: Mode.roi.rawValue, symbol: "chart.line.uptrend.xyaxis"),
                            .init(Mode.digest, title: Mode.digest.rawValue, symbol: "doc.text")
                        ],
                        selection: $mode
                    )
                    Spacer()
                    Button(action: onOpenQuickSwitcher) {
                        Label("速切面板 ⌥Space", systemImage: "command")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                }

                switch mode {
                case .roi:
                    roiAuditSection(now: now)
                case .digest:
                    workDigestSection(now: now)
                }
            }
            .padding(24)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background { AppBackdrop() }
    }

    // MARK: - ROI Audit

    private func roiAuditSection(now: Date) -> some View {
        let report = SubscriptionROIAuditEngine.audit(
            accounts: store.accounts,
            usages: store.usage,
            settings: store.settings,
            liveSignalsByProvider: collectLiveSignals(now: now),
            now: now
        )

        return VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                metricCard(
                    title: "订阅月度总支出",
                    value: Finance.formatMoney(report.totalMonthlySpend, currency: report.displayCurrency),
                    subtitle: "已按统一显示币种折算",
                    accent: BrandPalette.accent
                )
                metricCard(
                    title: "疑似吃灰订阅",
                    value: "\(report.underusedCount) 个",
                    subtitle: report.underusedCount > 0 ? "连续 ≥14 天低频或未活跃" : "全部订阅使用健康",
                    accent: report.underusedCount > 0 ? .orange : BrandPalette.accent
                )
                metricCard(
                    title: "预计全年可省",
                    value: Finance.formatMoney(report.potentialYearlySavings, currency: report.displayCurrency),
                    subtitle: report.potentialMonthlySavings > 0
                        ? "月省 \(Finance.formatMoney(report.potentialMonthlySavings, currency: report.displayCurrency))"
                        : "当前无冗余开销",
                    accent: report.potentialYearlySavings > 0 ? .orange : BrandPalette.accent
                )
            }

            ContinuumCard(padding: 18, cornerRadius: 18) {
                HStack {
                    Text("逐项订阅性价比明细")
                        .font(.headline)
                    Spacer()
                    Text("结合本机活跃会话 + 账本打卡自动核算")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if report.items.isEmpty {
                    Text("账本中暂无包月订阅记录。在「概览」添加订阅后，这里会自动算出单小时成本与省钱建议。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 10) {
                        ForEach(report.items) { item in
                            roiRow(item)
                        }
                    }
                }
            }
        }
    }

    private func roiRow(_ item: SubscriptionROIItem) -> some View {
        let badgeColor: Color = switch item.verdict {
        case .greatValue: BrandPalette.accent
        case .healthy: .secondary
        case .underused: .orange
        case .freeTier: .secondary
        }

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(item.accountName)
                        .font(.subheadline.weight(.bold))
                    Text(AppLocalization.localize(item.verdict.label))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.11), in: Capsule())
                }
                Text(AppLocalization.localize(item.recommendation))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(AppLocalization.localize(Finance.formatMoney(item.monthlyCostDisplay, currency: item.displayCurrency) + "/月"))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                if let cph = item.costPerHour {
                    Text("约 \(Finance.formatMoney(cph, currency: item.displayCurrency))/小时 · \(item.sessionsLast30Days) 次")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("近 30 天 \(item.sessionsLast30Days) 次活跃")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 2.8 Long-Term Consumption Heatmap

    private func heatmapSection(now: Date) -> some View {
        let summary = QuotaHeatmapEngine.build(
            observations: quotaHistory.observations,
            usages: store.usage,
            weeks: 12,
            now: now
        )
        let columns = stride(from: 0, to: summary.cells.count, by: 7).map { idx in
            Array(summary.cells[idx..<min(idx + 7, summary.cells.count)])
        }
        let maxHour = max(summary.hourlyDistribution.map(\.activityScore).max() ?? 0, 1)

        return VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
                metricCard(title: "近 12 周活跃天数", value: "\(summary.activeDaysCount) 天", subtitle: "连续活跃 \(summary.currentStreakDays) 天", accent: BrandPalette.accent)
                metricCard(title: "窗口触顶次数", value: "\(summary.totalCapHits) 次", subtitle: "剩余 ≤5% 或标记撞墙", accent: summary.totalCapHits > 0 ? .orange : BrandPalette.accent)
                metricCard(title: "主力高峰时段", value: summary.peakHourLabel ?? "待统计", subtitle: "按小时消耗自动归集", accent: BrandPalette.accent)
            }

            ContinuumCard(padding: 18, cornerRadius: 18) {
                HStack {
                    Text("近 12 周消耗热力图").font(.headline)
                    Spacer()
                    HStack(spacing: 4) {
                        Text("低").font(.caption2).foregroundStyle(.secondary)
                        ForEach(0..<5, id: \.self) { level in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(heatmapColor(level))
                                .frame(width: 11, height: 11)
                        }
                        Text("高").font(.caption2).foregroundStyle(.secondary)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { _, week in
                            VStack(spacing: 5) {
                                ForEach(week) { cell in
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(heatmapColor(cell.level))
                                        .frame(width: 15, height: 15)
                                        .help("\(cell.id) · 消耗指数 \(Int(cell.score.rounded()))\(cell.capHits > 0 ? " · 触顶 \(cell.capHits) 次" : "")")
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            ContinuumCard(padding: 18, cornerRadius: 18) {
                Text("24 小时高峰时段分布").font(.headline)
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(summary.hourlyDistribution) { bucket in
                        let ratio = max(0.06, bucket.activityScore / maxHour)
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(bucket.activityScore > 0 ? BrandPalette.accent.opacity(0.35 + 0.65 * ratio) : Color.primary.opacity(0.06))
                                .frame(height: 64 * ratio)
                            if bucket.hour % 3 == 0 {
                                Text("\(bucket.hour)")
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(" ").font(.system(size: 9))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .help(String(format: "%02d:00 · 消耗 %.0f", bucket.hour, bucket.activityScore))
                    }
                }
                .frame(height: 82, alignment: .bottom)
            }
        }
    }

    private func heatmapColor(_ level: Int) -> Color {
        switch level {
        case 1: return BrandPalette.accent.opacity(0.22)
        case 2: return BrandPalette.accent.opacity(0.45)
        case 3: return BrandPalette.accent.opacity(0.72)
        case 4: return BrandPalette.accent
        default: return Color.primary.opacity(0.06)
        }
    }

    // MARK: - Work Digest Exporter

    private func workDigestSection(now: Date) -> some View {
        let report = WorkDigestExportEngine.generate(
            sessions: collectDigestSessions(),
            period: digestPeriod,
            codexStatus: telemetryHub.progress.statusSummary,
            now: now
        )

        return VStack(alignment: .leading, spacing: 16) {
            ContinuumCard(padding: 18, cornerRadius: 18) {
                HStack(spacing: 12) {
                    CohesiveSegmentedBar(items: WorkDigestPeriod.allCases.map { .init($0, $0.label) },
                                         selection: $digestPeriod, expandsHorizontally: true, label: "复盘周期")
                    .frame(maxWidth: 220)

                    Spacer()

                    Button {
                        exportDigestImage(report)
                    } label: {
                        Label("导出图片", systemImage: "photo.on.rectangle.angled")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: !copiedToast))

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(report.markdown, forType: .string)
                        copiedToast = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedToast = false }
                    } label: {
                        Label(copiedToast ? "已复制 Markdown" : "复制 Markdown", systemImage: copiedToast ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())

                    Button {
                        exportMarkdownFile(report)
                    } label: {
                        Label("导出 .md", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                }

                if let exportFeedback {
                    Text(exportFeedback)
                        .font(.caption)
                        .foregroundStyle(BrandPalette.accent)
                }

                Divider()

                Text(report.markdown)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func exportMarkdownFile(_ report: WorkDigestReport) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        panel.nameFieldStringValue = "Fill-\(report.period.rawValue)-\(fmt.string(from: report.generatedAt)).md"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try report.markdown.write(to: url, atomically: true, encoding: .utf8)
                exportFeedback = "已导出至 \(url.lastPathComponent)"
            } catch {
                exportFeedback = "导出失败：\(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func exportDigestImage(_ report: WorkDigestReport) {
        let card = WorkDigestShareCard(
            report: report,
            codexStatus: telemetryHub.progress.statusSummary,
            accentColor: BrandPalette.accent
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else {
            exportFeedback = "图片渲染失败，请重试。"
            return
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            exportFeedback = "PNG 编码失败，请重试。"
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        panel.nameFieldStringValue = "Fill-\(report.period.rawValue)-\(fmt.string(from: report.generatedAt)).png"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try pngData.write(to: url, options: .atomic)
                exportFeedback = "已导出高清复盘图至 \(url.lastPathComponent)"
            } catch {
                exportFeedback = "导出失败：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - Helpers

    private func metricCard(title: String, value: String, subtitle: String, accent: Color) -> some View {
        ContinuumCard(padding: 16, cornerRadius: 16) {
            Text(AppLocalization.localize(title)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(AppLocalization.localize(value)).font(.system(size: 22, weight: .bold, design: .default)).monospacedDigit().foregroundStyle(accent)
            Text(AppLocalization.localize(subtitle)).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func collectLiveSignals(now: Date) -> [String: SubscriptionActivitySignal] {
        let cutoff = now.addingTimeInterval(-30 * 86400)
        var result: [String: SubscriptionActivitySignal] = [:]

        func summarize(_ dates: [(Date?, Date?)]) -> SubscriptionActivitySignal {
            let recent = dates.filter { ($0.1 ?? $0.0 ?? .distantPast) >= cutoff }
            let hours = recent.reduce(0.0) { acc, pair in
                if let s = pair.0, let e = pair.1, e > s {
                    return acc + min(max(e.timeIntervalSince(s) / 3600, 0.08), 3.0)
                }
                return acc + 0.25
            }
            return SubscriptionActivitySignal(
                sessionsLast30Days: recent.count,
                estimatedHoursLast30Days: hours,
                lastActiveAt: recent.compactMap { $0.1 ?? $0.0 }.max()
            )
        }

        if let s = codexMonitor.snapshot?.sessions {
            result["codex"] = summarize(s.map { ($0.startedAt, $0.lastActivityAt) })
        }
        if let s = antigravityMonitor.snapshot?.sessions {
            result["antigravity"] = summarize(s.map { ($0.startedAt, $0.lastActivityAt) })
        }
        if let s = claudeCodeMonitor.snapshot?.sessions {
            result["claudeCode"] = summarize(s.map { ($0.startedAt, $0.lastActivityAt) })
        }
        if let s = cursorMonitor.snapshot?.sessions {
            result["cursor"] = summarize(s.map { ($0.startedAt, $0.lastActivityAt) })
        }
        return result
    }

    private func collectDigestSessions() -> [WorkDigestSessionInput] {
        var out: [WorkDigestSessionInput] = []
        if agentVisibility.isEnabled(.antigravity) {
            for s in antigravityMonitor.snapshot?.sessions ?? [] {
                out.append(.init(source: .antigravity, title: s.title, startedAt: s.startedAt, lastActivityAt: s.lastActivityAt, modules: s.activities.compactMap(\.module), activityCount: s.activities.count))
            }
        }
        if agentVisibility.isEnabled(.codex) {
            for s in codexMonitor.snapshot?.sessions ?? [] {
                out.append(.init(source: .codex, title: s.title, startedAt: s.startedAt, lastActivityAt: s.lastActivityAt, modules: s.activities.compactMap(\.module), activityCount: s.activities.count))
            }
        }
        if agentVisibility.isEnabled(.claudeCode) {
            for s in claudeCodeMonitor.snapshot?.sessions ?? [] {
                out.append(.init(source: .claudeCode, title: s.title, startedAt: s.startedAt, lastActivityAt: s.lastActivityAt, modules: s.activities.compactMap(\.module), activityCount: s.activities.count))
            }
        }
        if agentVisibility.isEnabled(.geminiCLI) {
            for s in geminiCLIMonitor.snapshot?.sessions ?? [] {
                out.append(.init(source: .geminiCLI, title: s.title, startedAt: s.startedAt, lastActivityAt: s.lastActivityAt, modules: s.activities.compactMap(\.module), activityCount: s.activities.count))
            }
        }
        if agentVisibility.isEnabled(.cursor) {
            for s in cursorMonitor.snapshot?.sessions ?? [] {
                out.append(.init(source: .cursor, title: s.title, startedAt: s.startedAt, lastActivityAt: s.lastActivityAt, modules: s.activities.compactMap(\.module), activityCount: s.activities.count))
            }
        }
        for plugin in customPlugins.plugins where plugin.enabled {
            if let st = customPlugins.statuses[plugin.id], let at = st.lastActivityAt {
                out.append(.init(source: .geminiCLI, title: "[插件] \(plugin.name)", startedAt: at.addingTimeInterval(-300), lastActivityAt: at, modules: [plugin.name], activityCount: max(1, st.matchedFilesCount)))
            }
        }
        return out
    }
}

/// Shareable Retina (@2x) privacy-safe work digest card rendered via SwiftUI `ImageRenderer`.
private struct WorkDigestShareCard: View {
    let report: WorkDigestReport
    let codexStatus: CodexStatusSummary
    let accentColor: Color

    private var dateLabel: String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: report.generatedAt)
    }

    private var durationLabel: String {
        let h = report.totalEstimatedMinutes / 60
        let m = report.totalEstimatedMinutes % 60
        if h > 0 { return "\(h) 小时 \(m) 分" }
        return "\(max(m, 0)) 分钟"
    }

    private var codexQuotaLabel: String {
        let s = codexStatus.fiveHour.map { "\(Int($0.observation.remaining.rounded()))%" } ?? "—"
        let l = codexStatus.weekly.map { "\(Int($0.observation.remaining.rounded()))%" } ?? "—"
        return "5h \(s) · 7d \(l)"
    }

    private var groupedSessions: [(title: String, count: Int)] {
        let lines = report.markdown
            .components(separatedBy: .newlines)
            .drop(while: { !$0.hasPrefix("## 最近会话清单") })
            .dropFirst()
            .filter { $0.hasPrefix("- ") }
            .map { String($0.dropFirst(2)) }
        var counts: [String: Int] = [:]
        var order: [String] = []
        for item in lines {
            if counts[item] == nil { order.append(item) }
            counts[item, default: 0] += 1
        }
        return order.prefix(8).map { ($0, counts[$0] ?? 1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Header
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.96, green: 0.97, blue: 0.99), Color(red: 0.89, green: 0.93, blue: 0.97)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 48, height: 48)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(accentColor.opacity(0.22), lineWidth: 1)
                        )
                    Image(systemName: "circle.dotted.and.circle")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(accentColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Fill AI 开发复盘")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color(red: 0.09, green: 0.13, blue: 0.19))
                    Text("盏 · Fill · 脱敏工作摘要")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color(red: 0.36, green: 0.42, blue: 0.50))
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text(report.period.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.12), in: Capsule())
                    Text(dateLabel)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(red: 0.42, green: 0.48, blue: 0.56))
                }
            }

            // 3 KPI Tiles
            HStack(spacing: 12) {
                kpiTile(title: "活跃会话数", value: "\(report.totalSessions) 个", highlight: accentColor)
                kpiTile(title: "估算协同耗时", value: durationLabel, highlight: Color(red: 0.13, green: 0.52, blue: 0.35))
                kpiTile(title: "Codex 当前余量", value: codexQuotaLabel, highlight: Color(red: 0.15, green: 0.21, blue: 0.30))
            }

            // Tool Breakdown
            if !report.sourceBreakdown.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("工具分布")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color(red: 0.14, green: 0.18, blue: 0.25))
                    let maxSessions = max(report.sourceBreakdown.map(\.sessionCount).max() ?? 1, 1)
                    ForEach(report.sourceBreakdown) { item in
                        let ratio = Double(item.sessionCount) / Double(maxSessions)
                        let h = item.estimatedMinutes / 60
                        let m = item.estimatedMinutes % 60
                        let dur = h > 0 ? "约 \(h) 小时 \(m) 分" : "约 \(m) 分"
                        HStack(spacing: 10) {
                            Text(item.source.displayName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Color(red: 0.14, green: 0.18, blue: 0.25))
                                .frame(width: 96, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.black.opacity(0.06))
                                    Capsule()
                                        .fill(accentColor.opacity(0.82))
                                        .frame(width: max(12, geo.size.width * ratio))
                                }
                            }
                            .frame(height: 8)
                            Text("\(item.sessionCount) 会话 · \(dur)")
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(Color(red: 0.36, green: 0.42, blue: 0.50))
                                .frame(width: 155, alignment: .trailing)
                        }
                    }
                }
                .padding(16)
                .background(Color.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.06), lineWidth: 1)
                )
            }

            // Top Modules
            if !report.topModules.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("高频调用模块")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color(red: 0.14, green: 0.18, blue: 0.25))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(Array(report.topModules.prefix(6).enumerated()), id: \.offset) { _, mod in
                            HStack(spacing: 6) {
                                Text(mod.name)
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.14, green: 0.18, blue: 0.25))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(mod.count)次")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(accentColor)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
                .padding(16)
                .background(Color.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.06), lineWidth: 1)
                )
            }

            // Deduplicated Session Highlights
            if !groupedSessions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("近期会话摘要（已自动合并重复项）")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color(red: 0.14, green: 0.18, blue: 0.25))
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(groupedSessions.enumerated()), id: \.offset) { _, item in
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(accentColor.opacity(0.75))
                                    .frame(width: 5, height: 5)
                                Text(item.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color(red: 0.16, green: 0.20, blue: 0.27))
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                if item.count > 1 {
                                    Text("×\(item.count)")
                                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(accentColor.opacity(0.11), in: Capsule())
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .background(Color.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.06), lineWidth: 1)
                )
            }

            // Footer
            HStack {
                Text("已脱敏生成 · 仅包含工具分布、活跃时长、模块统计与会话标题，不含正文与源码")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(red: 0.44, green: 0.50, blue: 0.58))
                Spacer()
                Text("Fill")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accentColor.opacity(0.85))
            }
        }
        .padding(28)
        .frame(width: 720, alignment: .leading)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.965, green: 0.975, blue: 0.992),
                    Color(red: 0.925, green: 0.945, blue: 0.975)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    private func kpiTile(title: String, value: String, highlight: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color(red: 0.40, green: 0.46, blue: 0.54))
            Text(value)
                .font(.system(size: 19, weight: .bold, design: .default))
                .monospacedDigit()
                .foregroundStyle(highlight)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.86), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.black.opacity(0.06), lineWidth: 1)
        )
    }
}
#endif
