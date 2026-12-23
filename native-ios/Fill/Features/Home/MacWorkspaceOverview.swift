#if os(macOS)
import SwiftUI
import FillCore

// MARK: - Agent rows and details

struct OverviewMetricSlot: Equatable {
    let label: String
    let value: String
    let detail: String?
    let warning: Bool
}

struct OverviewAgentCardModel: Identifiable {
    let source: DevTaskSource
    let displayName: String
    let isConnected: Bool
    let isActive: Bool
    let needsAttention: Bool
    let statusBadge: String
    let statusDetail: String?
    var activeStageLabel: String? = nil
    var activeStageSymbol: String? = nil
    var activeStepCount: Int = 0
    var activeStartedAt: Date? = nil
    let firstRemainingFraction: Double?
    let secondRemainingFraction: Double?
    let primarySlot: OverviewMetricSlot
    let secondarySlot: OverviewMetricSlot?
    var antigravityReport: AntigravityQuotaReport? = nil
    var usageSummary: String? = nil
    let stamp: String?
    var accountCount: Int = 0

    var id: String { source.rawValue }
}

// MARK: - Unified Adaptive Palette

private struct OverviewPalette {
    let dark: Bool
    let high: Bool

    init(_ scheme: ColorScheme, _ contrast: ColorSchemeContrast) {
        dark = scheme == .dark
        high = contrast == .increased
    }

    var accent: Color { BrandPalette.accent }
    var warning: Color { BrandPalette.warning }
    var hairline: Color { BrandPalette.hairline(increasedContrast: high) }
}

// MARK: - Expanded agent detail

private struct OverviewAgentCard: View {
    let item: OverviewAgentCardModel
    let now: Date
    let onOpenQuota: () -> Void
    let onFocusHost: () -> Void
    let onManageMultiAccounts: (DevTaskSource) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var metricSize: CGFloat = 30
    @State private var isHovered = false

