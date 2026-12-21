#if os(macOS)
import AppKit
import SwiftUI
import FillCore

/// Annual and monthly report editor.
/// Mounted inside the existing Share / GitHub Card page via a top segmented switch (no new sidebar tab).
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
    @Environment(ExchangeRateStore.self) private var exchangeRates

    let width: CGFloat
    let visible: Bool
    let sourceRevision: Int
    @PageIsActive private var isPageActive: Bool
    @State private var renderedRevision: Int?
    @State private var renderedAt: Date?

    private enum PeriodMode: String, Hashable {
        case year
        case month
    }

    private enum CurrencyTab: Hashable {
        case cny, usd, custom
    }

    @State private var editingAgents = false
    @State private var editingSignature = false
    @State private var periodMode: PeriodMode = .year
    @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())
    @State private var selectedMonth: Int = Calendar.current.component(.month, from: Date())
    @State private var amountMode: WarReportAmountMode = .shareOnly
    @State private var currency: DisplayCurrency = .cny
    @State private var didSeedInitialState = false
    @State private var includedBuiltIn: Set<GitHubCardSource> = Set(GitHubCardSource.allCases)
    @State private var includedThirdParty: Set<String> = []
    @State private var showScopeFootnote = true
    @State private var customTitle = ""
    @State private var signature = ""
    @State private var hiddenTagIDs: Set<String> = []
    @State private var accent: WarReportAccentPreset = .ocean
    @State private var appearance: WarReportAppearance = .dark
    @AppStorage("war-report.theme.v1") private var theme: ShareCardTheme = .automatic

    @State private var showingCustomCurrencySheet = false
    @State private var revision = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var computedMetrics: WarReportMetrics?
    @State private var computedOptions: WarReportOptions?
    @State private var exportFeedback: String?
    @State private var shareAnchorView: NSView?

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

    private var currentOptions: WarReportOptions {
        WarReportOptions(
            period: currentPeriod,
            currency: currency,
            amountMode: amountMode,
            includedBuiltInSources: includedBuiltIn,
            includedThirdPartyIDs: includedThirdParty,
            showSelectionScopeFootnote: showScopeFootnote,
            customTitle: customTitle.isEmpty ? nil : customTitle,
            signature: signature.isEmpty ? nil : signature,
            hiddenTagIDs: hiddenTagIDs,
            accent: accent,
            appearance: appearance,
            theme: theme
        )
    }

    private var selectedCurrencyTab: CurrencyTab {
        if currency.code == "CNY" { return .cny }
        if currency.code == "USD" { return .usd }
        return .custom
    }

    var body: some View {
        let wide = width >= 770
        Group {
            if wide {
                HStack(alignment: .top, spacing: 20) {
                    previewColumn
                        .frame(maxWidth: .infinity, alignment: .top)
                    controlsColumn
                        .frame(width: min(405, width * 0.47), alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    previewColumn
                    controlsColumn
                }
            }
        }
        .animation(FillMotion.selection(reduceMotion: reduceMotion), value: amountMode)
        .animation(FillMotion.panel(reduceMotion: reduceMotion), value: editingAgents)
        .animation(FillMotion.panel(reduceMotion: reduceMotion), value: editingSignature)
        .onAppear {
            seedInitialSelectionsIfNeeded()
            recomputeMetrics()
        }
        .pageTask(id: visible ? revision : nil) {
            guard visible else { return }
            let requested = revision
            if requested == renderedRevision, let renderedAt, Calendar.current.isDateInToday(renderedAt) { return }
            do { try await Task.sleep(for: .milliseconds(45)) } catch { return }
            guard didSeedInitialState, requested == revision, !Task.isCancelled else { return }
            await updatePreview(for: requested)
        }
        .onChange(of: currentOptions) { _, _ in recomputeMetrics() }
        .onChange(of: sourceRevision) { _, _ in recomputeMetrics() }
        .onChange(of: enabledBuiltInSources) { _, _ in recomputeMetrics() }
        .onChange(of: quotaHistory.historyRevision) { _, _ in recomputeMetrics() }
        .onChange(of: enabledThirdPartyAgents) { _, agents in
            includedThirdParty.formIntersection(agents.map(\.id))
            recomputeMetrics()
        }
        .workspaceSheet(isPresented: $showingCustomCurrencySheet) {
            CustomDisplayCurrencySheet(
                initialCurrency: currency.isPrimaryBuiltIn ? DisplayCurrency(code: "EUR", symbol: "€") : currency,
                settings: store.settings
            ) { chosen, manualRate in
                if let manualRate {
                    _ = store.setCustomDisplayCurrency(chosen, manualRatePerUSD: manualRate)
                }
                currency = chosen
                if manualRate == nil && chosen.isFrankfurterSupported && !Finance.hasRate(for: chosen.code, settings: store.settings) {
                    Task { await exchangeRates.refreshAllRatesIfNeeded(force: true, apply: store.applyExchangeRateTable) }
                }
            }
        }
    }

    // MARK: - Report options

    private var controlsColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1. Period & Privacy
            ContinuumCard(padding: 16, cornerRadius: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    CohesiveSegmentedBar(items: [.init(PeriodMode.year, "年度战报"), .init(.month, "月度战报")],
                                         selection: $periodMode, expandsHorizontally: true, label: "统计周期")
                        .accessibilityIdentifier("share.report.period")

                    HStack(spacing: 10) {
                        Picker("年份", selection: $selectedYear) {
                            ForEach((2025...max(2027, Calendar.current.component(.year, from: Date()))).reversed(), id: \.self) { yr in
                                Text(verbatim: String(yr)).tag(yr)
                            }
                        }
                        .pickerStyle(.menu)

                        Group {
                            Picker("月份", selection: $selectedMonth) {
                                ForEach(1...12, id: \.self) { m in
                                    Text("\(m) 月").tag(m)
                                }
                            }
                            .pickerStyle(.menu)
                        }
                        .disabled(periodMode != .month)
                        .opacity(periodMode == .month ? 1 : 0)
                        .accessibilityHidden(periodMode != .month)
                        .switchingPane(periodMode)
                        Spacer()
                    }

                    Divider()

                    Toggle("显示 API 等值估算", isOn: Binding(
                        get: { amountMode == .showAmount },
                        set: { amountMode = $0 ? .showAmount : .shareOnly }
                    )).toggleStyle(.switch).controlSize(.small)

                    if amountMode == .showAmount {
                        HStack {
                            Text("战报币种")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if selectedCurrencyTab == .custom {
                                Button("更改币种…") { showingCustomCurrencySheet = true }
                                    .buttonStyle(WorkspacePressStyle())
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(BrandPalette.accent)
                            }
                        }
                        CohesiveSegmentedBar(
                            items: [
                                .init(CurrencyTab.cny, title: "人民币 ¥"),
                                .init(CurrencyTab.usd, title: "美元 $"),
                                .init(CurrencyTab.custom, title: selectedCurrencyTab == .custom ? "自定义 · \(currency.code)" : "自定义")
                            ],
                            selection: Binding(
                                get: { selectedCurrencyTab },
                                set: { tab in
                                    switch tab {
                                    case .cny: currency = .cny
                                    case .usd: currency = .usd
                                    case .custom: showingCustomCurrencySheet = true
                                    }
                                }
                            ),
                            expandsHorizontally: true
                        )
                    }
                }
            }

            ContinuumCard(padding: 16, cornerRadius: 16) {
                Text("卡片主题").font(.headline)
                ShareCardThemePicker(selection: $theme)

                if theme == .automatic {
                    HStack(spacing: 12) {
                        CohesiveSegmentedBar(
                            items: [
                                .init(WarReportAppearance.dark, title: "深色", symbol: "moon"),
                                .init(WarReportAppearance.light, title: "浅色", symbol: "sun.max")
                            ],
                            selection: $appearance
                        )

                        Spacer(minLength: 4)

                        HStack(spacing: 6) {
                            ForEach(WarReportAccentPreset.allCases) { preset in
                                let swatchHex = appearance == .dark ? preset.accentHexDark : preset.accentHexLight
                                Button {
                                    accent = preset
                                } label: {
                                    Circle()
                                        .fill(swatchColor(hex: swatchHex))
                                        .frame(width: 20, height: 20)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.primary.opacity(accent == preset ? 0.9 : 0.0), lineWidth: 2)
                                                .padding(-2.5)
                                        )
                                }
                                .buttonStyle(WorkspacePressStyle())
                                .help(preset.displayName)
                            }
                        }
                    }
                }
            }

            Divider()
            DisclosureGroup("统计范围（\(includedBuiltIn.count + includedThirdParty.count) 个 Agent）", isExpanded: $editingAgents) {
                VStack(alignment: .leading, spacing: 14) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(enabledBuiltInSources) { src in
                            agentToggleChip(
                                id: src.rawValue, title: src.displayName,
                                isSelected: includedBuiltIn.contains(src)
                            ) {
                                if includedBuiltIn.contains(src) {
                                    includedBuiltIn.remove(src)
                                } else {
                                    includedBuiltIn.insert(src)
                                }
                            }
                        }
                        ForEach(enabledThirdPartyAgents) { tp in
                            agentToggleChip(
                                id: tp.id, title: tp.displayName,
                                isSelected: includedThirdParty.contains(tp.id)
                            ) {
                                if includedThirdParty.contains(tp.id) {
                                    includedThirdParty.remove(tp.id)
                                } else {
                                    includedThirdParty.insert(tp.id)
                                }
                            }
                        }
                    }

                    Toggle("在战报中注明筛选范围", isOn: $showScopeFootnote)
                        .font(.caption)
                        .toggleStyle(.checkbox)
                }.padding(.top, 12)
            }
            Divider()
            DisclosureGroup("标题、署名与标签", isExpanded: $editingSignature) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("标题（可选）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(min(customTitle.count, WarReportOptions.maxTitleLength))/\(WarReportOptions.maxTitleLength)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        TextField(currentPeriod.defaultTitle, text: $customTitle)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: customTitle) { _, next in
                                if next.count > WarReportOptions.maxTitleLength {
                                    customTitle = String(next.prefix(WarReportOptions.maxTitleLength))
                                }
                            }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("一句话署名（可选）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(min(signature.count, WarReportOptions.maxSignatureLength))/\(WarReportOptions.maxSignatureLength)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        TextField("例如：与工具并肩打磨作品的一年", text: $signature)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: signature) { _, next in
                                if next.count > WarReportOptions.maxSignatureLength {
                                    signature = String(next.prefix(WarReportOptions.maxSignatureLength))
                                }
                            }
                    }

                    if let metrics = computedMetrics, !metrics.allFactTags.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("客观事实标签（点按可隐藏或恢复）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 6)], alignment: .leading, spacing: 6) {
                                ForEach(metrics.allFactTags.prefix(4)) { tag in
                                    let hidden = hiddenTagIDs.contains(tag.id)
                                    Button {
                                        if hidden {
                                            hiddenTagIDs.remove(tag.id)
                                        } else {
                                            hiddenTagIDs.insert(tag.id)
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(tag.text)
                                                .strikethrough(hidden)
                                            Image(systemName: hidden ? "plus.circle" : "xmark.circle.fill")
                                                .font(.caption2)
                                        }
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(hidden ? Color.secondary : BrandPalette.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(
                                            (hidden ? Color.secondary : BrandPalette.accent).opacity(0.10),
                                            in: Capsule()
                                        )
                                    }
                                    .buttonStyle(WorkspacePressStyle())
                                }
                            }
                        }
                    }
                }.padding(.top, 12)
            }
        }
    }

    // MARK: - Live Preview & Export Column

    private var previewColumn: some View {
        ContinuumCard(padding: 18, cornerRadius: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("战报预览")
                            .font(.subheadline.weight(.semibold))
                        Text("1080 × 1350 PNG")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if let metrics = computedMetrics, let shownOptions = computedOptions {
                    let previewWidth: CGFloat = min(408, max(260, width >= 770 ? width - min(405, width * 0.47) - 66 : width - 60))
                    let scale = previewWidth / WarReportCardView.logicalWidth
                    let previewHeight = WarReportCardView.logicalHeight * scale

                    HStack {
                        Spacer(minLength: 0)
                        ZStack(alignment: .topLeading) {
                            WarReportCardView(
                                metrics: metrics,
                                options: shownOptions,
                                appIcon: NSApp.applicationIconImage
                            )
                            .contentTransition(.opacity)
                            .id(shownOptions.period)
                            .transition(FillMotion.contentSwap(reduceMotion: reduceMotion))
                        }
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: previewWidth, height: previewHeight, alignment: .topLeading)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: .black.opacity(theme.appearance(for: currentOptions.themeVariant) == .dark ? 0.28 : 0.12), radius: 18, y: 10)
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 10) {
                        Button {
                            if WarReportPNGExporter.copyToPasteboard(metrics: metrics, options: currentOptions) {
                                showFeedback("已复制 1080×1350 高清 PNG 到剪贴板")
                            }
                        } label: {
                            Label("复制高清 PNG", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                        .accessibilityIdentifier("war-report.copy-png")

                        Button {
                            if let url = WarReportPNGExporter.saveWithPanel(metrics: metrics, options: currentOptions) {
                                showFeedback("已保存：\(url.lastPathComponent)")
                            }
                        } label: {
                            Label("保存 PNG…", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(ContinuumGlassButtonStyle())
                        .accessibilityIdentifier("war-report.save-png")

                        Button {
                            sharePNG(metrics: metrics)
                        } label: {
                            Label("分享", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(ContinuumGlassButtonStyle())
                        .background(ShareAnchorRepresentable(view: $shareAnchorView))
                        .accessibilityIdentifier("war-report.share-png")

                        Spacer()
                    }

                    .disabled(shownOptions != currentOptions || renderedRevision != revision)

                    if let exportFeedback {
                        Text(exportFeedback)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BrandPalette.signal)
                    }
                } else if computedOptions != currentOptions {
                    ProgressView("正在汇总用量")
                        .frame(maxWidth: .infinity, minHeight: 360)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "chart.bar.doc.horizontal")
                            .font(.system(size: 34))
                            .foregroundStyle(.secondary)
                        Text("所选周期或 Agent 范围内暂无 Token 记录")
                            .font(.subheadline.weight(.semibold))
                        Text("请换一个时间段，或在「统计范围」选择有用量记录的 Agent。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 360)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    // MARK: - Helpers

    private func agentToggleChip(id: String, title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { isSelected }, set: { if $0 != isSelected { action() } })) {
            HStack(spacing: 6) {
                ToolMark(id: id, size: 20)
                Text(verbatim: title).font(.callout).lineLimit(1).help(title)
            }
        }.toggleStyle(.checkbox)
    }

    private func seedInitialSelectionsIfNeeded() {
        guard !didSeedInitialState else { return }
        didSeedInitialState = true
        currency = store.settings.effectiveDisplayCurrency
        includedBuiltIn = Set(enabledBuiltInSources)
        includedThirdParty = Set(enabledThirdPartyAgents.map(\.id))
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
        // Capture value types once. No model or UI access from the worker.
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
        renderedRevision = requested
        renderedAt = now
        withAnimation(FillMotion.page(reduceMotion: reduceMotion)) {
            computedMetrics = result
            computedOptions = options
        }
    }

    private func sharePNG(metrics: WarReportMetrics) {
        guard let data = WarReportPNGExporter.renderPNGData(metrics: metrics, options: currentOptions),
              let image = NSImage(data: data),
              let view = shareAnchorView else { return }
        let picker = NSSharingServicePicker(items: [image])
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    private func showFeedback(_ message: String) {
        exportFeedback = message
        Task {
            try? await Task.sleep(for: .seconds(3))
            if exportFeedback == message {
                exportFeedback = nil
            }
        }
    }

    private func swatchColor(hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        return Color(
            red: Double((int >> 16) & 0xFF) / 255.0,
            green: Double((int >> 8) & 0xFF) / 255.0,
            blue: Double(int & 0xFF) / 255.0
        )
    }
}

private struct ShareAnchorRepresentable: NSViewRepresentable {
    @Binding var view: NSView?

    func makeNSView(context: Context) -> NSView {
        let v = NSView(frame: .zero)
        DispatchQueue.main.async { self.view = v }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if self.view !== nsView {
            DispatchQueue.main.async { self.view = nsView }
        }
    }
}
#endif
