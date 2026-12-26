#if os(macOS)
import AppKit
import SwiftUI
import FillCore

/// Preview and export always refer to the same completed calculation.
struct WarReportPreview {
    let metrics: WarReportMetrics?
    let options: WarReportOptions
    let revision: Int
    let sourceRevision: Int
    let date: Date

    func matches(_ revision: Int, source: Int) -> Bool {
        self.revision == revision && sourceRevision == source && Calendar.current.isDateInToday(date)
    }
}

struct WarReportStudioView: View {
    @Environment(AppStore.self) private var store
    @Environment(GitHubCardPublisherStore.self) private var publisher
    @Environment(CodexMonitorStore.self) private var codexMonitor
    @Environment(AntigravityMonitorStore.self) private var antigravityMonitor
    @Environment(ClaudeCodeMonitorStore.self) private var claudeCodeMonitor
    @Environment(GeminiCLIMonitorStore.self) private var geminiCLIMonitor
    @Environment(CursorMonitorStore.self) private var cursorMonitor
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @Environment(ThirdPartyAgentPricingStore.self) private var thirdPartyPricing
    @Environment(AgentVisibilityPreferences.self) private var agentVisibility
    @Environment(CodexQuotaHistoryStore.self) private var quotaHistory

    let width: CGFloat
    var height: CGFloat = 500
    let visible: Bool
    let sourceRevision: Int
    @PageIsActive private var isPageActive: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var preview: WarReportPreview?
    @Binding var revision: Int
    let exportFeedback: String?

    private enum PeriodMode: String, Hashable {
        case year
        case month
    }

