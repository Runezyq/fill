import Darwin
import SwiftUI
import FillCore
import WidgetKit

@main
struct FillWidgets: WidgetBundle {
    var body: some Widget {
        FillQuotaWidget()
        FillAPIBudgetWidget()
    }
}

// MARK: - Local widget snapshot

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
        let fallback = home.appendingPathComponent("Library/Application Support/" + FillStorage.current.name + "/widget-snapshot.json")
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

extension WidgetReadings: TimelineEntry {}

private struct ReadingProvider: TimelineProvider {
    var forBudget = false

    func placeholder(in context: Context) -> WidgetReadings {
        let now = Date()
        let example = SharedUsageSummary(
            codex: .init(remaining: 84, resetsAt: now.addingTimeInterval(10_800), observedAt: now),
            codexWeekly: .init(remaining: 62, resetsAt: now.addingTimeInterval(259_200), observedAt: now),
            budget: .init(monthlyLimitCNY: 300, monthSpendCNY: 148.5, todaySpendCNY: 12.8,
                          dailyBurnRateCNY: 8.2, projectedMonthEndCNY: 246, observedAt: now))
        return WidgetReadings(example, at: now)
    }

    func getSnapshot(in context: Context, completion: @escaping (WidgetReadings) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        completion(WidgetReadings(WidgetSnapshotReader.load() ?? .init(), at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetReadings>) -> Void) {
        let now = Date()
        let data = WidgetSnapshotReader.load() ?? .init()
        let first = WidgetReadings(data, at: now)
        // A delayed WidgetKit reload must never keep a spent or expired reading looking live.
        var boundaries = first.expirations
        if forBudget {
            boundaries = Calendar.current.dateInterval(of: .month, for: now).map { [$0.end] } ?? []
        }
        let entries = [first] + boundaries.map { WidgetReadings(data, at: $0) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(forBudget ? 1200 : 900))))
    }
}

private struct FillQuotaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FillQuotaWidget", provider: ReadingProvider()) { entry in
            QuotaWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Codex 剩余额度")
        .description("对照 5 小时和 7 天的余量与重置时间。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct QuotaWidgetView: View {
    let entry: WidgetReadings
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let compact = family == .systemSmall
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: "Codex").font(.headline)
                Spacer()
                Text("剩余").foregroundStyle(.secondary).font(.caption)
            }
            Spacer(minLength: 5)
            if compact {
                level("5 小时", entry.short, compact: true)
                Spacer(minLength: 4)
                level("7 天", entry.week, compact: true)
            } else {
                HStack(spacing: 16) {
                    level("5 小时", entry.short, compact: false)
                    Divider().frame(height: 56)
                    level("7 天", entry.week, compact: false)
                }
            }
        }
        .monospacedDigit()
    }

    private func level(_ label: LocalizedStringKey, _ value: CodexStatusSummary.QuotaReading?,
                       compact: Bool) -> some View {
        let live = value?.isCurrent == true
        let remaining = live ? value?.observation.remaining : nil
        return HStack(spacing: compact ? 8 : 10) {
            FillMark(remaining: remaining).frame(width: compact ? 30 : 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                if let remaining {
                    Text(remaining / 100, format: .percent.precision(.fractionLength(0...1)))
                        .font(.system(size: compact ? 18 : 23, weight: .semibold, design: .rounded))
                        .minimumScaleFactor(0.62)
                } else {
                    Text(value == nil ? "未读取" : "待更新")
                        .font(.subheadline.weight(.medium))
                }
                if !compact {
                    if live, let date = value?.observation.resetsAt, date > entry.date {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.clockwise").accessibilityLabel("重置时间")
                            Text(date, style: .relative)
                        }
                    } else if let value {
                        HStack(spacing: 3) {
                            Image(systemName: "clock").accessibilityLabel("上次更新")
                            Text(value.observation.observedAt, format: .dateTime.month().day().hour().minute())
                        }
                    }
                }
            }
            .font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct FillAPIBudgetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FillAPIBudgetWidget", provider: ReadingProvider(forBudget: true)) { entry in
            APIBudgetWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("API 月度预算")
        .description("查看本月花费、预算余额和月底估算。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct APIBudgetWidgetView: View {
    let entry: WidgetReadings
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let compact = family == .systemSmall
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("API 预算").font(.headline)
                Spacer()
                if !compact, let budget = entry.budget {
                    Text(budget.observedAt, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 1)
            if let budget = entry.budget {
                HStack(spacing: 8) {
                    FillMark(remaining: entry.budgetRemaining).frame(width: compact ? 32 : 50)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本月已用").foregroundStyle(.secondary)
                        amount(budget.monthSpendCNY).font(.system(size: compact ? 17 : 25, weight: .semibold, design: .rounded))
                    }
                }
                Spacer(minLength: 1)
                HStack(spacing: 4) {
                    if budget.monthSpendCNY > budget.monthlyLimitCNY {
                        Text("超出预算")
                        amount(budget.monthSpendCNY - budget.monthlyLimitCNY)
                    } else {
                        Text("预算剩余")
                        amount(budget.monthlyLimitCNY - budget.monthSpendCNY)
                    }
                    Spacer(minLength: 0)
                    if !compact {
                        Text("月底估算")
                        amount(budget.projectedMonthEndCNY)
                    }
                }
                if !compact {
                    HStack(spacing: 4) {
                        Text("日均")
                        amount(budget.dailyBurnRateCNY)
                        Spacer(minLength: 0)
                        if let balance = budget.directBalanceTotalCNY {
                            Text("上次上报余额")
                            amount(balance)
                        }
                    }.foregroundStyle(.secondary)
                }
            } else {
                Text("本月暂无记录").font(.subheadline.weight(.medium))
                Text("打开盏查看用量").foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .font(.caption)
        .lineLimit(1)
        .minimumScaleFactor(0.68)
        .monospacedDigit()
    }

    private func amount(_ value: Double) -> Text {
        Text(value, format: .currency(code: "CNY").precision(.fractionLength(0...2)))
    }
}
