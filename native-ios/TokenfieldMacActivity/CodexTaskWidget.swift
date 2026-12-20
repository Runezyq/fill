import Darwin
import SwiftUI
import TokenfieldCore
import WidgetKit

@main
struct CodexTaskWidgetBundle: WidgetBundle {
    var body: some Widget {
        TokenfieldQuotaWidget()
        TokenfieldAPIBudgetWidget()
        #if TOKENFIELD_MAC_LIVE_ACTIVITY
        if #available(macOS 27.3, *) {
            CodexTaskWidget()
        }
        #endif
    }
}

// MARK: - Instant < 1ms Shared Snapshot Reader (No Heavy Disk Scan Inside WidgetKit)

private enum WidgetSnapshotReader {
    private static let suiteName = "app.fill.quota.widget-shared"
    private static let payloadKey = "widget-snapshot-v1"

    static func load() -> SharedUsageSummary? {
        if let defaults = UserDefaults(suiteName: suiteName),
           let data = defaults.data(forKey: payloadKey),
           let decoded = try? JSONDecoder().decode(SharedUsageSummary.self, from: data) {
            return decoded
        }
        guard let home = userHomeDirectory() else { return nil }
        let fallback = home.appendingPathComponent("Library/Application Support/Tokenfield/widget-snapshot.json")
        if let data = try? Data(contentsOf: fallback),
           let decoded = try? JSONDecoder().decode(SharedUsageSummary.self, from: data) {
            return decoded
        }
        return nil
    }

    private static func userHomeDirectory() -> URL? {
        var entry = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16_384)
        return buffer.withUnsafeMutableBufferPointer { bytes in
            guard getpwuid_r(getuid(), &entry, bytes.baseAddress, bytes.count, &result) == 0,
                  result != nil, let path = entry.pw_dir else { return nil }
            return URL(fileURLWithPath: String(cString: path), isDirectory: true)
        }
    }
}

// MARK: - High-Contrast macOS 27 Desktop Glass Styling Helpers

