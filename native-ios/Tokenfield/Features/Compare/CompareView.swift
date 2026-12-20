import SwiftUI
import TokenfieldCore

private enum CompareRegion: String, CaseIterable {
    case all = "全部", domestic = "国内", global = "海外"
    func includes(_ provider: String) -> Bool {
        let domestic = ["deepseek", "kimi", "glm", "qwen", "doubao", "minimax"].contains(provider)
        return self == .all || (self == .domestic ? domestic : !domestic)
    }
}

private enum CompareCatalogTab: String, CaseIterable {
    case plans = "会员订阅"
    case api = "按量 API"
}

private struct ModelEstimate: Identifiable {
    let model: APIModel
    let monthly: Double
    var id: String { model.id }
}

struct CompareView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var personaKey = "casual"
    @State private var intensity: Intensity = .chat
    @State private var uses = 150.0
    @State private var region: CompareRegion = .all
    @State private var activeTab: CompareCatalogTab = .plans
    @State private var showAllModels = false
    @Namespace private var personaRail

    private var profile: UsageProfile { UsageProfile.profile(for: intensity) }
    private var persona: Persona? { store.catalog.personas.first { $0.key == personaKey } }
    private var coding: Bool { intensity == .code || intensity == .agent }
    private var maxUses: Double { intensity == .agent ? 600 : 3000 }
    private var models: [ModelEstimate] {
        store.catalog.models.filter { region.includes($0.provider) }.map {
            ModelEstimate(model: $0, monthly: Finance.cny(Finance.costPerUse(profile: profile, model: $0), currency: $0.currency, rate: store.settings.usdRate, jpyRate: store.settings.jpyRate) * uses)
        }.sorted { $0.monthly == $1.monthly ? $0.id < $1.id : $0.monthly < $1.monthly }
    }
    private var plans: [Plan] {
        store.catalog.plans.filter {
            region.includes($0.provider) && (coding ? $0.coding == true : $0.codingOnly != true)
        }.sorted {
            let a = fee($0), b = fee($1)
            return a == b ? $0.id < $1.id : a < b
        }
    }

    var body: some View {
        #if os(macOS)
        ContinuumPageShell(
            eyebrow: "ESTIMATOR · COMPARE",
            title: "费用对比",
            subtitle: "同屏对比主流 AI 会员订阅与按量 API 月度花费 · 价格核对 \(store.catalog.latestCheck)"
        ) {
            if !typeSize.isAccessibilitySize {
                CohesiveSegmentedBar(
                    items: CompareRegion.allCases.map { .init($0, title: $0.rawValue) },
                    selection: $region
                )
                .accessibilityIdentifier("compare.region")
            }
        } content: { width in
            compareBody(width: width)
        }
        #else
        ExperiencePage { width in
            compareBody(width: width)
        }
        .localizedNavigationTitle("比价").nativeInlineTitle()
        #endif
    }

    private func compareBody(width: CGFloat) -> some View {
        let wide = width >= 760 && !typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 16) {
            if let lowest = models.first?.monthly {
                verdictBanner(api: lowest)
                    .continuumScrollBand()
            }

            if wide {
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 14) {
                        compactControlsCard
                        assumptionsCard
                    }
                    .frame(width: 300)

                    pricingGridCard(columns: width >= 940 ? 2 : 1)
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 14) {
                    compactControlsCard
                    pricingGridCard(columns: 1)
                    assumptionsCard
                }
            }
        }
    }

    // MARK: - Unified Adaptive Verdict Banner (No Obsidian Black)

    private func verdictBanner(api: Double) -> some View {
        let cheapestPlan = plans.first
        let planFee = cheapestPlan.map(fee)
        let apiWins = planFee.map { api < $0 } ?? true
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(apiWins ? "推荐 · 按量 API" : "推荐 · 会员订阅")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(BrandPalette.accent, in: Capsule())
                    Text("\(Int(uses)) 次/月 · \(profile.label)")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(conclusionText(api: api))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(NativeNumericFeedback())
            }
            Spacer(minLength: 10)
            if let planFee {
                let delta = abs(planFee - api)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("预计月省")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(NativeFormat.displayMoney(cny: delta, settings: store.settings))
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(BrandPalette.accent)
                        .modifier(NativeNumericFeedback())
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .continuumGlass(in: shape)
        .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: apiWins)
    }

    // MARK: - Compact Controls Card

    private var compactControlsCard: some View {
        ContinuumCard(padding: 16, cornerRadius: 18) {
            Text("测算条件").font(.subheadline.weight(.semibold))

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(store.catalog.personas) { item in
                    let selected = item.key == personaKey
                    Button {
                        withAnimation(TokenfieldMotion.interactive(reduceMotion: reduceMotion)) {
                            pickPersona(item.key)
                        }
                    } label: {
                        Text(item.name)
                            .font(.caption.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? BrandPalette.accent : Color.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .padding(.horizontal, 8)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(BrandPalette.accent.opacity(0.13))
                                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(BrandPalette.accent.opacity(0.38), lineWidth: 1))
                                        .matchedGeometryEffect(id: "compare-persona-pill", in: personaRail)
                                } else {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(Color.primary.opacity(0.045))
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .accessibilityIdentifier("compare.persona")

            Divider()

            if typeSize.isAccessibilitySize {
                Picker("主要拿来做什么", selection: $intensity) {
                    ForEach(Intensity.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.menu).accessibilityIdentifier("compare.intensity")
            } else {
                CohesiveSegmentedBar(
                    items: Intensity.allCases.map { .init($0, title: $0.usageTitle) },
                    selection: $intensity
                )
                .accessibilityIdentifier("compare.intensity")
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("每月次数")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(uses)) 次 · 约 \(Int((uses / 30).rounded()))/天")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .modifier(NativeNumericFeedback())
                }
                Slider(value: $uses, in: 10...maxUses, step: 10) { Text("每月使用次数") }
                    .labelsHidden()
                    .accessibilityLabel("每月使用次数")
                    .accessibilityValue("\(Int(uses)) 次")
                    .accessibilityIdentifier("compare.uses")
                    .onChange(of: intensity) { _, _ in uses = min(uses, maxUses) }
            }

            #if !os(macOS)
            if typeSize.isAccessibilitySize {
                Picker("地区", selection: $region) {
                    ForEach(CompareRegion.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("compare.region")
            } else {
                CohesiveSegmentedBar(
                    items: CompareRegion.allCases.map { .init($0, title: $0.rawValue) },
                    selection: $region
                )
                .accessibilityIdentifier("compare.region")
            }
            #endif
        }
    }

    // MARK: - Dense Above-the-Fold Pricing Grid (Zero Endless Scrolling)

    private func pricingGridCard(columns: Int) -> some View {
        let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: max(1, columns))
        return ContinuumCard(padding: 16, cornerRadius: 18) {
            HStack(spacing: 10) {
                CohesiveSegmentedBar(
                    items: [
                        .init(.plans, title: "会员订阅 (\(plans.count))", symbol: "creditcard"),
                        .init(.api, title: "按量 API (\(models.count))", symbol: "cpu")
                    ],
                    selection: $activeTab
                )
                Spacer()
                Text("核对于 \(store.catalog.latestCheck)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if activeTab == .plans {
                if plans.isEmpty {
                    ContentUnavailableView("暂无订阅套餐", systemImage: "creditcard", description: Text("可切换地区或任务强度。"))
                        .padding(.vertical, 16)
                } else {
                    let maxFee = max(1, plans.map(fee).max() ?? 1)
                    LazyVGrid(columns: gridColumns, spacing: 10) {
                        ForEach(plans) { plan in
                            let planFee = fee(plan)
                            CompactPlanTile(
                                plan: plan,
                                provider: store.catalog.provider(plan.provider),
                                fee: planFee,
                                settings: store.settings,
                                ratio: planFee / maxFee,
                                cheapest: plan.id == plans.first?.id
                            )
                        }
                    }
                }
            } else {
                if models.isEmpty {
                    ContentUnavailableView("暂无 API 模型", systemImage: "cpu", description: Text("可切换地区查看。"))
                        .padding(.vertical, 16)
                } else {
                    let visible = showAllModels ? models : Array(models.prefix(12))
                    let maxMonthly = max(1, visible.map(\.monthly).max() ?? 1)
                    LazyVGrid(columns: gridColumns, spacing: 10) {
                        ForEach(visible) { estimate in
                            CompactModelTile(
                                model: estimate.model,
                                provider: store.catalog.provider(estimate.model.provider),
                                monthly: estimate.monthly,
                                settings: store.settings,
                                ratio: estimate.monthly / maxMonthly,
                                best: estimate.id == models.first?.id
                            )
                        }
                    }
                    if models.count > 12 {
                        Button(showAllModels ? "收起部分模型" : "展开全部 \(models.count) 款模型") {
                            withAnimation(TokenfieldMotion.page(reduceMotion: reduceMotion)) { showAllModels.toggle() }
                        }
                        .buttonStyle(ContinuumGlassButtonStyle())
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("compare.show-all")
                    }
                }
            }
        }
        .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: activeTab)
        .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: region)
    }

    private var assumptionsCard: some View {
        ContinuumCard(padding: 14, cornerRadius: 16) {
            DisclosureGroup("测算口径与价格来源") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("每次「\(profile.label)」约 \(tokenNumber(profile.input))k 输入、\(tokenNumber(profile.output))k 输出，其中 \(Int((profile.cacheRatio * 100).rounded()))% 命中缓存。")
                    Text(profile.basis)
                    HStack(spacing: 10) {
                        #if os(macOS)
                        NavigationLink(value: MacDetailRoute.pricingSources) {
                            Label("价格来源", systemImage: "link").font(.caption)
                        }
                        .accessibilityIdentifier("compare.sources")
                        NavigationLink(value: MacDetailRoute.disclaimer) {
                            Label("免责声明", systemImage: "doc.text").font(.caption)
                        }
                        .accessibilityIdentifier("compare.disclaimer")
                        #else
                        NavigationLink { PricingSourcesView(catalog: store.catalog) } label: {
                            Label("价格来源", systemImage: "link").font(.caption)
                        }
                        .accessibilityIdentifier("compare.sources")
                        NavigationLink { DisclaimerView(catalog: store.catalog) } label: {
                            Label("免责声明", systemImage: "doc.text").font(.caption)
                        }
                        .accessibilityIdentifier("compare.disclaimer")
                        #endif
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("compare.assumptions")
        }
    }

    private func pickPersona(_ key: String) {
        guard let value = store.catalog.personas.first(where: { $0.key == key }) else { return }
        personaKey = key
        intensity = value.intensity
        uses = Double(value.usesPerMonth)
    }

    private func fee(_ plan: Plan) -> Double { Finance.cny(plan.price, currency: plan.currency, rate: store.settings.usdRate, jpyRate: store.settings.jpyRate) }

    private func conclusionText(api: Double) -> String {
        let apiStr = NativeFormat.displayMoney(cny: api, settings: store.settings)
        guard let plan = plans.first else { return "按量付费最低每月约 \(apiStr)" }
        let planFee = fee(plan)
        let planStr = NativeFormat.displayMoney(cny: planFee, settings: store.settings)
        if api < planFee {
            return "按量付费更省 · 最低 \(apiStr)/月（会员最低 \(planStr)）"
        }
        return "会员更划算 · 最低 \(planStr)/月（按量最低 \(apiStr)）"
    }

    private func tokenNumber(_ number: Double) -> String { (number / 1000).formatted(.number.precision(.fractionLength(0...1))) }
}

private struct CompactPlanTile: View {
    let plan: Plan
    let provider: Provider
    let fee: Double
    let settings: AppSettings
    let ratio: Double
    let cheapest: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                ProviderBadge(provider: provider, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(provider.name) \(plan.name)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(NativeFormat.money(plan.price, currency: plan.currency))/月")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(NativeFormat.displayMoney(cny: fee, settings: settings))
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(cheapest ? BrandPalette.accent : Color.primary)
                    if let url = URL(string: plan.source) {
                        Link(destination: url) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .help("打开官网价格页（核对于 \(plan.checked)）")
                    }
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.065))
                    Capsule()
                        .fill(cheapest ? BrandPalette.accent : BrandPalette.accent.opacity(0.45))
                        .frame(width: max(5, geo.size.width * min(max(ratio, 0), 1)))
                }
            }
            .frame(height: 3.5)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(cheapest ? 0.055 : 0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cheapest ? BrandPalette.accent.opacity(0.28) : Color.primary.opacity(0.05), lineWidth: 0.9)
        )
    }
}

private struct CompactModelTile: View {
    let model: APIModel
    let provider: Provider
    let monthly: Double
    let settings: AppSettings
    let ratio: Double
    let best: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                ProviderBadge(provider: provider, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(provider.name) · \(model.currency.symbol)\(model.input.formatted())/\(model.currency.symbol)\(model.output.formatted())")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(NativeFormat.displayMoney(cny: monthly, settings: settings))
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(best ? BrandPalette.accent : Color.primary)
                    if let url = URL(string: model.source) {
                        Link(destination: url) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .help("打开官网价格页（核对于 \(model.checked)）")
                    }
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.065))
                    Capsule()
                        .fill(best ? BrandPalette.accent : BrandPalette.accent.opacity(0.45))
                        .frame(width: max(5, geo.size.width * min(max(ratio, 0), 1)))
                }
            }
            .frame(height: 3.5)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(best ? 0.055 : 0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(best ? BrandPalette.accent.opacity(0.28) : Color.primary.opacity(0.05), lineWidth: 0.9)
        )
    }
}
