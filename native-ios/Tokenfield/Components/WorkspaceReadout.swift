import SwiftUI
import TokenfieldCore

struct WorkspaceReadout: View {
    let title: String
    let value: String?
    var detail: String? = nil
    var stamp: String? = nil
    var progress: Double? = nil
    var prominent = false
    var warning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: prominent ? 8 : 6) {
            Text(AppLocalization.localize(title))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(AppLocalization.localize(value ?? "等待上报"))
                .font(.system(value == nil ? .body : (prominent ? .largeTitle : .title2),
                              design: .default, weight: value == nil ? .regular : .semibold))
                .monospacedDigit()
                .modifier(NativeNumericFeedback())
                .foregroundStyle(value == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .fixedSize(horizontal: false, vertical: true)
            if let progress, progress.isFinite {
                ProgressView(value: min(max(progress, 0), 1))
                    .progressViewStyle(.linear)
                    .tint(warning ? Color.orange : BrandPalette.accent)
                    .animation(TokenfieldMotion.meter(reduceMotion: reduceMotion), value: progress)
                    .accessibilityHidden(true)
            }
            if let detail {
                Text(AppLocalization.localize(detail)).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let stamp {
                Text(AppLocalization.localize(stamp)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct WorkspaceQuotaReadout: View {
    let title: String
    let reading: SharedUsageSummary.Codex?
    let now: Date
    var prominent = false

    var body: some View {
        let remaining = reading?.remaining
        let hasReachedReset = reading?.resetsAt.map { $0 <= now } ?? false
        let detail = reading.map { entry in
            guard let reset = entry.resetsAt else { return "预计重置时间待上报" }
            if hasReachedReset { return "已到预计重置时间，待新上报" }
            return "预计重置 \(WorkspaceUsageLabel.time(reset, now: now))"
        }
        let value = remaining.map(WorkspaceUsageLabel.percent)
        return WorkspaceReadout(title: title, value: hasReachedReset ? value.map { "上次 \($0)" } : value,
            detail: detail,
            stamp: reading.map { WorkspaceUsageLabel.observation($0.observedAt, now: now) },
            progress: hasReachedReset ? nil : remaining.map { $0 / 100 },
            prominent: prominent, warning: remaining.map { $0 <= 20 } ?? false)
    }
}

struct WorkspaceBudgetReadout: View {
    let gateway: SharedUsageSummary.Gateway?
    let now: Date
    var showsNextMonth = false

    var body: some View {
        let newCycle = gateway?.nextMonth.map { $0 <= now } ?? false
        let value = gateway.map {
            "¥\(WorkspaceUsageLabel.money($0.deepSeek + $0.claude)) / ¥\($0.limit)"
        }
        return WorkspaceReadout(title: newCycle ? "上月项目预算" : "项目月预算", value: value,
            detail: detail(newCycle: newCycle),
            stamp: gateway.map { WorkspaceUsageLabel.observation($0.observedAt, now: now) },
            progress: newCycle ? nil : gateway.flatMap {
                NativeFormat.progressValue(numerator: $0.deepSeek + $0.claude, denominator: Double($0.limit))
            },
            warning: !newCycle && gateway.map { $0.deepSeek + $0.claude >= Double($0.limit) } == true)
    }

    private func detail(newCycle: Bool) -> String? {
        if newCycle { return "新周期已开始，等待更新" }
        guard showsNextMonth, let nextMonth = gateway?.nextMonth else { return nil }
        var format = Date.FormatStyle.dateTime.month().day().hour().minute()
        format.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
        return "下个周期 \(nextMonth.formatted(format))（台北）"
    }
}

enum WorkspaceUsageLabel {
    static func percent(_ value: Double) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0...1)))
    }

    static func money(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2...4)))
    }

    static func time(_ date: Date, now: Date) -> String {
        let locale = AppLocalization.locale(for: AppLocalization.currentPreference)
        if Calendar.current.isDate(date, inSameDayAs: now) {
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        }
        return date.formatted(Date.FormatStyle().month().day().hour().minute().locale(locale))
    }

    static func observation(_ date: Date, now: Date, staleAfter: TimeInterval = 120) -> String {
        let formattedTime = time(date, now: now)
        let stale = now.timeIntervalSince(date) > staleAfter
        if AppLocalization.isEnglish() {
            return stale ? "Updated \(formattedTime) · Stale" : "Updated \(formattedTime)"
        }
        let stamp = "\(formattedTime) 上报"
        return stale ? stamp + " · 待更新" : stamp
    }
}