    @State private var periodMode: PeriodMode = .year
    @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())
    @State private var selectedMonth: Int = Calendar.current.component(.month, from: Date())
    @State private var amountMode: WarReportAmountMode = .shareOnly
    @State private var didSeedInitialState = false
    @State private var signature = ""
    @State private var selectedAppearance: WarReportAppearance?

    private var appearance: WarReportAppearance {
        selectedAppearance ?? (scheme == .dark ? .dark : .light)
    }

    private var enabledBuiltInSources: [GitHubCardSource] {
        GitHubCardSource.allCases.filter { src in
            switch src {
            case .claudeCode: return agentVisibility.isEnabled(.claudeCode)
            case .codex: return agentVisibility.isEnabled(.codex)
            case .geminiCLI: return agentVisibility.isEnabled(.geminiCLI)
            case .cursor: return agentVisibility.isEnabled(.cursor)
            case .antigravity: return agentVisibility.isEnabled(.antigravity)
            }
        }
    }

    private var enabledThirdPartyReports: [AgentBridgeReport] {
        agentBridge.reports
            .filter { agentVisibility.isEnabled($0.source) }
            .map { $0.withDisplayName(agentVisibility.displayName(for: $0.source)) }
    }

    private var enabledThirdPartyAgents: [GitHubCardThirdPartyAgent] {
        let enabledDiscovered = agentBridge.discoveredAgents
            .filter { agentVisibility.isEnabled($0.source) }
            .map { agent -> DiscoveredThirdPartyAgent in
                var copy = agent
                copy.displayName = agentVisibility.displayName(for: agent.source)
                return copy
            }
        return publisher.availableThirdPartyAgents(from: enabledThirdPartyReports, discovered: enabledDiscovered)
    }

    private var currentPeriod: WarReportPeriod {
        switch periodMode {
        case .year: return .year(selectedYear)
        case .month: return .month(year: selectedYear, month: selectedMonth)
        }
    }

    private var reportLanguage: GitHubCardLanguage {
        locale.language.languageCode?.identifier == "en" ? .en : .zhHans
    }

    private var currentOptions: WarReportOptions {
        WarReportOptions(
            period: currentPeriod,
            currency: store.settings.effectiveDisplayCurrency,
            amountMode: amountMode,
            includedBuiltInSources: Set(enabledBuiltInSources),
            includedThirdPartyIDs: Set(enabledThirdPartyAgents.map(\.id)),
            showSelectionScopeFootnote: false,
            showEverydayComparison: false,
            customTitle: nil,
            signature: signature.isEmpty ? nil : signature,
            hiddenTagIDs: Set(WarReportFactTag.Kind.allCases.map(\.rawValue)),
            appearance: appearance,
            theme: .automatic,
            language: reportLanguage
        )
    }

    var body: some View {
        let split = InstrumentMetrics.splitWidths(total: width, inspectorFraction: 0.36, minInspector: 300, maxInspector: 390)
        HStack(alignment: .top, spacing: InstrumentMetrics.splitGap) {
            previewColumn
                .frame(width: split.stage, height: height, alignment: .topLeading)
            controlsColumn
                .frame(width: split.inspector, height: height, alignment: .topLeading)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .animation(FillMotion.selection(reduceMotion: reduceMotion), value: amountMode)
        .onAppear {
            didSeedInitialState = true
            recomputeMetrics()
        }
        .pageTask(id: visible ? revision : nil) {
            guard visible else { return }
            let requested = revision
            if preview?.matches(requested, source: sourceRevision) == true, preview?.options == currentOptions { return }
            do { try await Task.sleep(for: .milliseconds(45)) } catch { return }
            guard didSeedInitialState, requested == revision, !Task.isCancelled else { return }
            await updatePreview(for: requested)
        }
        .onChange(of: currentOptions) { _, _ in recomputeMetrics() }
        .onChange(of: sourceRevision) { _, _ in recomputeMetrics() }
        .onChange(of: enabledBuiltInSources) { _, _ in recomputeMetrics() }
        .onChange(of: quotaHistory.historyRevision) { _, _ in recomputeMetrics() }
        .onChange(of: enabledThirdPartyAgents) { _, _ in recomputeMetrics() }
    }

    // MARK: - Single Flat Controls Panel (Zero Tabs, Zero Clutter)

    private var controlsColumn: some View {
        VStack(alignment: .leading, spacing: FillDesignTokens.space5) {
            VStack(alignment: .leading, spacing: 8) {
                Text("战报周期")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                CohesiveSegmentedBar(
                    items: [.init(PeriodMode.year, "年度战报"), .init(.month, "月度战报")],
                    selection: $periodMode,
                    expandsHorizontally: true,
                    label: "统计周期",
                    compact: true
                )
                .accessibilityIdentifier("share.report.period")

                HStack(spacing: 10) {
                    Picker("年份", selection: $selectedYear) {
                        ForEach((2025...max(2027, Calendar.current.component(.year, from: Date()))).reversed(), id: \.self) { yr in
                            Text(verbatim: String(yr)).tag(yr)
                        }
                    }
                    .pickerStyle(.menu)

                    if periodMode == .month {
                        Picker("月份", selection: $selectedMonth) {
                            ForEach(1...12, id: \.self) { m in
                                Text(verbatim: reportLanguage == .en ? String(m) : "\(m) 月").tag(m)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    Spacer(minLength: 0)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("卡片外观")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                CohesiveSegmentedBar(
                    items: [
                        .init(WarReportAppearance.light, title: "浅色", symbol: "sun.max"),
                        .init(WarReportAppearance.dark, title: "深色", symbol: "moon")
                    ],
                    selection: Binding(get: { appearance }, set: { selectedAppearance = $0 }),
                    expandsHorizontally: true,
                    label: "卡片外观",
                    compact: true
                )
            }

            Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("显示估算金额")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(BrandPalette.ink)
                    Text("按 \(store.settings.effectiveDisplayCurrency.code) 估算，关闭后仅显示占比")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Toggle("显示估算金额", isOn: Binding(
                    get: { amountMode == .showAmount },
                    set: { amountMode = $0 ? .showAmount : .shareOnly }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

            VStack(alignment: .leading, spacing: 7) {
                Text("底部署名（选填）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("写一句留给自己的话", text: $signature)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: signature) { _, next in
                        if next.count > WarReportOptions.maxSignatureLength {
                            signature = String(next.prefix(WarReportOptions.maxSignatureLength))
                        }
                    }
            }

            Spacer(minLength: 0)

            Text("已自动汇总当前启用的 \(enabledBuiltInSources.count + enabledThirdPartyAgents.count) 项本地 Agent 记录。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(FillDesignTokens.space5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { InspectorSurface(radius: InstrumentMetrics.stageRadius) }
    }

    // MARK: - Preview

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("战报预览").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                Spacer(minLength: 8)
                Text(verbatim: exportFeedback ?? "1080 × 1350 PNG")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }

            GeometryReader { proxy in
                let availW = max(120, proxy.size.width - 8)
                let availH = max(120, proxy.size.height - 8)
                ZStack {
                    if let preview, let metrics = preview.metrics {
                        let shownOptions = preview.options
                        let scale = min(availW / WarReportCardView.logicalWidth, availH / WarReportCardView.logicalHeight)
                        let previewWidth = WarReportCardView.logicalWidth * scale
                        let previewHeight = WarReportCardView.logicalHeight * scale

                        ZStack(alignment: .topLeading) {
                            WarReportCardView(metrics: metrics, options: shownOptions)
                                .contentTransition(.opacity)
                                .id(shownOptions.period)
                                .transition(FillMotion.contentSwap(reduceMotion: reduceMotion))
                        }
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: previewWidth, height: previewHeight, alignment: .topLeading)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(BrandPalette.ink.opacity(0.09), lineWidth: 0.75)
                        }
                        .shadow(color: .black.opacity(0.07), radius: 6, y: 3)
                    } else if preview?.matches(revision, source: sourceRevision) != true {
                        ProgressView("正在汇总用量")
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "chart.bar.doc.horizontal")
                                .font(.system(size: 28)).foregroundStyle(.secondary)
                            Text("所选周期暂无 Token 记录")
                                .font(.callout.weight(.semibold))
                            Text("切换年份或月份后将自动汇总。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(FillDesignTokens.space5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { ReadingSurface(radius: InstrumentMetrics.stageRadius, emphasized: true) }
    }

    private func recomputeMetrics() { revision &+= 1 }

    @MainActor
    private func updatePreview(for requested: Int) async {
        let now = Date()
        let cal = Calendar.current
        let input = GitHubCardAggregationInput(
            codexSnapshot: codexMonitor.snapshot,
            antigravitySnapshot: antigravityMonitor.snapshot,
            claudeCodeSnapshot: claudeCodeMonitor.snapshot,
            geminiCLISnapshot: geminiCLIMonitor.snapshot,
            cursorSnapshot: cursorMonitor.snapshot,
            thirdPartyReports: enabledThirdPartyReports,
            thirdPartyPricing: thirdPartyPricing.configs,
            catalog: store.catalog,
            settings: store.settings
        )
        let previous = publisher.cachedDeviceLedger
        let others = publisher.cachedOtherLedgers
        let options = currentOptions
        let builtIn = enabledBuiltInSources
        let thirdParty = enabledThirdPartyAgents
        let observations = quotaHistory.observations
        let worker = Task.detached(priority: .userInitiated) { () -> WarReportMetrics? in
            guard !Task.isCancelled else { return nil }
            let fresh = GitHubCardAggregator.aggregate(input: input, now: now, calendar: cal)
            guard !Task.isCancelled else { return nil }
            let device = GitHubCardLedger.upsert(existing: previous, updates: fresh)
            let records = others.isEmpty ? device : GitHubCardLedger.mergeAcrossDevices([device] + others)
            guard !Task.isCancelled else { return nil }
            return WarReportCalculator.compute(
                records: records, availableBuiltIn: builtIn, availableThirdParty: thirdParty,
                observations: observations, settings: input.settings,
                options: options, calendar: cal, now: now
            )
        }
        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: { worker.cancel() }
        guard visible, isPageActive, !Task.isCancelled, requested == revision, currentOptions == options else { return }
        withAnimation(FillMotion.page(reduceMotion: reduceMotion)) {
            preview = .init(metrics: result, options: options, revision: requested, sourceRevision: sourceRevision, date: now)
        }
    }
}
#endif
