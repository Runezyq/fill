import SwiftUI
import TokenfieldCore

private enum HomeSheet: Identifiable {
    case account(Account)
    case expiry(Expiry)
    case aiPrompt
    case guide
    case calendar
    var id: String {
        switch self {
        case .account(let value): return "account-\(value.id)"
        case .expiry(let value): return "expiry-\(value.id)"
        case .aiPrompt: return "ai-prompt"
        case .guide: return "guide"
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
    @State private var feedback: String?
    @State private var feedbackTask: Task<Void, Never>?
    @AppStorage("features.billing-planning.enabled.v1") private var billingPlanningEnabled = true
    #if os(macOS)
    @Environment(AgentVisibilityPreferences.self) private var agentVisibility
    #endif
    var onShowReport: () -> Void = { }
    var onShowCompare: () -> Void = { }
    var onShowSettings: () -> Void = { }
    var onShowCodex: (() -> Void)? = nil
    var onShowTrends: (() -> Void)? = nil
    var onShowDispatch: (() -> Void)? = nil

    private struct LedgerReadout {
        let backup: Backup
        let catalog: Catalog
        let focus: Account?
        let spend: SpendPresentation?
        let todayCount: Int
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
        .safeAreaInset(edge: .bottom) {
            if let feedback {
                UsageFeedback(text: feedback)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)).combined(with: .scale(scale: 0.96)))
            }
        }
        .sheet(item: $sheet) { destination in
            switch destination {
            case .account(let account): AccountEditor(account: account)
            case .expiry(let expiry): ExpiryEditor(expiry: expiry)
            case .aiPrompt: AISubscriptionPromptSheet()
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
        #if os(macOS)
        .onPageActivity { active in
            if !active { clearFeedback() }
        }
        #endif
        .onDisappear { clearFeedback() }
    }

    private func clearFeedback() {
        feedbackTask?.cancel()
        feedback = nil
    }

    private func ledgerReadout(now: Date) -> LedgerReadout? {
        guard billingPlanningEnabled else { return nil }
        let backup = store.backup
        let catalog = store.catalog
        let selected = backup.accounts.first { $0.id == selectedAccountID }
        let subscription = backup.accounts.lazy.filter { $0.billing == .subscription }.min {
            $0.monthlyCost == $1.monthlyCost ? $0.id < $1.id : $0.monthlyCost > $1.monthlyCost
        }
        let day = DateCodec.day(now)
        let today = backup.usage.lazy.filter { $0.day == day }.reduce(0) { partial, item in
            let sum = partial.addingReportingOverflow(item.count)
            return sum.overflow ? Int.max : sum.partialValue
        }
        return LedgerReadout(
            backup: backup, catalog: catalog, focus: selected ?? subscription ?? backup.accounts.first,
            spend: backup.accounts.isEmpty ? nil : SpendPresentation(backup: backup, catalog: catalog),
            todayCount: today, events: Schedule.timeline(accounts: backup.accounts, expiries: backup.expiries, now: now)
        )
    }

    @ViewBuilder
    private func overviewStage(now: Date, ledger: LedgerReadout?) -> some View {
        #if os(macOS)
        if onShowCodex != nil {
            GeometryReader { proxy in
                let width = max(0, min(1120, proxy.size.width - 56))
                ScrollView {
                    pageContent(now: now, width: width, ledger: nil)
                        .frame(width: width, alignment: .topLeading)
                        .padding(.top, 12).padding(.bottom, 32)
                        .frame(maxWidth: .infinity)
                }
            }
        } else {
            ContinuumPageShell(title: "订阅与余额") {
                Button { sheet = .guide } label: { Image(systemName: "questionmark.circle") }
                    .buttonStyle(.plain).help("使用指南").accessibilityIdentifier("home.guide")
                if ledger?.focus != nil {
                    Button { sheet = .account(.blank(catalog: store.catalog)) } label: {
                        Label("添加服务", systemImage: "plus")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                    .accessibilityIdentifier("home.add-account")
                } else {
                    Button { sheet = .calendar } label: { Label("日历", systemImage: "calendar") }
                        .buttonStyle(ContinuumGlassButtonStyle()).accessibilityIdentifier("home.calendar")
                }
            } content: { width in
                pageContent(now: now, width: width, ledger: ledger)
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
                    overview(spend: spend, accountCount: ledger.backup.accounts.count, today: ledger.todayCount,
                             compact: width < 720 || typeSize.isAccessibilitySize)
                        .padding(.top, -10)
                }
            }
            #endif
            if let onShowCodex {
                HomeWorkspace(now: now, width: width, onOpenQuota: onShowCodex,
                              onOpenTrends: onShowTrends, onOpenDispatch: onShowDispatch)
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
                            FocusAccountCard(account: account, backup: ledger.backup, catalog: ledger.catalog, now: now,
                                             edit: { sheet = .account(account) }, onFeedback: showFeedback)
                                .id(account.id)
                                .transition(TokenfieldMotion.stageTransition(forward: true, reduceMotion: reduceMotion))
                                .continuumScrollBand()
                            #if os(iOS)
                            recentUsageCard
                            otherAccounts(ledger)
                                .continuumScrollBand()
                            #endif
                        }
                        .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: account.id)
                    } trailing: {
                        VStack(spacing: 20) {
                            timeline(ledger, now: now)
                                .continuumScrollBand()
                            spendCard(spend)
                                .continuumScrollBand()
                            #if os(iOS)
                            if ledger.backup.usage.isEmpty { gettingStarted(ledger.backup).continuumScrollBand() }
                            #endif
                            completedExpiries(ledger.backup.expiries)
                        }
                    }
                } else {
                    #if os(macOS)
                    MacEmptyLedger(onAdd: { sheet = .account(.blank(catalog: store.catalog)) },
                                   onCompare: onShowCompare)
                        .continuumScrollBand()
                    timeline(ledger, now: now)
                        .continuumScrollBand()
                    completedExpiries(ledger.backup.expiries)
                    #else
                    AdaptiveColumns(wide: width >= 720 && !typeSize.isAccessibilitySize) {
                        VStack(spacing: 20) { emptyCard }
                    } trailing: {
                        VStack(spacing: 20) {
                            gettingStarted(ledger.backup)
                            timeline(ledger, now: now)
                            completedExpiries(ledger.backup.expiries)
                        }
                    }
                    #endif
                }
            }
        }
    }

    #if os(iOS)
    @ViewBuilder private var recentUsageCard: some View {
        let rows = store.usage.sorted {
            ($0.day, $0.id) > ($1.day, $1.id)
        }.prefix(3)
        if !rows.isEmpty {
            ContinuumCard {
                SectionHeading(title: "最近用量记录")
                ForEach(rows) { row in
                    let name = store.accounts.first { $0.id == row.accountId }?.name
                    LabeledContent(name ?? "服务用量", value: "\(row.day) · \(row.intensity.usageTitle) \(row.count) 次")
                        .font(.subheadline)
                }
            }
        }
    }
    #endif

    private func overview(spend: SpendPresentation, accountCount: Int, today: Int, compact: Bool) -> some View {
        ContinuumCard(padding: 20, cornerRadius: 20) {
            if compact {
                VStack(alignment: .leading, spacing: 14) {
                    overviewAmount(spend)
                    Divider()
                    HStack {
                        Label("\(accountCount) 个服务", systemImage: "rectangle.stack")
                        Spacer()
                        Text("今天记下 \(today) 次").monospacedDigit().modifier(NativeNumericFeedback())
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            } else {
                HStack(alignment: .center, spacing: 24) {
                    overviewAmount(spend)
                    Spacer(minLength: 16)
                    HStack(spacing: 22) {
                        SummaryMetric(title: "正在管理", value: "\(accountCount) 个服务", symbol: "rectangle.stack")
                            .frame(width: 136)
                        Rectangle()
                            .fill(Color.primary.opacity(0.09))
                            .frame(width: 1, height: 42)
                        SummaryMetric(title: "今天记下", value: "\(today) 次", symbol: "checkmark.circle")
                            .frame(width: 120)
                    }
                }
            }
        }
    }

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
                .font(.system(size: 36, weight: .bold, design: .default))
                .monospacedDigit()
                .modifier(NativeNumericFeedback())
                .fixedSize(horizontal: false, vertical: true)
            Text("按你填写的订阅与余额费用汇总").font(.caption).foregroundStyle(.secondary)
        }
    }

    #if os(macOS)
    private func ledgerSummary(_ ledger: LedgerReadout, account: Account, spend: SpendPresentation, width: CGFloat, now: Date) -> some View {
        let stacked = width < 710 || typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 24))
        return layout {
            VStack(alignment: .leading, spacing: 12) {
                overviewAmount(spend)
                HStack {
                    Text("\(ledger.backup.accounts.count) 个服务")
                    Spacer()
                    Text("今天记下 \(ledger.todayCount) 次")
                }.font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Divider()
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
                                    .background(.primary.opacity(selected ? 0.068 : 0), in: RoundedRectangle(cornerRadius: 9))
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
            .padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .topLeading)

            LedgerTicketDeck(accounts: ledger.backup.accounts, events: ledger.events, catalog: ledger.catalog,
                             settings: ledger.backup.settings, now: now, selected: account,
                             onSelect: { selectedAccountID = $0 }, onEdit: { sheet = .account($0) }, onCalendar: { sheet = .calendar })
                .frame(width: stacked ? nil : min(390, width * 0.46))
        }
    }
    #endif

    private func gettingStarted(_ backup: Backup) -> some View {
        ContinuumCard {
            HStack {
                SectionHeading(title: "开始使用", subtitle: "添加、记录，再查看月报")
                Button { sheet = .guide } label: { Image(systemName: "arrow.up.right") }
                    .frame(minWidth: 36, minHeight: 36).accessibilityLabel("查看使用指南")
            }
            NumberedGuideRow(number: 1, title: "添加服务", detail: "选择你在用的 AI，核对实际费用。", complete: !backup.accounts.isEmpty)
            NumberedGuideRow(number: 2, title: "记一次用量", detail: "用完点一下用途，记错可以撤销。", complete: !backup.usage.isEmpty)
            NumberedGuideRow(number: 3, title: "看看本月花费", detail: "月报会自动汇总，月底可以保存。", complete: !backup.statements.isEmpty)
        }
    }

    private func showFeedback(_ text: String) {
        feedbackTask?.cancel()
        withAnimation(TokenfieldMotion.interactive(reduceMotion: reduceMotion)) { feedback = text }
        feedbackTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(2.4)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(TokenfieldMotion.interactive(reduceMotion: reduceMotion)) { feedback = nil }
        }
    }

    #if os(iOS)
    private var emptyCard: some View {
        ContinuumCard {
            Image(systemName: "rectangle.stack.badge.plus").font(.largeTitle).foregroundStyle(.secondary).padding(.bottom, 4)
            Text("添加你正在用的 AI").font(.title2.weight(.semibold))
            Text("记下订阅费用或余额。之后可以一键记录用量，查看重置时间与本月花费。")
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
        Button(action: onShowCompare) { Text("费用对比").nativeExpandedActionLabel() }
            .modifier(SecondaryActionStyle())
            .fixedSize(horizontal: !NativeLayoutMetrics.expandedActions && !typeSize.isAccessibilitySize, vertical: true)
        NavigationLink { BackupCenterView(openImportOnAppear: true) } label: { Text("导入已有备份").nativeExpandedActionLabel() }
            .modifier(SecondaryActionStyle())
            .accessibilityIdentifier("home.import-backup")
            .fixedSize(horizontal: !NativeLayoutMetrics.expandedActions && !typeSize.isAccessibilitySize, vertical: true)
    }
    #endif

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

    private func spendCard(_ spend: SpendPresentation) -> some View {
        let slices = spend.slices
        return Button(action: onShowReport) {
            ContinuumCard(interactive: true) {
                HStack {
                    Text("支出构成").font(.headline)
                    Spacer()
                    Label("月报", systemImage: "chevron.right").font(.subheadline.weight(.medium)).foregroundStyle(BrandPalette.accent)
                }
                Text("每个服务的月度花费占比").font(.caption).foregroundStyle(.secondary)
                if spend.hasSpend {
                    GeometryReader { geometry in
                        HStack(spacing: 2.5) {
                            ForEach(slices) { slice in
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(NativeFormat.color(slice.color))
                                    .frame(width: max(4, (geometry.size.width - CGFloat(max(0, slices.count - 1)) * 2.5) * spend.fraction(for: slice)))
                            }
                        }
                    }.frame(height: 9).accessibilityHidden(true)
                }
                ForEach(slices) { slice in
                    HStack {
                        Circle().fill(NativeFormat.color(slice.color)).frame(width: 8, height: 8)
                        Text(slice.account.name).font(.subheadline)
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

private struct FocusAccountCard: View {
    @Environment(AppStore.self) private var store
    let account: Account
    let backup: Backup
    let catalog: Catalog
    let now: Date
    let edit: () -> Void
    let onFeedback: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var todayCount: Int {
        let day = DateCodec.day(now)
        return backup.usage.lazy.filter { $0.accountId == account.id && $0.day == day }.reduce(0) {
            let (sum, overflow) = $0.addingReportingOverflow($1.count)
            return overflow ? Int.max : sum
        }
    }

    var body: some View {
        ContinuumCard {
            Button(action: edit) {
                HStack(spacing: 12) {
                    ProviderBadge(provider: catalog.provider(account.provider), size: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(account.name).font(.title3.weight(.bold))
                        Text(catalog.plans.first { $0.id == account.planId }?.name ?? account.billing.label)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.account.\(account.id)")

            if let reset = Schedule.nextReset(account, now: now) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.clockwise")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(BrandPalette.accent)
                        .frame(width: 34, height: 34)
                        .background(BrandPalette.accent.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AppLocalization.localize(Schedule.countdown(reset, now: now)))
                            .font(.headline.weight(.semibold)).monospacedDigit()
                        Text("重置于 \(reset.formatted(.dateTime.month().day().hour().minute()))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            SectionHeading(title: "快捷记一次用量", subtitle: "手动记次数，不代表官方剩余额度。")

            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                let categories = Intensity.allCases
                ForEach(Array(stride(from: 0, to: categories.count, by: 2)), id: \.self) { first in
                    GridRow {
                        ForEach(categories[first...].prefix(2), id: \.self) { intensity in
                            Button {
                                withAnimation(TokenfieldMotion.interactive(reduceMotion: reduceMotion)) {
                                    if store.logUsage(accountID: account.id, intensity: intensity) {
                                        onFeedback("已记录 1 次 · \(intensity.usageTitle)")
                                    }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: usageSymbol(intensity.rawValue))
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(BrandPalette.accent)
                                    Text(LocalizedStringKey(intensity.usageTitle))
                                        .font(.subheadline.weight(.medium))
                                    Spacer(minLength: 0)
                                    Image(systemName: "plus")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity)
                                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .cohesiveInteractive(cornerRadius: 12)
                            .accessibilityHint("为 \(account.name) 记录一次\(intensity.usageTitle)，可撤销")
                            .accessibilityIdentifier("home.log.\(intensity.rawValue)")
                        }
                    }
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack { usageCount; Spacer(minLength: 8); undoAction }
                VStack(alignment: .leading, spacing: 4) { usageCount; undoAction }
            }
            Divider()
            DisclosureGroup("看看这个周期用得值不值") { valueSection.padding(.top, 12) }
                .font(.subheadline)
                .accessibilityIdentifier("home.value-details")
        }
        #if os(iOS)
        .sensoryFeedback(.success, trigger: todayCount)
        #endif
    }

    private var usageCount: some View {
        Text("今天 \(todayCount) 次").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            .modifier(NativeNumericFeedback())
    }

    @ViewBuilder private var undoAction: some View {
        if let entry = store.undoableUsage(accountID: account.id) {
            Button("撤销上次\(entry.intensity.usageTitle)") {
                withAnimation(TokenfieldMotion.interactive(reduceMotion: reduceMotion)) {
                    if store.undoLastUsage(accountID: account.id) { onFeedback("已撤销上次记录") }
                }
            }
            .buttonStyle(ContinuumGlassButtonStyle())
            .accessibilityHint("撤销本机在 \(entry.day) 记下的一次用量")
            .accessibilityIdentifier("home.undo-usage")
        }
    }

    @ViewBuilder private var valueSection: some View {
        let report = Finance.valueReport(account: account, usage: backup.usage, settings: backup.settings,
                                         model: catalog.models.first { $0.id == account.modelId }, now: now)
        HStack {
            Text("这个周期用得值不值").font(.subheadline.weight(.medium))
            Spacer(minLength: 8)
            Text("已过 \(Int((report.elapsed * 100).rounded()))%").font(.caption).foregroundStyle(.secondary)
        }
        if report.verdict == .unknown {
            Text(account.modelId == nil ? "编辑账号选择一个对照的 API 模型，就能估算同样用量按量付费要多少钱。" : "每次用完点一下上面的按钮，用几天就能估算会员值不值。")
                .font(.subheadline).foregroundStyle(.secondary)
        } else {
            Text(NativeFormat.displayMoney(cny: report.apiEquivalent, settings: backup.settings)).font(.title.bold()).monospacedDigit().modifier(NativeNumericFeedback())
            Text("预计按量付费等价 · 会员 \(NativeFormat.displayMoney(cny: report.fee, settings: backup.settings))").font(.caption).foregroundStyle(.secondary)
            if let progress = NativeFormat.progressValue(numerator: report.apiEquivalent, denominator: report.fee) {
                ProgressView(value: progress)
                    .tint(report.verdict == .great ? .green : BrandPalette.accent)
                    .animation(TokenfieldMotion.meter(reduceMotion: reduceMotion), value: progress)
            }
            Text(verdictText(report.verdict)).font(.subheadline).foregroundStyle(.secondary)
            if report.limitDays > 0 {
                Text("这周期有 \(report.limitDays) 天碰到了上限。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func verdictText(_ verdict: Verdict) -> String {
        switch verdict {
        case .great: return "按目前用量，会员比按量付费划算。"
        case .ok: return "用到月费的一半以上了，再多用点就回本。"
        case .low: return "按目前用量，换成按量付费会更省。"
        case .unknown: return ""
        }
    }
}
