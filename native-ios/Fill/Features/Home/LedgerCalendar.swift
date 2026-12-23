import SwiftUI
import FillCore

/// The notches and the divider belong to the same native, scalable ticket.
private struct TicketOutline: Shape {
    var fraction: CGFloat
    func path(in rect: CGRect) -> Path {
        let y = rect.height * fraction
        var p = Path(roundedRect: rect, cornerRadius: min(23, rect.height * 0.14), style: .continuous)
        for x in [rect.minX,rect.maxX] {
            p.addEllipse(in: CGRect(x:x-7, y:y-7, width:14,height:14))
        }
        return p
    }
}

struct LedgerTicketDeck: View {
    let accounts: [Account]
    let events: [TimelineEvent]
    let catalog: Catalog
    let settings: AppSettings
    let now: Date
    let selected: Account
    let onSelect: (Int) -> Void
    let onEdit: (Account) -> Void
    let onCalendar: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme

    private var focused: TimelineEvent? {
        events.first { $0.accountID == selected.id && $0.kind == .renew } ??
        events.first { $0.accountID == selected.id }
    }

    private var offset: Int { accounts.firstIndex { $0.id == selected.id } ?? 0 }

    private func move(_ delta: Int) {
        guard accounts.count > 1 else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.32)) {
            onSelect(accounts[(offset + delta + accounts.count) % accounts.count].id)
        }
    }

    private var accent: Color { Color.gray }
    private var paper: Color { Color(white: scheme == .dark ? 0.17 : 1) }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                if let item = focused {
                    let cal = Calendar.current
                    let distance = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: item.date)).day ?? 0
                    VStack(alignment: .leading, spacing: 2) {
                        Text(distance < 0 ? "已过期" : (distance == 0 ? "今天" : "\(distance) 天后"))
                            .font(.title2.bold()).monospacedDigit()
                        Text(item.date, format: .dateTime.month().day().weekday(.wide)).font(.caption)
                    }
                } else {
                    Text("我的服务").font(.title2.bold())
                }
                Spacer()
                if accounts.count > 1, focused != nil, !type.isAccessibilitySize {
                    Text("\(offset + 1) / \(accounts.count)")
                        .font(.subheadline.weight(.medium)).monospacedDigit().opacity(0.92)
                }
                Button(action: onCalendar) {
                    Image(systemName: "calendar").font(.title3)
                        .frame(width: 44,height: 44)
                        .continuumGlass(in: Circle(), interactive: true)
                        .environment(\.colorScheme, .dark)
                }.buttonStyle(WorkspacePressStyle()).accessibilityLabel("打开账本日历")
                    .accessibilityIdentifier("home.calendar")
            }.foregroundStyle(.white)
            ZStack {
                if !type.isAccessibilitySize {
                    ForEach(Array([-1,1]),id: \.self) { side in
                        if accounts.count > 1 {
                            let tint = Color.gray
                            if accounts.count > 3 {
                                ticketPaper(tint: tint.opacity(0.7)).rotationEffect(.degrees(Double(side)*19))
                                    .offset(x:CGFloat(side)*34, y:16)
                            }
                            ticketPaper(tint: tint).rotationEffect(.degrees(Double(side)*11))
                                .offset(x:CGFloat(side)*22, y:9)
                        }
                    }.accessibilityHidden(true)
                }
                Button { onEdit(selected) } label: {
                    VStack(spacing: 0) {
                        VStack(spacing: 6) {
                            ProviderBadge(provider: catalog.provider(selected.provider),size: 51)
                                .shadow(color:.black.opacity(0.14),radius:5,y:2)
                            Text(selected.name).font(.headline).lineLimit(2).minimumScaleFactor(0.78)
                            Text(focused.map { $0.date.formatted(.dateTime.month().day()) + " " + $0.kind.label } ?? (selected.billing == .subscription ? "订阅" : "按量计费"))
                                .font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity, minHeight:135)
                        Rectangle().fill(.clear).frame(height: 1)
                            .overlay { Line().stroke(.secondary.opacity(0.44),style:.init(lineWidth:1,dash:[4,4])) }
                            .padding(.horizontal,17)
                        VStack(spacing: 2) {
                            if selected.billing == .subscription {
                                Text(NativeFormat.convertedMoney(selected.monthlyCost,currency:selected.currency,settings:settings))
                                    .font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.55)
                                Text(NativeFormat.money(selected.monthlyCost,currency:selected.currency) + " / 月")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else if selected.billing == .balance, let balance = selected.balance {
                                Text(NativeFormat.money(balance, currency: selected.currency))
                                    .font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.6)
                                Text("余额").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("按量计费").font(.headline)
                                Text("查看服务详情").font(.caption).foregroundStyle(.secondary)
                            }
                        }.frame(minHeight:77)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal,10)
                    .frame(maxWidth:type.isAccessibilitySize ? .infinity : 164)
                    .background(ticketPaper(tint:accent))
                    .id(selected.id)
                }
                .buttonStyle(WorkspacePressStyle())
                .accessibilityHint("编辑服务")
                .accessibilityIdentifier("ledger.ticket")
            }
            .frame(maxWidth:.infinity).padding(.vertical,18)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance:24).onEnded { value in
                if abs(value.translation.width) > max(38,abs(value.translation.height)) {
                    move(value.translation.width < 0 ? 1 : -1)
                }
            })
            if accounts.count > 1 {
                HStack {
                    Button { move(-1) } label: { Image(systemName:"chevron.left").frame(width:44,height:44).continuumGlass(in: Circle(), interactive: true) }
                        .accessibilityLabel("上一个服务")
                    Spacer()
                    if let focused, !type.isAccessibilitySize {
                        dateScale(center: focused.date)
                    } else {
                        Text("\(offset + 1) / \(accounts.count)").font(.callout.weight(.medium)).monospacedDigit()
                    }
                    Spacer()
                    Button { move(1) } label: { Image(systemName:"chevron.right").frame(width:44,height:44).continuumGlass(in: Circle(), interactive: true) }
                        .accessibilityLabel("下一个服务")
                }.foregroundStyle(.white).buttonStyle(WorkspacePressStyle())
            }
        }
        .padding(.horizontal,18).padding(.top,18).padding(.bottom,8)
        .background {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            ZStack {
                LinearGradient(colors: [Color(white: 0.10), Color(white: 0.25)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if !opaque {
                    RadialGradient(colors: [Color.white.opacity(0.14), .clear],
                                   center: UnitPoint(x: 0.54, y: 0.63), startRadius: 24, endRadius: 238)
                    // Edge light around the ticket stack, separate from the dated ticks.
                    Color.clear.overlay {
                        ForEach(0..<3, id: \.self) { index in
                            Ellipse()
                                .stroke(.white.opacity(0.10 - Double(index) * 0.022), lineWidth: 0.8)
                                .frame(width: 376 + CGFloat(index) * 47, height: 150 + CGFloat(index) * 21)
                                .rotationEffect(.degrees(-18))
                                .offset(y: 22)
                        }
                    }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.13), lineWidth: 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func dateScale(center: Date) -> some View {
        HStack(spacing: 0) {
            ForEach(-3...3, id: \.self) { delta in
                let day = Calendar.current.date(byAdding: .day, value: delta, to: center) ?? center
                VStack(spacing: 5) {
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(-1...1, id: \.self) { mark in
                            let active = delta == 0 && mark == 0
                            Capsule()
                                .fill(.white.opacity(active ? 1 : (mark == 0 ? 0.65 : 0.31)))
                                .frame(width: active ? 2 : 1, height: active ? 19 : (mark == 0 ? 11 : 6))
                                .frame(maxWidth: .infinity)
                        }
                    }.frame(height: 19, alignment: .bottom)
                    Text(verbatim: String(Calendar.current.component(.day, from: day)))
                        .font(.caption.weight(delta == 0 ? .bold : .regular))
                        .monospacedDigit().opacity(delta == 0 ? 1 : 0.8)
                }.frame(maxWidth: .infinity)
            }
        }.accessibilityHidden(true)
    }

    private func ticketPaper(tint: Color) -> some View {
        TicketOutline(fraction:0.638)
            .fill(LinearGradient(colors:[paper,paper.opacity(0.88)],startPoint:.top,endPoint:.bottom),
                  style:FillStyle(eoFill:true))
            .background(TicketOutline(fraction:0.638).fill(tint,style:FillStyle(eoFill:true)))
            .clipped()
            .frame(maxWidth:type.isAccessibilitySize ? .infinity : 164, maxHeight:type.isAccessibilitySize ? .infinity : 213)
            .shadow(color:.black.opacity(0.22),radius:7,y:5)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var line = Path()
            line.move(to: CGPoint(x:0,y:rect.midY))
            line.addLine(to: CGPoint(x:rect.width,y:rect.midY))
            return line
        }
    }
}

struct LedgerCalendar: View {
    let backup: Backup
    let catalog: Catalog
    let events: [TimelineEvent]
    let today: Date
    @State private var date: Date
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorSchemeContrast) private var contrast
    private var calendar: Calendar { Calendar(identifier: .gregorian) }

    private func monthSummary(_ month: Date, accounts: [Int: Account]) -> some View {
        let renewing = events.compactMap { event -> Account? in
            guard event.kind == .renew, event.date >= today, calendar.isDate(event.date, equalTo: month, toGranularity: .month),
                  let id = event.accountID else { return nil }
            return accounts[id]
        }
        let amount = renewing.reduce(0.0) {
            $0 + Finance.convert($1.monthlyCost, from: $1.currency, to: .cny, settings: backup.settings)
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(month,format:.dateTime.year().month(.wide)).font(.title2.bold())
                Spacer(minLength: 8)
                HStack(spacing: 0) {
                    arrow(-1)
                    Divider().frame(height: 14)
                    arrow(1)
                }
                .continuumGlass(in: Capsule())
            }
            if !renewing.isEmpty {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                layout {
                    Text(NativeFormat.displayMoney(cny: amount, settings: backup.settings))
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.64)
                    if !type.isAccessibilitySize { Spacer(minLength: 4) }
                    Text("\(renewing.count) 项待续费 · 月费估算").font(.callout)
                }
            }
        }.foregroundStyle(.white).environment(\.colorScheme, .dark)
    }

    init(backup: Backup, catalog: Catalog, events: [TimelineEvent], today: Date, selection: Date? = nil) {
        self.backup = backup
        self.catalog = catalog
        self.events = events
        self.today = today
        _date = State(initialValue: selection ?? today)
    }

    var body: some View {
        let month = calendar.dateInterval(of:.month,for:date)?.start ?? date
        let firstIndex = (calendar.component(.weekday,from:month) + 5) % 7
        let dayCount = calendar.range(of:.day,in:.month,for:date)?.count ?? 30
        let records = Dictionary(grouping: backup.usage, by: \.day)
        let plans = Dictionary(grouping: events, by: { DateCodec.day($0.date) })
        let key = DateCodec.day(date)
        let usages = records[key] ?? []
        let scheduled = plans[key] ?? []
        let grouped = Dictionary(grouping:usages,by:\.accountId)
        let byID = Dictionary(backup.accounts.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text("账本日历").font(.headline)
                Spacer(minLength: 4)
                Button("今天") { date = today }.buttonStyle(WorkspacePressStyle()).frame(minHeight: 44).padding(.horizontal, 12).continuumGlass(in: Capsule(), interactive: true)
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
                    .buttonStyle(WorkspacePressStyle()).fontWeight(.semibold).frame(minHeight: 44).padding(.horizontal, 12).continuumGlass(in: Capsule(), interactive: true)
            }
            .foregroundStyle(.white).padding(.horizontal, 20).padding(.vertical, 6)
            .background(BrandPalette.calendarHeader)
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    monthSummary(month, accounts: byID).padding(.horizontal, 4)
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(minimum:20),spacing:6),count:7),spacing:7) {
                        ForEach(["一","二","三","四","五","六","日"],id:\.self) { name in
                            Text(name).font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(0..<firstIndex,id:\.self) { _ in Color.clear.frame(height:1) }
                        ForEach(0..<dayCount,id:\.self) { offset in
                            if let day = calendar.date(byAdding:.day,value:offset,to:month) {
                                let k = DateCodec.day(day)
                                let linked = plans[k]?.first?.accountID ?? records[k]?.first?.accountId
                                dayButton(day, account: linked.flatMap { byID[$0] },
                                          marked: !(plans[k] ?? []).isEmpty || !(records[k] ?? []).isEmpty)
                            }
                        }
                    }
                    .padding(10)
                    .background {
                        let outline = RoundedRectangle(cornerRadius: 23, style: .continuous)
                        if opaque || contrast == .increased {
                            outline.fill(Color.nativeCardBackground)
                        } else {
                            outline.fill(.regularMaterial)
                                .overlay(outline.fill(Color.nativeCardBackground.opacity(0.72)))
                        }
                        outline.strokeBorder(BrandPalette.hairline(increasedContrast: contrast == .increased))
                    }
                    Text(date, format: .dateTime.month().day().weekday(.wide))
                        .font(.headline).contentTransition(.opacity)
                    if scheduled.isEmpty && usages.isEmpty {
                        Label("当天没有日程",systemImage:"calendar")
                            .font(.callout).foregroundStyle(.secondary).padding(.vertical,12)
                    }
                    ForEach(scheduled) { item in
                        let account = item.accountID.flatMap { byID[$0] }
                        let amount = account.flatMap { a in
                            item.kind == .renew ? NativeFormat.convertedMoney(a.monthlyCost,currency:a.currency,settings:backup.settings) : nil
                        }
                        entry(account, name:item.title, value:amount ?? item.kind.label)
                    }
                    if !grouped.isEmpty {
                        Text("历史手记").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    }
                    ForEach(grouped.keys.sorted(), id:\.self) { id in
                        let owner = byID[id]
                        let count = grouped[id]?.reduce(0) { sum,item in
                            let value = sum.addingReportingOverflow(item.count)
                            return value.overflow ? Int.max : value.partialValue
                        } ?? 0
                        entry(owner, name:owner?.name ?? "服务用量",value:"\(count) 次")
                    }
                    Text("标记来自账本用量、到期日和各服务下一次续费或重置。金额为账本预估。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .animation(FillMotion.page(reduceMotion: reduceMotion), value: month)
                .animation(FillMotion.selection(reduceMotion: reduceMotion), value: key)
                .padding(.horizontal,16).padding(.bottom,24)
                .background(alignment: .top) {
                    LinearGradient(stops: [.init(color: BrandPalette.calendarHeader, location: 0),
                                           .init(color: BrandPalette.calendarHeader, location: 0.4),
                                           .init(color: Color.nativePageBackground, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: type.isAccessibilitySize ? 560 : 410)
                }
            }
        }
        .background(Color.nativePageBackground)
        #if os(macOS)
        .onExitCommand { dismiss() }
        .frame(width:460,height:590)
        #endif
    }

    private func arrow(_ delta:Int) -> some View {
        Button {
            if let next = calendar.date(byAdding:.month,value:delta,to:date) { date = next }
        } label: {
            Image(systemName:delta < 0 ? "chevron.left" : "chevron.right").frame(width:44,height:44)
                .continuumGlass(in: Circle(), interactive: true)
        }.buttonStyle(WorkspacePressStyle()).accessibilityLabel(delta < 0 ? "上个月" : "下个月")
    }

    private func dayButton(_ day:Date, account:Account?, marked:Bool) -> some View {
        let selected = calendar.isDate(date,inSameDayAs:day)
        let isToday = calendar.isDate(today,inSameDayAs:day)
        return Button { date = day } label: {
            ZStack {
                RoundedRectangle(cornerRadius:11,style:.continuous)
                    .fill(selected ? Color.primary : Color.primary.opacity(scheme == .dark ? 0.13 : 0.055))
                if let account {
                    ProviderBadge(provider:catalog.provider(account.provider),size:29)
                        .shadow(color:.black.opacity(0.15),radius:2,y:2)
                } else {
                    Text(String(calendar.component(.day, from: day))).font(.callout.monospacedDigit())
                        .foregroundStyle(selected ? (scheme == .dark ? Color.black : Color.white) : Color.primary)
                }
            }
            .frame(maxWidth:.infinity,minHeight:44)
            .overlay {
                if selected && account != nil {
                    RoundedRectangle(cornerRadius: 11).strokeBorder(Color.primary, lineWidth: 2)
                }
            }
            .overlay(alignment:.bottom) {
                if isToday || marked {
                    Capsule().fill(isToday ? Color.primary : Color.secondary)
                        .frame(width:13,height:3).offset(y:3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkspacePressStyle())
        .accessibilityLabel(DateCodec.day(day) + (isToday ? "，今天" : "") + (account.map { "，" + $0.name } ?? "") + (marked ? "，有记录" : ""))
        .accessibilityIdentifier("ledger.day." + DateCodec.day(day))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func entry(_ account:Account?,name:String,value:String) -> some View {
        HStack(spacing:12) {
            if let account { ProviderBadge(provider:catalog.provider(account.provider)) }
            else { Image(systemName:"calendar.badge.clock") }
            Text(name).font(.callout.weight(.medium))
            Spacer(minLength:4)
            Divider().frame(height:34)
            Text(value).font(.headline.monospacedDigit())
        }.padding(14)
        .background(Color.nativeCardBackground, in:RoundedRectangle(cornerRadius:15))
    }
}
