import SwiftUI
import FillCore

private enum HomeSheet: Identifiable {
    case account(Account)
    case expiry(Expiry)
    case calendar
    var id: String {
        switch self {
        case .account(let value): return "account-\(value.id)"
        case .expiry(let value): return "expiry-\(value.id)"
        case .calendar: return "calendar"
        }
    }
}

struct HomeView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheet: HomeSheet?
    @State private var selectedAccountID: Int?
    @State private var showAllUpcoming = false
    @State private var timelinePulse = 0
    @AppStorage("features.billing-planning.enabled.v1") private var billingPlanningEnabled = true
    var onShowReport: () -> Void = { }
    var onShowCodex: (() -> Void)? = nil
    var onShowTrends: (() -> Void)? = nil
    var ledgerSegment: Binding<Int>? = nil

    private struct LedgerReadout {
        let backup: Backup
        let catalog: Catalog
        let focus: Account?
        let spend: SpendPresentation?
        let events: [TimelineEvent]
    }

    private struct LedgerRefresh: Equatable {
        let now: Date
        let enabled: Bool
        let selectedAccountID: Int?
    }

    var body: some View {
        Group {
            #if os(macOS)
            PageTimeline(interval: 60) { now in
                PageSnapshot(refreshID: LedgerRefresh(now: now, enabled: billingPlanningEnabled, selectedAccountID: selectedAccountID)) {
                    ledgerReadout(now: now)
                } content: { ledger in
                    overviewStage(now: now, ledger: ledger)
                }
            }
            #else
            if billingPlanningEnabled {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    overviewStage(now: context.date, ledger: ledgerReadout(now: context.date))
                }
            } else {
                overviewStage(now: Date(), ledger: nil)
            }
            #endif
        }
        #if os(iOS)
        .localizedNavigationTitle("概览").nativeInlineTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if billingPlanningEnabled {
                    Button { sheet = .account(.blank(catalog: store.catalog)) } label: {
                        Label("添加服务", systemImage: "plus")
                    }.accessibilityIdentifier("home.add-account")
                }
            }
        }
        #endif
        .workspaceSheet(item: $sheet) { destination in
            switch destination {
            case .account(let account): AccountEditor(account: account)
            case .expiry(let expiry): ExpiryEditor(expiry: expiry)
            case .calendar:
                let now = Date()
                LedgerCalendar(backup:store.backup, catalog:store.catalog,
                    events:Schedule.timeline(accounts:store.accounts,expiries:store.backup.expiries,now:now), today:now)
            }
        }
    }

    private func ledgerReadout(now: Date) -> LedgerReadout? {
        guard billingPlanningEnabled else { return nil }
        let backup = store.backup
        let catalog = store.catalog
        let selected = backup.accounts.first { $0.id == selectedAccountID }
        let subscription = backup.accounts.lazy.filter { $0.billing == .subscription }.min {
            $0.monthlyCost == $1.monthlyCost ? $0.id < $1.id : $0.monthlyCost > $1.monthlyCost
        }
        return LedgerReadout(
            backup: backup, catalog: catalog, focus: selected ?? subscription ?? backup.accounts.first,
            spend: backup.accounts.isEmpty ? nil : SpendPresentation(backup: backup, catalog: catalog),
            events: Schedule.timeline(accounts: backup.accounts, expiries: backup.expiries, now: now)
        )
    }

    @ViewBuilder
    private func overviewStage(now: Date, ledger: LedgerReadout?) -> some View {
        #if os(macOS)
        if let openQuota = onShowCodex {
            GeometryReader { proxy in
                let margin = WorkspaceMetrics.margin(proxy.size.width)
                let width = WorkspaceMetrics.width(proxy.size.width)
                let availH = max(200, proxy.size.height - 8 - margin)
                HomeWorkspace(
                    now: now,
                    width: width,
                    onOpenQuota: openQuota,
                    onOpenTrends: onShowTrends
                )
                .frame(width: width, height: availH, alignment: .topLeading)
                .padding(.top, 8)
                .padding(.bottom, margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        } else {
            FixedWorkspacePane(headerHeight: 34) {
                WorkspaceActionStrip {
                    if let ledgerSegment {
                        CohesiveSegmentedBar(items: [.init(0, "我的订阅"), .init(1, "月度账单")],
                                             selection: ledgerSegment, expandsHorizontally: false, label: "账本", compact: true)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                } trailing: {
                    Button("添加到期项", action: addExpiry)
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .accessibilityIdentifier("home.add-expiry")
                    Button { sheet = .account(.blank(catalog: store.catalog)) } label: {
                        Label("添加服务", systemImage: "plus")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                    .accessibilityIdentifier("home.add-account")
                }
            } content: { width, height in
                macSingleScreenLedger(now: now, width: width, height: height, ledger: ledger)
            }
        }
        #else
        ExperiencePage { width in
            pageContent(now: now, width: width, ledger: ledger)
        }
        #endif
    }

    private func pageContent(now: Date, width: CGFloat, ledger: LedgerReadout?) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            #if os(iOS)
            if let ledger, let account = ledger.focus {
                LedgerTicketDeck(accounts: ledger.backup.accounts, events: ledger.events, catalog: ledger.catalog,
                    settings: ledger.backup.settings, now: now, selected: account,
                    onSelect: { selectedAccountID = $0 }, onEdit: { sheet = .account($0) }, onCalendar: { sheet = .calendar })
                if let spend = ledger.spend {
                    overview(spend: spend, accountCount: ledger.backup.accounts.count)
                        .padding(.top, -10)
                }
            }
            #endif
            if let onShowCodex {
                HomeWorkspace(now: now, width: width, onOpenQuota: onShowCodex,
                              onOpenTrends: onShowTrends)
            }
            if let ledger {
                #if os(iOS)
                if ledger.focus == nil, !ledger.events.isEmpty || !ledger.backup.usage.isEmpty {
                    Button { sheet = .calendar } label: {
                        Label("账本日历", systemImage: "calendar")
                    }
                    .accessibilityIdentifier("home.calendar")
                }
                #endif
                if let account = ledger.focus, let spend = ledger.spend {
                    #if os(macOS)
                    ledgerSummary(ledger, account: account, spend: spend, width: width, now: now)
                    #endif
                    AdaptiveColumns(wide: width >= 720 && !typeSize.isAccessibilitySize, width: width) {
                        VStack(spacing: 20) {
                            spendCard(spend)
                            #if os(iOS)
                            otherAccounts(ledger)
                            #endif
                        }
                    } trailing: {
                        VStack(spacing: 20) {
                            timeline(ledger, now: now)
                            completedExpiries(ledger.backup.expiries)
                        }
                    }
                } else {
                    #if os(macOS)
                    MacEmptyLedger(onAdd: { sheet = .account(.blank(catalog: store.catalog)) })
                    #else
                    emptyCard
                    #endif
                    timeline(ledger, now: now)
                    completedExpiries(ledger.backup.expiries)
                }
            }
        }
    }

    #if os(iOS)
    private func overview(spend: SpendPresentation, accountCount: Int) -> some View {
        ContinuumCard(padding: 20, cornerRadius: 20) {
            overviewAmount(spend)
            Label("\(accountCount) 个服务", systemImage: "rectangle.stack")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    #endif

    private func overviewAmount(_ spend: SpendPresentation) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("本月支出").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                #if os(iOS)
                Spacer()
                Button(action: onShowReport) {
                    Label("查看月报", systemImage: "chart.bar.xaxis")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(BrandPalette.accent)
                .accessibilityIdentifier("home.report")
                #endif
            }
            Text(spend.totalMoney)
                #if os(macOS)
                .font(ReadingType.total)
                .foregroundStyle(BrandPalette.ink)
                .lineLimit(1).minimumScaleFactor(0.57)
                .help(spend.totalMoney)
                #else
                .font(.largeTitle.bold())
                #endif
                .monospacedDigit()
                .modifier(NativeNumericFeedback())
                .fixedSize(horizontal: false, vertical: true)
            Text("按你填写的订阅与余额费用汇总").font(.caption).foregroundStyle(.secondary)
        }
    }

    #if os(macOS)
    private func macSingleScreenLedger(now: Date, width: CGFloat, height: CGFloat, ledger: LedgerReadout?) -> some View {
        let deckWidth = width
        let usableW = max(1, deckWidth - 1)
        let leftW = usableW * 0.60
        let rightW = usableW - leftW
        let accounts = ledger?.backup.accounts ?? []
        let upcomingEvents = (ledger?.events ?? []).filter { $0.date > now }
        let nextEvent = upcomingEvents.first
        let nextDays: Int? = nextEvent.map {
            let cal = Calendar.current
            return max(0, cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: $0.date)).day ?? 0)
        }
        let nextCountdownCaption: String = {
            guard let nextEvent, let nextDays else { return "暂无待扣费" }
            let dayText = nextDays == 0 ? "今天" : "\(nextDays) 天后"
            return "下次 \(dayText) · \(nextEvent.title)"
        }()

        return VStack(spacing: 0) {
            // ONE Unified Hairline-Split Flat Ledger (Zero Nested Black Duplicate Card, Zero Truncation!)
            HStack(alignment: .top, spacing: 0) {
                // Left 60%: Monthly Spend + Full-Width Service List
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("本月固定支出")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 6)
                            Text(verbatim: "\(accounts.count) 项服务")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(ledger?.spend?.totalMoney ?? "—")
                                .font(.system(size: 36, weight: .bold, design: .default))
                                .tracking(-1.0)
                                .foregroundStyle(BrandPalette.ink)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)

                            Text(verbatim: nextCountdownCaption)
                                .font(.callout.monospacedDigit())
                                .foregroundStyle((nextDays ?? 99) <= 3 ? BrandPalette.quotaCritical : .secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }

                        if let spend = ledger?.spend, spend.hasSpend {
                            SpendDistributionBar(spend: spend).frame(height: 6)
                        } else {
                            Text("添加订阅或按量余额后自动汇总每月支出")
                                .font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                        }
                    }

                    Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                    if let ledger, let account = ledger.focus, let spend = ledger.spend {
                        HStack(spacing: 8) {
                            Text("服务明细").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                            Spacer(minLength: 6)
                            Text("下次续费").font(.caption2).foregroundStyle(.tertiary).frame(width: 64, alignment: .trailing)
                            Text("费用").font(.caption2).foregroundStyle(.tertiary).frame(width: 72, alignment: .trailing)
                            Text("占比").font(.caption2).foregroundStyle(.tertiary).frame(width: 38, alignment: .trailing)
                            Color.clear.frame(width: 24, height: 1)
                        }

                        AdaptiveListBox(minRow: 46, maxRow: 56, spacing: 4) {
                            ForEach(ledger.backup.accounts) { service in
                                ledgerServiceRow(service: service, selected: service.id == account.id, ledger: ledger, spend: spend, now: now)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .accessibilityIdentifier("home.service-switcher")
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("还没有订阅与余额记录")
                                .font(.headline).foregroundStyle(BrandPalette.ink)
                            Text("添加常用的 AI 订阅或按量余额，随时掌握本月支出与下次续费日期。")
                                .font(.callout).foregroundStyle(.secondary)
                            Button { sheet = .account(.blank(catalog: store.catalog)) } label: {
                                Label("添加服务", systemImage: "plus")
                            }
                            .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                            .accessibilityIdentifier("home.empty-add-account")
                        }
                        .padding(.vertical, 16)
                        Spacer(minLength: 0)
                    }
                }
                .padding(FillDesignTokens.space5)
                .frame(width: leftW, height: height, alignment: .topLeading)

                Rectangle()
                    .fill(BrandPalette.hairline())
                    .frame(width: 1, height: height)

                // Right 40%: Calendar + Compact Next-Up Strip (fills full height cleanly)
                VStack(alignment: .leading, spacing: 16) {
                    CompactLedgerMonthGrid(
                        events: ledger?.events ?? [],
                        today: now,
                        onOpenCalendar: { sheet = .calendar }
                    )

                    Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text("接下来").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                            if !upcomingEvents.isEmpty {
                                Text("\(upcomingEvents.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        if upcomingEvents.isEmpty {
                            Text("暂时没有即将到来的续费或到期项。")
                                .font(.caption).foregroundStyle(.secondary)
                                .padding(.vertical, 4)
                        } else {
                            let remindHours = ledger?.backup.settings.remindHours ?? store.settings.remindHours
                            compactUpcomingList(upcomingEvents, maxVisible: 6, now: now, remindHours: remindHours)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(FillDesignTokens.space5)
                .frame(width: rightW, height: height, alignment: .topLeading)
            }
            .frame(width: deckWidth, height: height, alignment: .topLeading)
            .background { ReadingSurface(radius: InstrumentMetrics.stageRadius, emphasized: true) }
        }
        .frame(width: width, height: height, alignment: .top)
    }

    private func ledgerServiceRow(service: Account, selected: Bool, ledger: LedgerReadout, spend: SpendPresentation, now: Date) -> some View {
        let nextEvt = ledger.events.first { $0.accountID == service.id && $0.date > now }
        let slice = spend.slices.first { $0.account.id == service.id }
        let sharePct = slice.map { "\(spend.percentage(for: $0))%" } ?? "—"
        return HStack(spacing: 8) {
            Button {
                selectedAccountID = service.id
            } label: {
                HStack(spacing: 10) {
                    ProviderBadge(provider: ledger.catalog.provider(service.provider), size: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(service.name)
                            .font(.callout.weight(selected ? .semibold : .medium))
                            .foregroundStyle(BrandPalette.ink)
                            .lineLimit(1)
                            .help(service.name)
                        Text(LocalizedStringKey(service.billing.label))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 6)
                    Text(nextEvt.map { $0.date.formatted(.dateTime.month().day()) } ?? "—")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 64, alignment: .trailing)
                    Group {
                        if service.billing == .subscription {
                            Text(NativeFormat.convertedMoney(service.monthlyCost, currency: service.currency, settings: ledger.backup.settings))
                        } else if let balance = service.balance {
                            Text("余 " + NativeFormat.money(balance, currency: service.currency))
                        } else {
                            Text("按量").foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout.weight(.medium).monospacedDigit())
                    .foregroundStyle(BrandPalette.ink)
                    .lineLimit(1)
                    .frame(width: 72, alignment: .trailing)
                    Text(verbatim: sharePct)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                sheet = .account(service)
            } label: {
                Image(systemName: "pencil")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("编辑服务")
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.primary.opacity(0.06) : Color.clear)
        )
        .id(service.id)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu { Button("编辑服务") { sheet = .account(service) } }
    }

    private func compactUpcomingList(_ events: [TimelineEvent], maxVisible: Int, now: Date, remindHours: Double) -> some View {
        let visible = Array(events.prefix(maxVisible))
        let remaining = max(0, events.count - visible.count)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(visible) { event in
                let urgent = event.kind != .reset && event.date.timeIntervalSince(now) < remindHours * 3600
                Button { open(event) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: event.kind == .renew ? "creditcard" : event.kind == .reset ? "arrow.clockwise" : "clock")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(urgent ? BrandPalette.quotaCritical : BrandPalette.ink)
                            .frame(width: 22, height: 22)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(event.title).font(.caption.weight(.medium)).foregroundStyle(BrandPalette.ink).lineLimit(1)
                            Text("\(event.kind.label) · \(event.date.formatted(.dateTime.month().day()))")
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(AppLocalization.localize(Schedule.countdown(event.date, now: now)))
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(urgent ? BrandPalette.quotaCritical : .secondary)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.event.\(event.id)")
            }
            if remaining > 0 {
                Button { sheet = .calendar } label: {
                    HStack(spacing: 4) {
                        Text("还有 \(remaining) 项")
                        Image(systemName: "chevron.right").font(.caption2)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func ledgerSummary(_ ledger: LedgerReadout, account: Account, spend: SpendPresentation, width: CGFloat, now: Date) -> some View {
        let stacked = width < 710 || typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        return layout {
            VStack(alignment: .leading, spacing: 12) {
                overviewAmount(spend)
                HStack(spacing: 10) {
                    Text("\(ledger.backup.accounts.count) 个服务")
                        .font(.callout.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
                    Rectangle().fill(BrandPalette.hairline()).frame(height: 1)
                }.padding(.top, 8)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(ledger.backup.accounts) { service in
                                let selected = service.id == account.id
                                Button {
                                    selectedAccountID = service.id
                                } label: {
                                    HStack(spacing: 10) {
                                        ProviderBadge(provider: ledger.catalog.provider(service.provider), size: 28)
                                        Text(service.name).font(.body.weight(selected ? .semibold : .regular)).lineLimit(1)
                                            .help(service.name)
                                        Spacer(minLength: 0)
                                        if service.billing == .subscription {
                                            Text(NativeFormat.convertedMoney(service.monthlyCost, currency: service.currency, settings: ledger.backup.settings))
                                                .monospacedDigit().lineLimit(1)
                                        } else if let balance = service.balance {
                                            Text("余额 \(NativeFormat.money(balance, currency: service.currency))")
                                                .monospacedDigit().lineLimit(1)
                                        } else { Text("按量计费").foregroundStyle(.secondary) }
                                    }
                                    .frame(height: 45).padding(.horizontal, 10)
                                    .foregroundStyle(selected ? BrandPalette.ink : Color.primary)
                                    .continuumGlass(in: RoundedRectangle(cornerRadius: 11), interactive: true, tint: selected ? Color.primary.opacity(0.10) : nil)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 11)
                                            .strokeBorder(Color.primary.opacity(selected ? 0.24 : 0), lineWidth: 1)
                                            .allowsHitTesting(false)
                                    }
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                .id(service.id)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .contextMenu { Button("编辑服务") { sheet = .account(service) } }
                            }
                        }
                    }
                    .frame(height: min(244, CGFloat(ledger.backup.accounts.count) * 47))
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: account.id, initial: true) { _, id in proxy.scrollTo(id) }
                }
                .accessibilityIdentifier("home.service-switcher")
            }
            .padding(.horizontal, stacked ? 6 : 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .topLeading)

            LedgerTicketDeck(accounts: ledger.backup.accounts, events: ledger.events, catalog: ledger.catalog,
                             settings: ledger.backup.settings, now: now, selected: account,
                             onSelect: { selectedAccountID = $0 }, onEdit: { sheet = .account($0) }, onCalendar: { sheet = .calendar })
                .frame(width: stacked ? nil : min(390, width * 0.46))
        }
        .padding(12)
        .background { ReadingSurface(radius: 28) }
    }
    #endif

    #if os(iOS)
    private var emptyCard: some View {
        ContinuumCard {
            Image(systemName: "rectangle.stack.badge.plus").font(.largeTitle).foregroundStyle(.secondary).padding(.bottom, 4)
            Text("添加你正在用的 AI").font(.title2.weight(.semibold))
            Text("添加订阅或余额，查看本月花费和下次续费日期。")
                .font(.subheadline).foregroundStyle(.secondary)
            NativeControlGroup {
                VStack(spacing: 10) { emptyActions }
            }
        }
    }

    @ViewBuilder private var emptyActions: some View {
        Button { sheet = .account(.blank(catalog: store.catalog)) } label: {
            Label("添加服务", systemImage: "plus").nativeExpandedActionLabel()
        }
            .modifier(PrimaryActionStyle()).fixedSize(horizontal: !NativeLayoutMetrics.expandedActions && !typeSize.isAccessibilitySize, vertical: true)
            .accessibilityIdentifier("home.empty-add-account")
    }

    @ViewBuilder private func otherAccounts(_ ledger: LedgerReadout) -> some View {
        let others = ledger.backup.accounts.filter { $0.id != ledger.focus?.id }
        if !others.isEmpty {
            ContinuumCard {
                NativeSectionTitle(title: "其他 AI")
                ForEach(others) { account in
                    Button { sheet = .account(account) } label: {
                        HStack(spacing: 12) {
                            ProviderBadge(provider: ledger.catalog.provider(account.provider))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(account.name).font(.headline)
                                Text(LocalizedStringKey(account.billing.label)).font(.caption).foregroundStyle(.secondary)
                                if account.billing == .balance, let balance = account.balance {
                                    Text("余额 \(NativeFormat.money(balance, currency: account.currency))").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(NativeFormat.convertedMoney(account.monthlyCost, currency: account.currency, settings: ledger.backup.settings))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                if account.currency != ledger.backup.settings.displayCurrency {
                                    Text(NativeFormat.money(account.monthlyCost, currency: account.currency))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .cohesiveInteractive(cornerRadius: 10)
                    .accessibilityIdentifier("home.account.\(account.id)")
                    if account.id != others.last?.id { Divider() }
                }
            }
        }
    }

    #endif

    private func spendCard(_ spend: SpendPresentation) -> some View {
        let slices = spend.slices
        return Button(action: onShowReport) {
            ContinuumCard(interactive: true) {
                HStack {
                    Text("支出构成").font(.headline)
                    Spacer()
                    Label("月报", systemImage: "chevron.right").font(.subheadline.weight(.medium)).foregroundStyle(BrandPalette.accent)
                }
                if spend.hasSpend {
                    SpendDistributionBar(spend: spend).frame(height: 9)
                }
                ForEach(slices) { slice in
                    HStack {
                        Circle().fill(NativeFormat.color(slice.color)).frame(width: 8, height: 8)
                        Text(slice.account.name).font(.subheadline).lineLimit(2).help(slice.account.name)
                        Spacer(minLength: 8)
                        Text("\(spend.percentage(for: slice))% · \(spend.money(for: slice))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.spend-breakdown")
    }

    @ViewBuilder private func timeline(_ ledger: LedgerReadout, now: Date) -> some View {
        let overdue = ledger.events.filter { $0.kind == .expiry && $0.date <= now }
        let upcoming = ledger.events.filter { $0.date > now }
        if !overdue.isEmpty {
            ContinuumCard {
                NativeSectionTitle(title: "已过期")
                ForEach(overdue) { event in eventRow(event, now: now, remindHours: ledger.backup.settings.remindHours) }
            }
        }
        ContinuumCard {
            HStack(spacing: 10) {
                Button {
                    withAnimation(FillMotion.panel(reduceMotion: reduceMotion)) {
                        showAllUpcoming.toggle()
                        timelinePulse &+= 1
                    }
                } label: {
                    HStack(spacing: 6) {
                        NativeSectionTitle(title: "接下来")
                        if upcoming.count > 2 {
                            Text("\(upcoming.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(showAllUpcoming ? 180 : 0))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(showAllUpcoming ? "收起接下来" : "展开接下来")
                .accessibilityLabel(showAllUpcoming ? "收起接下来" : "展开接下来")
                .accessibilityIdentifier("home.upcoming.toggle")
                Spacer(minLength: 8)
                Button("添加到期项", action: addExpiry)
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .accessibilityIdentifier("home.add-expiry")
            }
            if upcoming.isEmpty {
                Text("暂时没有即将到来的事项。可以添加重置券、免费试用或赠送额度。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                let visible = showAllUpcoming ? Array(upcoming.prefix(12)) : Array(upcoming.prefix(2))
                ForEach(visible) { event in eventRow(event, now: now, remindHours: ledger.backup.settings.remindHours) }
                if upcoming.count > 2 && !showAllUpcoming {
                    Button("展开全部 \(upcoming.count) 项") {
                        withAnimation(FillMotion.panel(reduceMotion: reduceMotion)) {
                            showAllUpcoming = true
                            timelinePulse &+= 1
                        }
                    }
                    .buttonStyle(WorkspacePressStyle())
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BrandPalette.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
            }
        }
        .waterRipple(trigger: timelinePulse, tint: BrandPalette.studioSky, cornerRadius: 20)
    }

    private func eventRow(_ event: TimelineEvent, now: Date, remindHours: Double) -> some View {
        let urgent = event.kind != .reset && event.date.timeIntervalSince(now) < remindHours * 3600
        return Button { open(event) } label: {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((event.date <= now ? Color.red : BrandPalette.accent).opacity(0.11))
                        .frame(width: 30, height: 30)
                    Image(systemName: event.kind == .renew ? "creditcard" : event.kind == .reset ? "arrow.clockwise" : "clock")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(event.date <= now ? Color.red : BrandPalette.accent)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title).font(.subheadline.weight(.medium))
                    Text("\(event.kind.label) · \(event.date.formatted(.dateTime.month().day().hour().minute()))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(AppLocalization.localize(Schedule.countdown(event.date, now: now)))
                    .font(.caption.weight(.medium)).monospacedDigit()
                    .foregroundStyle(urgent ? Color.orange : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((urgent ? Color.orange.opacity(0.12) : Color.primary.opacity(0.05)), in: Capsule())
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.vertical, 4)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .cohesiveInteractive(cornerRadius: 10)
        .accessibilityIdentifier("home.event.\(event.id)")
    }

    @ViewBuilder private func completedExpiries(_ expiries: [Expiry]) -> some View {
        let completed = expiries.filter(\.done)
        if !completed.isEmpty {
            ContinuumCard {
                DisclosureGroup("已完成到期项（\(completed.count)）") {
                    ForEach(completed) { expiry in
                        Button { sheet = .expiry(expiry) } label: {
                            Label(expiry.title, systemImage: "checkmark.circle")
                                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                .padding(.vertical, 6)
                        }.buttonStyle(.plain)
                    }
                }.font(.subheadline)
            }
        }
    }

    private func addExpiry() {
        let week = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
        let date = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: week) ?? week
        sheet = .expiry(Expiry(title: "完全重置券", expiresAt: DateCodec.iso(date)))
    }

    private func open(_ event: TimelineEvent) {
        if let id = event.expiryID, let expiry = store.expiries.first(where: { $0.id == id }) { sheet = .expiry(expiry) }
        else if let id = event.accountID, let account = store.accounts.first(where: { $0.id == id }) { sheet = .account(account) }
    }
}