    var body: some View {
        let p = OverviewPalette(scheme, contrast)
        let tone: Color = item.needsAttention ? p.warning : (item.isActive ? BrandPalette.ink : Color.secondary)

        VStack(alignment: .leading, spacing: 16) {
            // Top Bar: Agent Name + Live Dot + Action
            HStack(alignment: .center, spacing: 10) {
                ToolMark(id: GitHubCardSource(devTaskSource: item.source)?.rawValue ?? item.id, size: 30)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: item.displayName)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        ContinuumPulseDot(color: tone, active: item.isActive, dotSize: 6)
                    }
                    Text(verbatim: AppLocalization.localize(item.statusBadge))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(item.needsAttention ? p.warning : .secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if item.isActive && !item.source.isThirdParty {
                    if item.needsAttention {
                        Button(action: onFocusHost) {
                            HStack(spacing: 3) {
                                Text("去处理")
                                Image(systemName: "arrow.up.forward")
                                    .font(.caption2.weight(.bold))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(p.warning)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(p.warning.opacity(p.dark ? 0.14 : 0.11), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(p.warning.opacity(0.34), lineWidth: 1)
                            }
                        }
                        .buttonStyle(WorkspacePressStyle())
                    } else {
                        Button(action: onFocusHost) {
                            HStack(spacing: 3) {
                                Text("切到窗口")
                                Image(systemName: "arrow.up.forward")
                                    .font(.caption2.weight(.semibold))
                            }
                        }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    }
                } else {
                    Button(action: onOpenQuota) {
                        HStack(spacing: 3) {
                            Text("详情")
                            Image(systemName: "arrow.up.right")
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                }
            }

            if let report = item.antigravityReport {
                AntigravityQuotaPanel(report: report, mode: .embedded)
            } else {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    metricSummary(palette: p)
                    Spacer(minLength: 0)
                }
            }

            if let usageSummary = item.usageSummary {
                Text(AppLocalization.localize(usageSummary))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if item.accountCount > 1 {
                Button { onManageMultiAccounts(item.source) } label: {
                    Label("查看 \(item.accountCount) 个账号", systemImage: "person.2")
                        .font(.callout)
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
            }

            // Footer: Live Stage Telemetry Pill or Stamp (replaces meaningless bouncing bars)
            if let statusDetail = item.statusDetail, !statusDetail.isEmpty {
                HStack(spacing: 8) {
                    if item.isActive, let stageLabel = item.activeStageLabel {
                        LiveStageCompactBadge(
                            label: stageLabel,
                            symbol: item.activeStageSymbol ?? (item.needsAttention ? "exclamationmark.triangle.fill" : "bolt.fill"),
                            tone: tone,
                            startedAt: item.activeStartedAt,
                            stepCount: item.activeStepCount
                        )
                    }
                    Text(AppLocalization.localize(statusDetail))
                        .font(.caption)
                        .foregroundStyle(item.needsAttention ? p.warning : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let stamp = item.stamp, !stamp.isEmpty {
                        Text(AppLocalization.localize(stamp))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 2)
            } else if let stamp = item.stamp, !stamp.isEmpty {
                HStack {
                    Spacer()
                    Text(AppLocalization.localize(stamp))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? 0.025 : 0))
        )
        .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.agent.\(item.source.rawValue)")
    }

    private func metricSummary(palette p: OverviewPalette) -> some View {
        HStack(alignment: .center, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                metricColumn(item.primarySlot, level: item.firstRemainingFraction, palette: p)
                    .overlay(alignment: .trailing) {
                        if item.secondarySlot != nil {
                            Rectangle()
                                .fill(p.hairline)
                                .frame(width: 1)
                                .padding(.vertical, 4)
                                .offset(x: 8)
                                .accessibilityHidden(true)
                        }
                    }
                if let secondary = item.secondarySlot {
                    metricColumn(secondary, level: item.secondRemainingFraction, palette: p)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
    }

    private func metricColumn(_ slot: OverviewMetricSlot, level: Double?, palette p: OverviewPalette) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: AppLocalization.localize(slot.label))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(spacing: 7) {
                if let level { FillMark(remaining: level * 100).frame(width: 27, height: 27) }
                renderedValue(slot.value, warning: slot.warning, palette: p)
            }

            if let level {
                CapsuleQuotaMeter(remaining: level * 100)
                    .padding(.top, 2)
            }

            if let detail = slot.detail, !detail.isEmpty {
                Text(verbatim: AppLocalization.localize(detail))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func renderedValue(_ raw: String, warning: Bool, palette p: OverviewPalette) -> some View {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let num = trimmed.hasSuffix("%") ? String(trimmed.dropLast()) : ""
        if !num.isEmpty, num.allSatisfy({ $0.isNumber || $0 == "." }) {
            (
                Text(verbatim: num)
                    .font(.system(size: metricSize, weight: .bold, design: .default))
                    .tracking(-0.6)
                    .foregroundStyle(warning ? p.warning : Color.primary)
                + Text(verbatim: "%")
                    .font(.system(size: metricSize * 0.48, weight: .semibold, design: .default))
                    .foregroundStyle(warning ? p.warning.opacity(0.78) : Color.secondary)
            )
            .monospacedDigit()
            .modifier(NativeNumericFeedback())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        } else {
            Text(verbatim: AppLocalization.localize(trimmed))
                .font(.system(size: metricSize * 0.78, weight: .bold, design: .default))
                .monospacedDigit()
                .modifier(NativeNumericFeedback())
                .foregroundStyle(warning ? p.warning : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

// MARK: - Redesigned Multi-Agent Overview Bento Deck (macOS 26/27 Liquid Glass)

struct MacWorkspaceOverview: View {
    let width: CGFloat
    let agentCards: [OverviewAgentCardModel]
    let heatmapObservations: [CodexQuotaObservation]
    let heatmapUsages: [Usage]
    let now: Date
    let liveActiveCount: Int
    let liveStatus: String
    let liveDetail: String?
    let liveActive: Bool
    let liveNeedsAttention: Bool
    var liveActivityKind: CodexActivity.Kind? = nil
    var liveStepCount: Int = 0
    var liveStartedAt: Date? = nil
    let primaryActiveSource: DevTaskSource?
    var auditBannerReport: AgentDataAuditReport? = nil
    var onInspectAudit: (() -> Void)? = nil
    var onDismissAudit: (() -> Void)? = nil
    var onManageMultiAccounts: (DevTaskSource) -> Void = { _ in }
    let onOpenQuota: () -> Void
    let onOpenTrends: (() -> Void)?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var expandedSource: String?
    @State private var hoveredSource: String?
    @State private var showLongRange = false

    private func readout(_ metric: OverviewMetricSlot, level: Double?) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(verbatim: metric.label).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                if let level { FillMark(remaining: level * 100).frame(width: 18, height: 18) }
                Text(verbatim: metric.value).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(metric.warning ? BrandPalette.warning : BrandPalette.ink)
                    .lineLimit(1).minimumScaleFactor(0.78)
            }
        }
        .frame(width: width < 630 ? 86 : 120, alignment: .trailing)
    }

    private func sourceRow(_ item: OverviewAgentCardModel) -> some View {
        let isOpen = expandedSource == item.id
        let isHovered = hoveredSource == item.id
        return Button {
            withAnimation(FillMotion.panel(reduceMotion: reduceMotion)) {
                expandedSource = isOpen ? nil : item.id
            }
        } label: {
            HStack(spacing: 14) {
                ToolMark(id: item.id, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: item.displayName).font(.body.weight(.medium)).lineLimit(1)
                        .foregroundStyle(BrandPalette.ink).help(item.displayName)
                    Text(verbatim: AppLocalization.localize(item.statusBadge))
                        .font(.callout).foregroundStyle(item.needsAttention ? BrandPalette.warning : .secondary).lineLimit(1)
                }
                Spacer(minLength: 3)
                if !isOpen, let report = item.antigravityReport {
                    AntigravityQuotaPanel(report: report, mode: .row)
                        .frame(maxWidth: width < 680 ? 312 : 430, alignment: .trailing)
                } else if !isOpen && (item.isConnected || item.isActive) {
                    readout(item.primarySlot, level: item.firstRemainingFraction)
                    if let second = item.secondarySlot { readout(second, level: item.secondRemainingFraction) }
                }
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary).frame(width: 12)
            }
            .padding(.vertical, 12).padding(.horizontal, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.025 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkspacePressStyle())
        .onHover { over in
            if over { hoveredSource = item.id } else if hoveredSource == item.id { hoveredSource = nil }
        }
        .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: isHovered)
        .accessibilityIdentifier("overview.agent." + item.id)
        .accessibilityValue(isOpen ? "已展开" : "已折叠")
    }

    private var primaryRemaining: Double? {
        for card in agentCards {
            if let report = card.antigravityReport {
                let state = report.at(now)
                if let val = state.pools.compactMap({ $0.fiveHour.current?.remaining ?? $0.weekly.current?.remaining }).min() {
                    return val
                }
            }
            if let f = card.firstRemainingFraction {
                return f * 100
            }
            if let s = card.secondRemainingFraction {
                return s * 100
            }
        }
        return nil
    }

    private var livingVesselHeroCard: some View {
        let connectedCount = agentCards.filter(\.isConnected).count
        let pct = primaryRemaining
        let low = (pct ?? 100) <= 20
        let statusTone: Color = liveNeedsAttention || low
            ? BrandPalette.warning
            : BrandPalette.studioSky
        let statusText: String = {
            if liveNeedsAttention { return "等待处理" }
            if low { return "余量偏低" }
            if liveActive { return "运行中" }
            if pct != nil { return "状态良好" }
            return connectedCount > 0 ? "只读就绪" : "待连接"
        }()
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: liveNeedsAttention ? "exclamationmark.triangle.fill" : "drop.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(statusTone)
                Text("算力水位")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(statusTone)
                Spacer(minLength: 4)
                Text("\(connectedCount) 项来源")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let pct {
                            Text(verbatim: "\(Int(pct.rounded()))")
                                .font(.system(size: 36, weight: .medium, design: .default))
                                .monospacedDigit()
                                .foregroundStyle(low ? BrandPalette.warning : BrandPalette.ink)
                            Text("%")
                                .font(.system(size: 16, weight: .regular))
                                .foregroundStyle(.secondary)
                        } else {
                            Text(verbatim: "\(connectedCount)")
                                .font(.system(size: 34, weight: .medium, design: .default))
                                .monospacedDigit()
                                .foregroundStyle(BrandPalette.ink)
                            Text("来源")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(statusText)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(liveNeedsAttention || low ? BrandPalette.warning : .secondary)
                }
                Spacer(minLength: 4)
                // Fill's authentic official logo elevated into a serene living water gauge
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    (low ? BrandPalette.warning : BrandPalette.studioSky).opacity(scheme == .dark ? 0.16 : 0.10),
                                    .clear
                                ],
                                center: .center,
                                startRadius: 6,
                                endRadius: 42
                            )
                        )
                        .frame(width: 78, height: 78)
                    FillMark(remaining: pct)
                        .foregroundStyle(low ? BrandPalette.warning : BrandPalette.brandInk)
                        .frame(width: 54, height: 54)
                }
            }

            Text(liveActive ? AppLocalization.localize(liveDetail ?? liveStatus) : "各项指标正常 · 本地只读监测")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { ReadingSurface(radius: 18, emphasized: true) }
    }

    /// Above-the-fold Mole-Status / Yado-inspired harmonious 3-tile Bento deck (zero redundant page title above!).
    @ViewBuilder
    private var liveQuotaBentoStrip: some View {
        let quotaCards = agentCards.filter {
            $0.antigravityReport != nil || $0.firstRemainingFraction != nil || $0.secondRemainingFraction != nil
        }
        let compact = width < 780
        let layout = compact ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 14))
        layout {
            livingVesselHeroCard
            ForEach(quotaCards.prefix(2)) { card in
                liveQuotaTile(card)
            }
        }
    }

    private func liveQuotaTile(_ card: OverviewAgentCardModel) -> some View {
        let cardRemaining: Double? = {
            if let report = card.antigravityReport {
                return report.at(now).pools.compactMap { $0.fiveHour.current?.remaining }.min()
            }
            if let f = card.firstRemainingFraction { return f * 100 }
            if let s = card.secondRemainingFraction { return s * 100 }
            return nil
        }()
        let lowQuota = (cardRemaining ?? 100) <= 20
        let tileAccent: Color = card.needsAttention || lowQuota
            ? BrandPalette.warning
            : (card.source == .codex ? BrandPalette.studioAmber : BrandPalette.studioSky)

        return Button {
            withAnimation(FillMotion.panel(reduceMotion: reduceMotion)) {
                expandedSource = expandedSource == card.id ? nil : card.id
            }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    ToolMark(id: card.id, size: 19)
                    Text(verbatim: card.displayName)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(BrandPalette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(verbatim: AppLocalization.localize(card.needsAttention ? "待处理" : card.statusBadge))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(card.needsAttention ? BrandPalette.warning : .secondary)
                        .lineLimit(1)
                }

                if let report = card.antigravityReport {
                    let state = report.at(now)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(state.pools.prefix(2)) { pool in
                            let five = pool.fiveHour.current?.remaining
                            let week = pool.weekly.current?.remaining
                            let low = (five ?? 100) <= 20 || (week ?? 100) <= 20
                            let barColor = low ? BrandPalette.warning : (pool.family == .gemini ? BrandPalette.studioSky : BrandPalette.studioSage)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(verbatim: pool.title)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(verbatim: five.map { "\(Int($0.rounded())) %" } ?? "—")
                                        .font(.system(size: 16, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(low ? BrandPalette.warning : BrandPalette.ink)
                                    if let week {
                                        Text("7天 \(Int(week.rounded()))%")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                tintedQuotaRail(remaining: five, color: barColor)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    Text(card.usageSummary.map(AppLocalization.localize) ?? "5 小时与 7 天双池监测")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    let primaryVal = card.firstRemainingFraction ?? card.secondRemainingFraction
                    let displaySlot = card.firstRemainingFraction != nil ? card.primarySlot : (card.secondarySlot ?? card.primarySlot)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            if let primaryVal {
                                Text(verbatim: "\(Int((primaryVal * 100).rounded()))")
                                    .font(.system(size: 34, weight: .medium, design: .default))
                                    .monospacedDigit()
                                    .foregroundStyle(lowQuota ? BrandPalette.warning : BrandPalette.ink)
                                Text("%")
                                    .font(.system(size: 15, weight: .regular))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(verbatim: AppLocalization.localize(displaySlot.value))
                                    .font(.system(size: 26, weight: .medium, design: .default))
                                    .monospacedDigit()
                                    .foregroundStyle(displaySlot.warning ? BrandPalette.warning : BrandPalette.ink)
                            }
                            Spacer(minLength: 4)
                            Text(verbatim: AppLocalization.localize(displaySlot.label))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        tintedQuotaRail(remaining: primaryVal.map { $0 * 100 }, color: tileAccent)
                    }
                    Spacer(minLength: 0)
                    Text(verbatim: AppLocalization.localize(displaySlot.detail ?? "等待下一次额度上报"))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { ReadingSurface(radius: 18, emphasized: card.isActive || card.needsAttention) }
            .overlay {
                if card.needsAttention {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(BrandPalette.warning.opacity(0.42), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(WorkspacePressStyle())
    }

    private func tintedQuotaRail(remaining: Double?, color: Color) -> some View {
        let clamped = remaining.flatMap { $0.isFinite ? min(max($0, 0), 100) : nil }
        return GeometryReader { proxy in
            let fraction = CGFloat((clamped ?? 0) / 100.0)
            let fillW = clamped == nil ? 0 : (fraction > 0 ? min(proxy.size.width, max(6, proxy.size.width * fraction)) : 0)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(scheme == .dark ? 0.08 : 0.065))
                if clamped != nil && fillW > 0 {
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [color.opacity(0.82), color],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: fillW)
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    var body: some View {
        let hairlineColor = BrandPalette.hairline(increasedContrast: contrast == .increased)
        VStack(alignment: .leading, spacing: 16) {
            if !ModuleLibrary.shared.needsQuotas {
                ModuleLibraryButton(introduction: true).padding(.vertical, 8)
                Rectangle().fill(hairlineColor).frame(height: 1)
            }
            if ModuleLibrary.shared.spending { SharedUsageNotices() }

            if let auditBannerReport, auditBannerReport.hasIssues, let onInspectAudit, let onDismissAudit {
                DataTransparencyOverviewBanner(
                    report: auditBannerReport,
                    onInspect: onInspectAudit,
                    onDismiss: onDismissAudit
                )
            }

            if ModuleLibrary.shared.activity && liveActive {
                liveStrip
            }

            if ModuleLibrary.shared.needsQuotas {
                liveQuotaBentoStrip
            }

            OverviewHistory(now: now, width: width, onOpen: onOpenQuota)

            if ModuleLibrary.shared.needsQuotas && !agentCards.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Rectangle().fill(hairlineColor).frame(height: 1)
                    HStack {
                        Text("Agent 状态").font(ReadingType.section).foregroundStyle(BrandPalette.ink)
                        Spacer()
                        if ModuleLibrary.shared.activity {
                            Button(action: onOpenQuota) {
                                HStack(spacing: 4) {
                                    Text("查看活动")
                                    Image(systemName: "arrow.up.right").font(.caption)
                                }.font(.callout.weight(.medium))
                            }
                            .buttonStyle(WorkspacePressStyle()).foregroundStyle(Color.primary.opacity(0.76))
                        }
                    }.padding(.top, 18).padding(.bottom, 10)
                    ForEach(agentCards) { card in
                        Rectangle().fill(hairlineColor).frame(height: 1)
                        sourceRow(card)
                        if expandedSource == card.id {
                            OverviewAgentCard(
                                item: card,
                                now: now,
                                onOpenQuota: onOpenQuota,
                                onFocusHost: {
                                    if !HostAppActivator.activate(source: card.source) {
                                        onOpenQuota()
                                    }
                                },
                                onManageMultiAccounts: onManageMultiAccounts
                            )
                            .padding(.bottom, 8)
                            .transition(FillMotion.contentSwap(reduceMotion: reduceMotion))
                        }
                    }
                    Rectangle().fill(hairlineColor).frame(height: 1)
                }
            }

            DisclosureGroup("过去 12 周", isExpanded: $showLongRange) {
            ActivityHeatmapCard(
                observations: heatmapObservations,
                usages: heatmapUsages,
                now: now,
                showHourlyDistribution: true,
                title: "近 12 周消耗热力图",
                onOpenTrends: onOpenTrends
            )
            }
        }
        .animation(FillMotion.panel(reduceMotion: reduceMotion), value: showLongRange)
        .frame(width: width, alignment: .topLeading)
    }

    private var liveStrip: some View {
        let p = OverviewPalette(scheme, contrast)
        let tone = liveNeedsAttention ? p.warning : BrandPalette.ink

        return HStack(spacing: 12) {
            ContinuumPulseDot(color: tone, active: true, dotSize: 7)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(AppLocalization.localize(liveStatus))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(liveNeedsAttention ? p.warning : .primary)
                    if liveActiveCount > 1 {
                        Text("· \(liveActiveCount) 项任务并行")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(liveNeedsAttention ? p.warning : .secondary)
                    }
                }
                if let liveDetail, !liveDetail.isEmpty {
                    Text(AppLocalization.localize(liveDetail))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 10)

            LiveExecutionStageStrip(
                currentStage: Self.resolveStage(kind: liveActivityKind, needsAttention: liveNeedsAttention),
                needsAttention: liveNeedsAttention,
                stepCount: liveStepCount,
                startedAt: liveStartedAt,
                compact: true
            )

            if let source = primaryActiveSource, !source.isThirdParty {
                Button {
                    if !HostAppActivator.activate(source: source) {
                        onOpenQuota()
                    }
                } label: {
                    Label(liveNeedsAttention ? "立即审批" : "切到窗口", systemImage: "arrow.up.forward")
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
            }

            Button(action: onOpenQuota) {
                Label("实时看板", systemImage: "waveform.path.ecg")
            }
            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
            .accessibilityIdentifier("home.live-progress")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            if liveNeedsAttention {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(p.warning.opacity(p.dark ? 0.13 : 0.11))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    liveNeedsAttention ? p.warning.opacity(0.34) : p.hairline,
                    lineWidth: 1
                )
        }
    }

    private static func resolveStage(kind: CodexActivity.Kind?, needsAttention: Bool) -> LiveExecutionStageStrip.Stage {
        if needsAttention { return .review }
        switch kind {
        case .fileChange: return .edit
        case .command, .tool: return .execute
        case .message, .completed: return .review
        default: return .analyze
        }
    }
}

// MARK: - Empty ledger

struct MacEmptyLedger: View {
    let onAdd: () -> Void

    var body: some View {
        ContinuumCard(padding: 22, cornerRadius: 18) {
            HStack(alignment: .center, spacing: 16) {
                WorkspaceVesselEmblem(page: 1, size: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text("还没有订阅与余额记录")
                        .font(.headline)
                        .foregroundStyle(BrandPalette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("添加常用的 AI 订阅或按量余额，随时掌握本月支出与下次续费日期。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                addButton
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var addButton: some View {
        Button(action: onAdd) {
            Label("添加服务", systemImage: "plus")
        }
        .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
        .accessibilityIdentifier("home.empty-add-account")
    }
}
#endif