private struct WidgetContrastBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if colorScheme == .dark {
            LinearGradient(
                colors: [
                    Color(red: 0.11, green: 0.13, blue: 0.17).opacity(0.92),
                    Color(red: 0.08, green: 0.10, blue: 0.14).opacity(0.95)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.96, green: 0.97, blue: 0.99).opacity(0.94),
                    Color(red: 0.90, green: 0.93, blue: 0.97).opacity(0.96)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

/// Asymmetric 5h (top short arc 104°) + 7d (bottom long arc 196°) Split Arc Ring with crisp high-contrast strokes.
private struct WidgetSplitArcRing: View {
    let topProgress: Double?
    let bottomProgress: Double?
    let topTint: Color
    let bottomTint: Color
    var size: CGFloat = 56
    var lineWidth: CGFloat = 6.0

    var body: some View {
        ZStack {
            arcPath(startDegrees: -142, endDegrees: -38, progress: 1.0)
                .stroke(Color.primary.opacity(0.24), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            if let top = topProgress, top > 0 {
                arcPath(startDegrees: -142, endDegrees: -38, progress: min(max(top, 0), 1))
                    .stroke(topTint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .widgetAccentable()
            }

            bottomArcPath(progress: 1.0)
                .stroke(Color.primary.opacity(0.24), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            if let bottom = bottomProgress, bottom > 0 {
                bottomArcPath(progress: min(max(bottom, 0), 1))
                    .stroke(bottomTint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .widgetAccentable()
            }

            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(topTint)
                .frame(width: size * 0.16, height: size * 0.16)
                .rotationEffect(.degrees(45))
                .widgetAccentable()
        }
        .frame(width: size, height: size)
    }

    private func arcPath(startDegrees: Double, endDegrees: Double, progress: Double) -> Path {
        let radius = (size - lineWidth) / 2
        let center = CGPoint(x: size / 2, y: size / 2)
        let span = endDegrees - startDegrees
        let currentEnd = startDegrees + span * progress
        return Path { path in
            path.addArc(
                center: center,
                radius: radius,
                startAngle: .degrees(startDegrees),
                endAngle: .degrees(currentEnd),
                clockwise: false
            )
        }
    }

    private func bottomArcPath(progress: Double) -> Path {
        let radius = (size - lineWidth) / 2
        let center = CGPoint(x: size / 2, y: size / 2)
        let start = 188.0
        let span = 196.0
        let currentEnd = start - span * progress
        return Path { path in
            path.addArc(
                center: center,
                radius: radius,
                startAngle: .degrees(start),
                endAngle: .degrees(currentEnd),
                clockwise: true
            )
        }
    }
}

// MARK: - Widget 1: macOS Desktop Quota Widget 2.0 (Instant Synchronous High-Contrast Dual-Arc)

private struct QuotaWidgetEntry: TimelineEntry {
    let date: Date
    let fiveHourRemaining: Double?
    let fiveHourResetsAt: Date?
    let weeklyRemaining: Double?
    let weeklyResetsAt: Date?
    let connected: Bool

    var weeklyExhausted: Bool {
        guard let weeklyRemaining else { return false }
        let futureReset = weeklyResetsAt.map { $0 > date } ?? true
        return futureReset && weeklyRemaining <= 0
    }
}

private struct QuotaWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuotaWidgetEntry {
        QuotaWidgetEntry(
            date: Date(),
            fiveHourRemaining: 84,
            fiveHourResetsAt: Date().addingTimeInterval(3600 * 3),
            weeklyRemaining: 62,
            weeklyResetsAt: Date().addingTimeInterval(86_400 * 3),
            connected: true
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (QuotaWidgetEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        completion(loadEntrySync())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuotaWidgetEntry>) -> Void) {
        let entry = loadEntrySync()
        let nextRefresh = Date().addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func loadEntrySync() -> QuotaWidgetEntry {
        let now = Date()
        guard let shared = WidgetSnapshotReader.load() else {
            return QuotaWidgetEntry(
                date: now,
                fiveHourRemaining: nil,
                fiveHourResetsAt: nil,
                weeklyRemaining: nil,
                weeklyResetsAt: nil,
                connected: false
            )
        }
        let summary = CodexStatusSummary.make(
            snapshot: nil,
            connected: shared.codex != nil || shared.codexWeekly != nil,
            accountUsage: shared,
            now: now
        )
        return QuotaWidgetEntry(
            date: now,
            fiveHourRemaining: summary.fiveHour?.isCurrent == true ? summary.fiveHour?.observation.remaining : shared.codex?.remaining,
            fiveHourResetsAt: summary.fiveHour?.isCurrent == true ? summary.fiveHour?.observation.resetsAt : shared.codex?.resetsAt,
            weeklyRemaining: summary.weekly?.isCurrent == true ? summary.weekly?.observation.remaining : shared.codexWeekly?.remaining,
            weeklyResetsAt: summary.weekly?.isCurrent == true ? summary.weekly?.observation.resetsAt : shared.codexWeekly?.resetsAt,
            connected: true
        )
    }
}

private struct TokenfieldQuotaWidget: Widget {
    let kind = "TokenfieldQuotaWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: QuotaWidgetProvider()) { entry in
            QuotaWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetContrastBackdrop()
                }
        }
        .configurationDisplayName("双弧额度与重置倒计时")
        .description("高对比度双弧风格：毫秒级同步查看 Codex 5h/7d 剩余额度与重置时间。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct QuotaWidgetView: View {
    let entry: QuotaWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    private var accent: Color {
        colorScheme == .dark
            ? Color(red: 0.38, green: 0.68, blue: 1.0)
            : Color(red: 0.11, green: 0.39, blue: 0.78)
    }
    private var warningTint: Color {
        colorScheme == .dark
            ? Color(red: 1.0, green: 0.68, blue: 0.28)
            : Color(red: 0.84, green: 0.43, blue: 0.0)
    }
    private var subInk: Color { Color.primary.opacity(0.78) }

    var body: some View {
        Group {
            if family == .systemMedium {
                mediumBody
            } else {
                smallBody
            }
        }
        .widgetURL(URL(string: "tokenfield://quota"))
    }

    private var smallBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                WidgetSplitArcRing(
                    topProgress: entry.weeklyExhausted ? 0 : entry.fiveHourRemaining.map { $0 / 100 },
                    bottomProgress: entry.weeklyRemaining.map { $0 / 100 },
                    topTint: entry.weeklyExhausted ? warningTint : accent,
                    bottomTint: entry.weeklyExhausted ? warningTint : accent,
                    size: 32,
                    lineWidth: 4.0
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("盏 · Fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                    Text("Codex")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(subInk)
                }
                Spacer()
            }

            Spacer(minLength: 2)

            if entry.weeklyExhausted {
                Text("0%")
                    .font(.system(size: 32, weight: .heavy, design: .default))
                    .foregroundStyle(warningTint)
                    .monospacedDigit()
                    .widgetAccentable()
                Text("7 天额度已用尽")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                if let reset = entry.weeklyResetsAt {
                    Text(resetText(reset))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(subInk)
                }
            } else if let primary = entry.fiveHourRemaining ?? entry.weeklyRemaining {
                let isFive = entry.fiveHourRemaining != nil
                let warning = primary <= 20
                Text("\(Int(primary.rounded()))%")
                    .font(.system(size: 32, weight: .heavy, design: .default))
                    .foregroundStyle(warning ? warningTint : .primary)
                    .monospacedDigit()
                    .widgetAccentable()
                HStack(spacing: 4) {
                    Text(isFive ? "5h 剩余" : "7d 剩余")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                    if isFive, let week = entry.weeklyRemaining {
                        Text("· 7d \(Int(week.rounded()))%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(accent)
                            .widgetAccentable()
                    }
                }
                if let reset = (isFive ? entry.fiveHourResetsAt : entry.weeklyResetsAt) {
                    Text(resetText(reset))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(subInk)
                }
            } else {
                Text("等待同步")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)
                Text("打开 盏 · Fill 后自动更新")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(subInk)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var mediumBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("盏 · Fill · Codex 双弧", systemImage: "sparkles")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(entry.weeklyExhausted ? warningTint : accent)
                    .widgetAccentable()
                Spacer()
                Text(entry.date.formatted(date: .omitted, time: .shortened))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(subInk)
            }

            HStack(spacing: 16) {
                WidgetSplitArcRing(
                    topProgress: entry.weeklyExhausted ? 0 : entry.fiveHourRemaining.map { $0 / 100 },
                    bottomProgress: entry.weeklyRemaining.map { $0 / 100 },
                    topTint: entry.weeklyExhausted ? warningTint : accent,
                    bottomTint: entry.weeklyExhausted ? warningTint : accent,
                    size: 64,
                    lineWidth: 6.2
                )

                if entry.weeklyExhausted {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("7 天额度已用尽")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(warningTint)
                            .widgetAccentable()
                        if let reset = entry.weeklyResetsAt {
                            Text("预计 \(resetText(reset)) 恢复可用")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                        }
                        Text("5 小时窗口将在周限额重置后同步恢复")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(subInk)
                            .lineLimit(1)
                    }
                    Spacer()
                } else {
                    HStack(spacing: 12) {
                        metricBlock(title: "5 小时剩余", remaining: entry.fiveHourRemaining, resetsAt: entry.fiveHourResetsAt)
                        Divider()
                        metricBlock(title: "7 天剩余", remaining: entry.weeklyRemaining, resetsAt: entry.weeklyResetsAt)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func metricBlock(title: String, remaining: Double?, resetsAt: Date?) -> some View {
        let warning = (remaining ?? 100) <= 20
        return VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(subInk)
            if let remaining {
                Text("\(Int(remaining.rounded()))%")
                    .font(.system(size: 28, weight: .heavy, design: .default))
                    .foregroundStyle(warning ? warningTint : .primary)
                    .monospacedDigit()
                    .widgetAccentable()
                if let resetsAt {
                    Text(resetText(resetsAt))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(subInk)
                }
            } else {
                Text("待上报")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(subInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func resetText(_ date: Date) -> String {
        date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) + " 重置"
    }
}

// MARK: - Widget 2: API Pay-As-You-Go Budget Burn-Rate Ring Widget (High-Contrast)

private struct APIBudgetWidgetEntry: TimelineEntry {
    let date: Date
    let budget: SharedUsageSummary.BudgetSummary?
}

private struct APIBudgetWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> APIBudgetWidgetEntry {
        APIBudgetWidgetEntry(
            date: Date(),
            budget: SharedUsageSummary.BudgetSummary(
                monthlyLimitCNY: 300,
                monthSpendCNY: 148.5,
                todaySpendCNY: 12.8,
                dailyBurnRateCNY: 8.2,
                projectedMonthEndCNY: 246.0,
                directBalanceTotalCNY: 168.0,
                providers: [.init(name: "DeepSeek API", monthSpendCNY: 98.5, remainingBalanceCNY: 112.0)],
                observedAt: Date()
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (APIBudgetWidgetEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        completion(APIBudgetWidgetEntry(date: Date(), budget: WidgetSnapshotReader.load()?.budget))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<APIBudgetWidgetEntry>) -> Void) {
        let entry = APIBudgetWidgetEntry(date: Date(), budget: WidgetSnapshotReader.load()?.budget)
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(20 * 60))))
    }
}

private struct TokenfieldAPIBudgetWidget: Widget {
    let kind = "TokenfieldAPIBudgetWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: APIBudgetWidgetProvider()) { entry in
            APIBudgetWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetContrastBackdrop()
                }
        }
        .configurationDisplayName("API 预算燃尽环")
        .description("高对比度实时查看本月 API 按量花费、每日燃尽率、月底预测与直连余额总计。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct APIBudgetWidgetView: View {
    let entry: APIBudgetWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    private var accent: Color {
        colorScheme == .dark
            ? Color(red: 0.38, green: 0.68, blue: 1.0)
            : Color(red: 0.11, green: 0.39, blue: 0.78)
    }
    private var healthyTint: Color {
        colorScheme == .dark
            ? Color(red: 0.30, green: 0.84, blue: 0.58)
            : Color(red: 0.08, green: 0.52, blue: 0.34)
    }
    private var subInk: Color { Color.primary.opacity(0.78) }

    var body: some View {
        Group {
            if let budget = entry.budget {
                if family == .systemMedium {
                    mediumBody(budget)
                } else {
                    smallBody(budget)
                }
            } else {
                emptyBody
            }
        }
        .widgetURL(URL(string: "tokenfield://api-budget"))
    }

    private func ringTint(ratio: Double) -> Color {
        if ratio >= 1.0 { return .red }
        if ratio >= 0.8 { return .orange }
        return healthyTint
    }

    private func smallBody(_ b: SharedUsageSummary.BudgetSummary) -> some View {
        let rawRatio = b.monthSpendCNY / max(b.monthlyLimitCNY, 1)
        let ratio = min(max(rawRatio, 0), 1)
        let tint = ringTint(ratio: rawRatio)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("API 预算")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                Spacer()
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.24), lineWidth: 4.0)
                    Circle()
                        .trim(from: 0, to: ratio)
                        .stroke(tint, style: StrokeStyle(lineWidth: 4.0, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .widgetAccentable()
                    Text("\(Int((rawRatio * 100).rounded()))%")
                        .font(.system(size: 9, weight: .heavy, design: .default))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                }
                .frame(width: 34, height: 34)
            }

            Spacer(minLength: 2)

            Text("¥\(String(format: "%.1f", b.monthSpendCNY))")
                .font(.system(size: 26, weight: .heavy, design: .default))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .widgetAccentable()
            Text("日均 ¥\(String(format: "%.1f", b.dailyBurnRateCNY)) · 红线 ¥\(Int(b.monthlyLimitCNY.rounded()))")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(subInk)
                .lineLimit(1)

            if let bal = b.directBalanceTotalCNY {
                Text("直连余额 ¥\(String(format: "%.1f", bal))")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(accent)
                    .widgetAccentable()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func mediumBody(_ b: SharedUsageSummary.BudgetSummary) -> some View {
        let rawRatio = b.monthSpendCNY / max(b.monthlyLimitCNY, 1)
        let ratio = min(max(rawRatio, 0), 1)
        let tint = ringTint(ratio: rawRatio)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("盏 · Fill · API 按量预算", systemImage: "gauge.with.dots.needle.33percent")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(accent)
                    .widgetAccentable()
                Spacer()
                Text("红线 ¥\(Int(b.monthlyLimitCNY.rounded()))")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(subInk)
            }

            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.24), lineWidth: 6.5)
                    Circle()
                        .trim(from: 0, to: ratio)
                        .stroke(tint, style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .widgetAccentable()
                    Text("\(Int((rawRatio * 100).rounded()))%")
                        .font(.system(size: 14, weight: .heavy, design: .default))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                        .widgetAccentable()
                }
                .frame(width: 62, height: 62)

                VStack(alignment: .leading, spacing: 4) {
                    Text("本月已用 ¥\(String(format: "%.2f", b.monthSpendCNY))")
                        .font(.headline.weight(.heavy).monospacedDigit())
                        .foregroundStyle(.primary)
                    Text("日均燃尽 ¥\(String(format: "%.1f", b.dailyBurnRateCNY))/天 · 月底预测 ¥\(String(format: "%.0f", b.projectedMonthEndCNY))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(subInk)
                        .lineLimit(1)
                    if let bal = b.directBalanceTotalCNY {
                        Text("直连平台实时余额合计 ¥\(String(format: "%.2f", bal))")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(healthyTint)
                            .widgetAccentable()
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var emptyBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("API 预算", systemImage: "gauge.with.dots.needle.33percent")
                .font(.caption.weight(.bold))
                .foregroundStyle(accent)
            Spacer()
            Text("打开 盏 · Fill 同步")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
            Text("连接 DeepSeek / OpenRouter 余额或记账后自动刷新")
                .font(.caption2.weight(.medium))
                .foregroundStyle(subInk)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

#if TOKENFIELD_MAC_LIVE_ACTIVITY
import ActivityKit
import TokenfieldCore

@available(macOS 27.3, *)
private struct CodexTaskWidget: Widget {
    typealias State = CodexActivityAttributes.ContentState

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CodexActivityAttributes.self) { context in
            expandedCard(context.state, stale: context.isStale)
                .padding(14)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: symbol(context.state, stale: context.isStale))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tint(context.state, stale: context.isStale))
                        Text(context.state.sourceLabel)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale, context.state.taskCount > 0 {
                        Text("\(context.state.taskCount) 个活动")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(tint(context.state, stale: context.isStale))
                    } else if context.state.phase == .standby {
                        Text("就绪")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    expandedCard(context.state, stale: context.isStale)
                }
            } compactLeading: {
                Image(systemName: symbol(context.state, stale: context.isStale))
                    .foregroundStyle(tint(context.state, stale: context.isStale))
                    .accessibilityLabel(context.state.sourceLabel)
            } compactTrailing: {
                if context.isStale {
                    Image(systemName: "clock")
                        .foregroundStyle(.secondary)
                } else if context.state.phase == .standby {
                    Text("就绪")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                } else if context.state.phase == .completed {
                    Text("完成")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tint(context.state, stale: false))
                } else {
                    HStack(spacing: 4) {
                        Text(context.state.stepLabel)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                        if context.state.taskCount > 1 {
                            Text("\(context.state.taskCount)")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(tint(context.state, stale: false))
                        }
                    }
                    .accessibilityLabel("\(context.state.sourceLabel)，\(context.state.stepLabel)")
                }
            } minimal: {
                Image(systemName: symbol(context.state, stale: context.isStale))
                    .foregroundStyle(tint(context.state, stale: context.isStale))
                    .accessibilityLabel(context.isStale ? "状态待更新" : "\(context.state.sourceLabel)：\(context.state.stepLabel)")
            }
            .keylineTint(tint(context.state, stale: context.isStale))
        }
        .supplementalActivityFamilies([.small, .medium])
    }

    private func expandedCard(_ state: State, stale: Bool) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(tint(state, stale: stale).opacity(0.18))
                    .frame(width: 34, height: 34)
                Image(systemName: symbol(state, stale: stale))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint(state, stale: stale))
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(stale ? "状态待更新" : headline(state))
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle(state, stale: stale))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if !stale && state.taskCount > 0 {
                Text("\(state.taskCount)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(tint(state, stale: stale))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tint(state, stale: stale).opacity(0.16), in: Capsule())
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func headline(_ state: State) -> String {
        switch state.phase {
        case .standby: return "实时监测待命中"
        case .completed: return "开发任务已完成"
        case .running, .waitingForApproval, .waitingForInput: return state.stepLabel
        }
    }

    private func subtitle(_ state: State, stale: Bool) -> String {
        if stale { return "等待开发软件状态刷新" }
        switch state.phase {
        case .standby: return "\(state.sourceLabel) · 执行任务时自动实时刷新"
        case .completed: return "\(state.sourceLabel) · 本轮任务已结束"
        case .running: return "\(state.sourceLabel) · 后台实时追踪中"
        case .waitingForApproval: return "\(state.sourceLabel) · 需要你确认授权"
        case .waitingForInput: return "\(state.sourceLabel) · 需要你回复"
        }
    }

    private func symbol(_ state: State, stale: Bool) -> String {
        if stale { return "clock" }
        switch state.phase {
        case .standby: return "sparkles"
        case .completed: return "checkmark.circle.fill"
        case .running:
            return state.sourceLabel.contains("Antigravity") ? "sparkles" : "bolt.fill"
        case .waitingForApproval: return "exclamationmark.circle.fill"
        case .waitingForInput: return "bubble.left.fill"
        }
    }

    private func tint(_ state: State, stale: Bool) -> Color {
        if stale { return .secondary }
        switch state.phase {
        case .standby: return Color(red: 0.54, green: 0.72, blue: 1.0)
        case .completed: return Color(red: 0.34, green: 0.88, blue: 0.58)
        case .running: return Color(red: 0.42, green: 0.90, blue: 0.74)
        case .waitingForApproval: return Color(red: 1.0, green: 0.56, blue: 0.34)
        case .waitingForInput: return Color(red: 1.0, green: 0.78, blue: 0.32)
        }
    }
}
#endif
