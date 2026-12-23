import SwiftUI
import FillCore

private enum HomeSheet: Identifiable {
    case account(Account)
    case expiry(Expiry)
    case guide
    case calendar
    var id: String {
        switch self {
        case .account(let value): return "account-\(value.id)"
        case .expiry(let value): return "expiry-\(value.id)"
        case .guide: return "guide"
        case .calendar: return "calendar"
        }
    }
}

struct HomeView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sheet: HomeSheet?
    @State private var selectedAccountID: Int?
    @AppStorage("features.billing-planning.enabled.v1") private var billingPlanningEnabled = true
    var onShowReport: () -> Void = { }
    var onShowCodex: (() -> Void)? = nil
    var onShowTrends: (() -> Void)? = nil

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
            ToolbarItem(placement: .secondaryAction) {
                Button { sheet = .guide } label: { Label("使用指南", systemImage: "questionmark.circle") }
                    .accessibilityIdentifier("home.guide")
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
            case .guide:
                NavigationStack {
                    GettingStartedGuide(onDone: { sheet = nil }).toolbar {
                        #if os(macOS)
                        ToolbarItem(placement: .cancellationAction) { Button("完成") { sheet = nil }.accessibilityIdentifier("guide.done") }
                        #endif
                    }
                }.nativeEditorSize(height: 740)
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
        if onShowCodex != nil {
            GeometryReader { proxy in
                let width = WorkspaceMetrics.width(proxy.size.width)
                ScrollView {
                    pageContent(now: now, width: width, ledger: nil)
                        .frame(width: width, alignment: .topLeading)
                        .padding(.top, 22).padding(.bottom, 44)
                        .frame(maxWidth: .infinity)
                }
            }
        } else {
            GeometryReader { proxy in
                let width = WorkspaceMetrics.width(proxy.size.width)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 8) {
                            Spacer(minLength: 0)
                            Button { sheet = .guide } label: { Image(systemName: "questionmark.circle") }
                                .buttonStyle(ContinuumGlassButtonStyle(size: .small)).help("使用指南").accessibilityIdentifier("home.guide")
                            Button { sheet = .calendar } label: { Label("日历", systemImage: "calendar") }
                                .buttonStyle(ContinuumGlassButtonStyle(size: .small)).accessibilityIdentifier("home.calendar")
                            if ledger?.focus != nil {
                                Button { sheet = .account(.blank(catalog: store.catalog)) } label: {
                                    Label("添加服务", systemImage: "plus")
                                }
                                .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                                .accessibilityIdentifier("home.add-account")
                            }
                        }
                        pageContent(now: now, width: width, ledger: ledger)
                    }
                    .frame(width: min(width, 820), alignment: .topLeading)
                    .padding(.top, 6).padding(.bottom, 36)
                    .frame(maxWidth: .infinity)
                }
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
            HStack {
                NativeSectionTitle(title: "接下来")
                Button("添加到期项", action: addExpiry)
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .accessibilityIdentifier("home.add-expiry")
            }
            if upcoming.isEmpty {
                Text("暂时没有即将到来的事项。可以添加重置券、免费试用或赠送额度。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(upcoming.prefix(8)) { event in eventRow(event, now: now, remindHours: ledger.backup.settings.remindHours) }
            }
        }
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
            .padding(.horizontal, 6)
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
