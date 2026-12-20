import SwiftUI
#if os(iOS)
import TokenfieldCore
#endif

private enum PageMetrics {
    static let section: CGFloat = 20
    static let item: CGFloat = 12
    static let ledgerBreakpoint: CGFloat = 700
}

#if os(iOS)
/// One set of independent readings for Home and Quota. A new folder sync
/// does not make a historical measurement fresh.
struct MobileQuotaSummary: View {
    let usage: SharedUsageSummary
    let now: Date
    let lastSync: Date?
    var connected = true
    var open: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var english: Bool { AppLocalization.isEnglish() }
    private var five: SharedUsageSummary.Codex? { connected ? usage.codex : nil }
    private var week: SharedUsageSummary.Codex? { connected ? usage.codexWeekly : nil }
    private var blocked: Bool { available(week) == 0 }
    private var hasReading: Bool { five != nil || week != nil }
    private var columnLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
    }

    private func available(_ reading: SharedUsageSummary.Codex?) -> Double? {
        guard let reading, reading.resetsAt.map({ $0 > now }) ?? true,
              reading.remaining.isFinite, (0...100).contains(reading.remaining) else { return nil }
        return reading.remaining
    }

    private func tint(_ amount: Double?) -> Color {
        guard let amount else { return .secondary }
        return amount <= 20 ? .orange : BrandPalette.accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let header = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            header {
                HStack(spacing: 12) {
                    if hasReading {
                        let top = blocked ? nil : available(five)
                        let bottom = available(week)
                        SplitQuotaArcRing(
                            topProgress: top.map { $0 / 100 }, bottomProgress: bottom.map { $0 / 100 },
                            topTint: tint(top), bottomTint: tint(bottom),
                            size: 42, lineWidth: 4, centerBrand: "codex"
                        )
                        .accessibilityHidden(true)
                    } else {
                        Image(systemName: "chart.bar.doc.horizontal")
                            .font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: hasReading ? "Codex" : (english ? "Usage & budget" : "额度与预算"))
                            .font(.headline).accessibilityAddTraits(.isHeader)
                        Text(verbatim: caption)
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let open {
                    Button(action: open) {
                        Text(verbatim: english ? "View usage" : "查看额度")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("home.codex")
                }
            }
            if hasReading {
                columnLayout {
                    window(five, weekly: false)
                    window(week, weekly: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
    }

    private var caption: String {
        if !connected { return english ? "Connect a Mac in Settings" : "在设置中连接 Mac 同步文件夹" }
        if !hasReading {
            if usage.gateway != nil { return english ? "Project budget synced" : "已同步项目预算" }
            return english ? "Waiting for data from Mac" : "等待 Mac 上报"
        }
        if let weekly = week, let hourly = five, weekly.observedAt == hourly.observedAt {
            return WorkspaceUsageLabel.observation(weekly.observedAt, now: now)
        }
        if let lastSync {
            let time = WorkspaceUsageLabel.time(lastSync, now: now)
            return english ? "Synced \(time)" : "手机同步 \(time)"
        }
        return english ? "Synced from Mac" : "来自 Mac"
    }

    private func window(_ reading: SharedUsageSummary.Codex?, weekly: Bool) -> some View {
        let paused = blocked && !weekly
        let remaining = paused ? nil : available(reading)
        let title = weekly ? (english ? "7d remaining" : "7 天剩余") : (english ? "5h remaining" : "5 小时剩余")
        let prefix = open == nil ? "mobile-usage.codex" : "home.quota"
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(.subheadline).foregroundStyle(.secondary)
            Text(verbatim: remaining.map(WorkspaceUsageLabel.percent) ?? "—")
                .font(.title.weight(.semibold)).monospacedDigit()
                .modifier(NativeNumericFeedback())
            if let remaining {
                ProgressView(value: remaining, total: 100)
                    .tint(tint(remaining))
                    .animation(TokenfieldMotion.meter(reduceMotion: reduceMotion), value: remaining)
                    .accessibilityHidden(true)
            }
            Text(verbatim: detail(reading, paused: paused))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let reading, !paused, week?.observedAt != five?.observedAt {
                Text(verbatim: WorkspaceUsageLabel.observation(reading.observedAt, now: now))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(prefix + (weekly ? ".weekly" : ".five-hour"))
    }

    private func detail(_ reading: SharedUsageSummary.Codex?, paused: Bool) -> String {
        if paused { return english ? "Waiting for weekly reset" : "等待周额度重置" }
        guard let reading else { return english ? "No reading" : "等待上报" }
        guard let reset = reading.resetsAt else { return english ? "Reset time unknown" : "重置时间待上报" }
        guard reset > now else { return english ? "Reset due · awaiting update" : "已到重置时间，待更新" }
        let time = WorkspaceUsageLabel.time(reset, now: now)
        return english ? "Resets \(time)" : "\(time) 重置"
    }
}
#endif

struct LedgerPageLayout<Controls: View, Results: View, Details: View>: View {
    let width: CGFloat
    let title: String
    let subtitle: String?
    let footer: String?
    @ViewBuilder var controls: () -> Controls
    @ViewBuilder var results: () -> Results
    @ViewBuilder var details: () -> Details

    @Environment(\.dynamicTypeSize) private var typeSize

    private var isWide: Bool {
        width >= PageMetrics.ledgerBreakpoint && !typeSize.isAccessibilitySize
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PageMetrics.section) {
            if !title.isEmpty || subtitle != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if !title.isEmpty {
                        Text(LocalizedStringKey(title)).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    }
                    if let subtitle {
                        Text(LocalizedStringKey(subtitle)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }

            let layout = isWide
                ? AnyLayout(HStackLayout(alignment: .top, spacing: PageMetrics.section))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: PageMetrics.section))
            layout {
                VStack(alignment: .leading, spacing: PageMetrics.item) { controls() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(width: isWide ? min(320, width * 0.35) : nil)
                VStack(alignment: .leading, spacing: PageMetrics.item) { results() }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: PageMetrics.item) { details() }
                .frame(maxWidth: .infinity, alignment: .leading)

            if let footer {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
