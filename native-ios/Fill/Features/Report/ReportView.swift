import SwiftUI
import FillCore
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif

struct ReportView: View {
    var ledgerSegment: Binding<Int>? = nil
    @Environment(AppStore.self) private var store
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shared: SharedFile?
    @State private var sheet: ReportSheet?
    @State private var selectedStatementID: String?
    @State private var pendingOverwrite: MonthlyStatement?
    @State private var confirmingOverwrite = false
    @State private var confirmingDelete = false
    @State private var rendering = false
    @Namespace private var monthRail

    private var selectedStatement: MonthlyStatement? {
        store.statements.first { $0.id == selectedStatementID }
    }
    private var displayedBackup: Backup { selectedStatement?.reportBackup ?? store.backup }
    private var savedStatements: [MonthlyStatement] { store.statements.sorted { $0.month > $1.month } }

    var body: some View {
        Group {
            #if os(macOS)
            FixedWorkspacePane(headerHeight: 34) {
                WorkspaceActionStrip {
                    if let ledgerSegment {
                        CohesiveSegmentedBar(items: [.init(0, "我的订阅"), .init(1, "月度账单")],
                                             selection: ledgerSegment, expandsHorizontally: false, label: "账本", compact: true)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                } trailing: {
                    Button(action: addHistory) {
                        Label("补录月份", systemImage: "plus")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .accessibilityIdentifier("report.add-history")

                    Button(action: exportImage) {
                        Label(rendering ? "正在生成…" : exportButtonTitle, systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                    .disabled(displayedBackup.accounts.isEmpty || rendering)
                    .accessibilityIdentifier("report.share")
                }
            } content: { width, height in
                macSingleScreenReport(width: width, height: height)
            }
            #else
            ExperiencePage(maximumWidth: 1120) { width in
                reportBody(width: width)
            }
            .localizedNavigationTitle("月报").nativeInlineTitle()
            #endif
        }
        .workspaceSheet(item: $sheet) { destination in
            switch destination {
            case .editor(let statement, let existing):
                MonthlyStatementEditor(statement: statement, isExisting: existing) { saved in
                    selectedStatementID = saved.id
                    shared = nil
                }
            #if os(iOS)
            case .share(let file): ShareSheet(file: file.url)
            #endif
            }
        }
        .alert("覆盖 \(pendingOverwrite?.month ?? "") 的已保存月报？", isPresented: $confirmingOverwrite, presenting: pendingOverwrite) { statement in
            Button("覆盖保存", role: .destructive) {
                saveAndSelect(statement)
                pendingOverwrite = nil
            }
            Button("取消", role: .cancel) { pendingOverwrite = nil }
        } message: { _ in Text("将用当前费用替换这份月报。") }
        .alert("删除 \(selectedStatement?.month ?? "") 的月报？", isPresented: $confirmingDelete, presenting: selectedStatement) { statement in
            Button("删除月报", role: .destructive) {
                if selectedStatementID == statement.id, store.deleteStatement(id: statement.id) {
                    selectedStatementID = nil
                    shared = nil
                }
            }
            Button("取消", role: .cancel) { }
        } message: { _ in Text("实时账号和其他月份不受影响。") }
        .onChange(of: selectedStatementID) { _, _ in shared = nil }
        .onChange(of: store.statements) { _, statements in
            if let selectedStatementID, !statements.contains(where: { $0.id == selectedStatementID }) {
                self.selectedStatementID = nil
            }
        }
    }

    #if os(macOS)
    private func macSingleScreenReport(width: CGFloat, height: CGFloat) -> some View {
        let deckWidth = width
        let usableW = max(1, deckWidth - 1)
        let leftW = usableW * 0.34
        let rightW = usableW - leftW

        return HStack(alignment: .top, spacing: 0) {
            // Left 34%: Month Archive List (fills full height cleanly)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("月份归档").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                    Spacer()
                    Text(selectedStatement == nil ? "实时" : "已保存")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(selectedStatement == nil ? BrandPalette.ink : BrandPalette.signal)
                        .padding(.horizontal, 8).padding(.vertical, 2.5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .accessibilityIdentifier("report.save-status")
                }
                Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                VStack(alignment: .leading, spacing: 4) {
                    monthOptionRow(
                        id: nil,
                        title: "本月实时预览",
                        subtitle: "随当前账本实时更新",
                        symbol: "calendar"
                    )
                    ForEach(savedStatements.prefix(8)) { statement in
                        monthOptionRow(
                            id: statement.id,
                            title: statement.month,
                            subtitle: "\(statement.accounts.count) 个服务 · 已存档",
                            symbol: "bookmark.fill"
                        )
                        .accessibilityIdentifier("report.month.\(statement.month)")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("report.month-picker")

                if displayedBackup.accounts.isEmpty {
                    Text(selectedStatement == nil ? "添加服务后会生成月报。" : "可点「编辑」补充这份月报的费用。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)
                Rectangle().fill(BrandPalette.hairline()).frame(height: 1)
                monthActions
            }
            .padding(FillDesignTokens.space5)
            .frame(width: leftW, height: height, alignment: .topLeading)

            Rectangle()
                .fill(BrandPalette.hairline())
                .frame(width: 1, height: height)

            // Right 66%: ReportCard Preview Stage (fills full height cleanly)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("账单预览").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                    Spacer()
                    Text(selectedStatement == nil ? "归档后保留此刻快照，不受后续编辑影响" : "已存档快照")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Rectangle().fill(BrandPalette.hairline()).frame(height: 1)
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    ReportCard(backup: displayedBackup, catalog: store.catalog,
                               context: reportContext(liveDate: timeline.date))
                }
                .id(selectedStatementID ?? "live")
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity, alignment: .center)
                .animation(FillMotion.page(reduceMotion: reduceMotion), value: selectedStatementID)
                Spacer(minLength: 0)
            }
            .padding(FillDesignTokens.space5)
            .frame(width: rightW, height: height, alignment: .topLeading)
        }
        .frame(width: deckWidth, height: height, alignment: .topLeading)
        .background { ReadingSurface(radius: InstrumentMetrics.stageRadius, emphasized: true) }
    }
    #endif

    private func reportBody(width: CGFloat) -> some View {
        let wide = width >= 740 && !typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 20) {
            AdaptiveColumns(wide: wide) {
                VStack(spacing: 18) {
                    monthTimelineCard
                    if displayedBackup.accounts.isEmpty {
                        ContinuumCard {
                            Text(selectedStatement == nil ? "添加服务后会生成月报。" : "可点「编辑」补充这份月报的费用。")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            } trailing: {
                VStack(spacing: 16) {
                    TimelineView(.periodic(from: .now, by: 60)) { timeline in
                        ReportCard(backup: displayedBackup, catalog: store.catalog,
                                   context: reportContext(liveDate: timeline.date))
                    }
                    .id(selectedStatementID ?? "live")
                    .transition(FillMotion.stageTransition(forward: true, reduceMotion: reduceMotion))
                    .animation(FillMotion.page(reduceMotion: reduceMotion), value: selectedStatementID)
                    .frame(maxWidth: 440)
                    .frame(maxWidth: .infinity)
                }
            }

        }
    }

    private var monthTimelineCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 20) {
            HStack {
                SectionHeading(title: "月份归档")
                Spacer()
                Text(selectedStatement == nil ? "实时" : "已保存")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selectedStatement == nil ? BrandPalette.accent : Color(red: 0.20, green: 0.72, blue: 0.48))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((selectedStatement == nil ? BrandPalette.accent : Color.green).opacity(0.12), in: Capsule())
                    .accessibilityIdentifier("report.save-status")
            }

            VStack(spacing: 6) {
                monthOptionRow(
                    id: nil,
                    title: "本月实时预览",
                    subtitle: "随当前账本实时更新",
                    symbol: "calendar"
                )
                ForEach(savedStatements) { statement in
                    monthOptionRow(
                        id: statement.id,
                        title: statement.month,
                        subtitle: "\(statement.accounts.count) 个服务 · 已存档",
                        symbol: "bookmark.fill"
                    )
                    .accessibilityIdentifier("report.month.\(statement.month)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("report.month-picker")
            Divider()
            monthActions
        }
    }

    private func monthOptionRow(id: String?, title: String, subtitle: String, symbol: String) -> some View {
        let selected = selectedStatementID == id
        return Button {
            withAnimation(FillMotion.page(reduceMotion: reduceMotion)) {
                selectedStatementID = id
            }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    if selected {
                        Capsule(style: .continuous)
                            .fill(BrandPalette.accent)
                            .frame(width: 3, height: 24)
                            .matchedGeometryEffect(id: "report-month-spine", in: monthRail)
                    } else {
                        Color.clear.frame(width: 3, height: 24)
                    }
                }
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selected ? BrandPalette.accent : Color.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: AppLocalization.tr(title)).font(.subheadline.weight(selected ? .semibold : .medium))
                    Text(verbatim: AppLocalization.tr(subtitle)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(BrandPalette.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(BrandPalette.accent.opacity(0.10))
                        .matchedGeometryEffect(id: "report-month-bg", in: monthRail)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .cohesiveInteractive(cornerRadius: 11)
    }

    private var monthActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let statement = selectedStatement {
                    Button { sheet = .editor(statement, existing: true) } label: {
                        Label("编辑", systemImage: "pencil")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .accessibilityIdentifier("report.edit-history")

                    Button(role: .destructive) { confirmingDelete = true } label: {
                        Label("删除", systemImage: "trash")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .accessibilityIdentifier("report.delete-history")
                } else {
                    Button(action: saveCurrentMonth) {
                        Label("归档本月", systemImage: "bookmark")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .disabled(store.accounts.isEmpty)
                    .accessibilityIdentifier("report.save-current")
                }
                Spacer()
                #if !os(macOS)
                Button(action: addHistory) {
                    Label("补录", systemImage: "plus")
                }
                .buttonStyle(ContinuumGlassButtonStyle())
                .accessibilityIdentifier("report.add-history")
                #endif
            }
            #if !os(macOS)
            Button(action: exportImage) {
                Label(rendering ? "正在生成" : exportButtonTitle, systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .modifier(PrimaryActionStyle())
            .disabled(displayedBackup.accounts.isEmpty || rendering)
            .accessibilityIdentifier("report.share")
            #else
            if let shared {
                ShareLink(item: shared.url) {
                    Label("分享已保存的月报图片", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(ContinuumGlassButtonStyle())
            }
            #endif
        }
    }

    private func reportContext(liveDate: Date = Date()) -> ReportDateContext {
        ReportDateContext(date: selectedStatement.flatMap { StatementMonth.date($0.month) } ?? liveDate)
    }

    private func saveCurrentMonth() {
        let statement = MonthlyStatement(month: StatementMonth.key(for: Date()), accounts: store.accounts, settings: store.settings)
        if store.statements.contains(where: { $0.month == statement.month }) {
            pendingOverwrite = statement
            confirmingOverwrite = true
        } else { saveAndSelect(statement) }
    }

    private func saveAndSelect(_ statement: MonthlyStatement) {
        if store.saveStatement(statement) {
            withAnimation(FillMotion.page(reduceMotion: reduceMotion)) {
                selectedStatementID = store.statements.first { $0.month == statement.month }?.id
            }
            shared = nil
        }
    }

    private func addHistory() {
        let previousMonth = ReportDateContext().calendar.date(byAdding: .month, value: -1, to: Date()) ?? Date()
        let statement = MonthlyStatement(month: StatementMonth.key(for: previousMonth), accounts: store.accounts, settings: store.settings)
        sheet = .editor(statement, existing: false)
    }

    private var exportButtonTitle: String {
        #if os(macOS)
        "保存月报图片"
        #else
        "保存 / 分享图片"
        #endif
    }

    @MainActor private func exportImage() {
        rendering = true
        defer { rendering = false }
        let context = reportContext()
        let backup = displayedBackup
        let renderer = ImageRenderer(content: ReportCard(backup: backup, catalog: store.catalog, context: context)
            .frame(width: 360)
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, AppLocalization.locale(for: AppLocalization.currentPreference))
            .environment(\.dynamicTypeSize, .large))
        renderer.scale = max(3, displayScale)
        #if os(macOS)
        let png = renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        #else
        let png = renderer.uiImage?.pngData()
        #endif
        guard let png else {
            store.errorMessage = "月报图片生成失败，请重试。"; return
        }
        do {
            #if os(macOS)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.nameFieldStringValue = "Fill-\(context.month).png"
            panel.title = "保存月报图片"
            guard panel.runModal() == .OK, let file = panel.url else { return }
            try png.write(to: file, options: .atomic)
            shared = SharedFile(url: file)
            #else
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Fill-\(context.month)-\(UUID().uuidString.prefix(8)).png")
            try png.write(to: file, options: .atomic)
            sheet = .share(SharedFile(url: file))
            #endif
        } catch { store.errorMessage = "无法导出月报：\(error.localizedDescription)" }
    }
}

private enum ReportSheet: Identifiable {
    case editor(MonthlyStatement, existing: Bool)
    #if os(iOS)
    case share(SharedFile)
    #endif
    var id: String {
        switch self {
        case .editor(let statement, _): "editor-" + statement.id
        #if os(iOS)
        case .share(let file): "share-" + file.id.uuidString
        #endif
        }
    }
}

struct ReportCard: View {
    let backup: Backup
    let catalog: Catalog
    var context = ReportDateContext()
    @Environment(\.colorScheme) private var scheme

    private var models: [String] {
        Array(Set(backup.accounts.flatMap { $0.models.components(separatedBy: CharacterSet(charactersIn: ",，、")) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
    }

    var body: some View {
        let spend = SpendPresentation(backup: backup, catalog: catalog)
        let dark = scheme == .dark
        let ink = dark ? Color(red: 0.91, green: 0.96, blue: 1) : Color(red: 0.06, green: 0.15, blue: 0.22)
        let accent = dark ? Color(red: 0.54, green: 0.8, blue: 1) : Color(red: 0.07, green: 0.33, blue: 0.55)
        let paper = dark ? Color(red: 0.09, green: 0.13, blue: 0.18) : Color.white
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        let handle = backup.settings.handle.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        return VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 6) {
                FillMark(remaining: nil).frame(width: 20, height: 20)
                Text(verbatim: "盏 · Fill").font(.system(.headline, design: .serif, weight: .semibold))
                Spacer()
                Text(verbatim: context.month).font(.callout.monospacedDigit().weight(.medium))
            }.foregroundStyle(accent)

            VStack(alignment: .leading, spacing: 6) {
                Text("AI 支出").font(.subheadline.weight(.medium)).foregroundStyle(ink.opacity(0.78))
                Text(verbatim: spend.totalMoney)
                    .font(.system(size: 48, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.38)
                Text("平均每天 \(spend.dailyMoney(days: context.days)) · \(backup.accounts.count) 个服务")
                    .font(.callout.monospacedDigit()).foregroundStyle(ink.opacity(0.75))
            }
            if spend.hasSpend {
                SpendDistributionBar(spend: spend).frame(height: 8)
            }
            VStack(spacing: 11) {
                ForEach(spend.slices.prefix(4)) { slice in
                    HStack(spacing: 8) {
                        ProviderBadge(provider: catalog.provider(slice.account.provider), size: 32)
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(ink.opacity(0.10), lineWidth: 0.7))
                        Text(verbatim: slice.account.name)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Text(verbatim: spend.money(for: slice)).monospacedDigit().fontWeight(.medium)
                            .lineLimit(1).minimumScaleFactor(0.68).layoutPriority(1)
                        HStack(spacing: 5) {
                            Circle().fill(NativeFormat.color(slice.color)).frame(width: 6, height: 6)
                            Text("\(spend.percentage(for: slice))%")
                                .font(.callout.monospacedDigit()).foregroundStyle(ink.opacity(0.75))
                        }.frame(minWidth: 47, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
                    }.font(.subheadline)
                }
                if spend.slices.count > 4 {
                    Text("另有 \(spend.slices.count - 4) 个服务")
                        .font(.callout).foregroundStyle(ink.opacity(0.78))
                }
                if !models.isEmpty {
                    Text(verbatim: models.prefix(6).joined(separator: " · "))
                        .font(.caption).foregroundStyle(ink.opacity(0.74))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Text("按账本记录汇总")
                Spacer(minLength: 8)
                if !handle.isEmpty { Text(verbatim: "@" + handle).lineLimit(1) }
            }
            .font(.caption).foregroundStyle(ink.opacity(0.72))
            .padding(.top, 17)
            .overlay(alignment: .top) {
                Canvas { context, size in
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: 0.5))
                    line.addLine(to: CGPoint(x: size.width, y: 0.5))
                    context.stroke(line, with: .color(ink.opacity(0.28)),
                                   style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }.frame(height: 1)
            }
        }
        .foregroundStyle(ink)
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            // A file has no window to sample. Keep the receipt independent from system glass.
            shape.fill(paper)
                .overlay {
                    shape.fill(LinearGradient(colors: [accent.opacity(dark ? 0.11 : 0.075), .clear],
                                              startPoint: .topTrailing, endPoint: .center))
                    shape.strokeBorder(ink.opacity(0.12), lineWidth: 1)
                }
        }
    }
}

/// The ledger and its printable receipt must use the same bar widths.
struct SpendDistributionBar: View {
    let spend: SpendPresentation

    var body: some View {
        // Paint fractions in a bounded track. A free service has no width and
        // a long tail of small charges must never stretch beyond the total.
        Canvas { context, size in
            var offset: CGFloat = 0
            for slice in spend.slices {
                let width = min(size.width - offset, size.width * spend.fraction(for: slice))
                guard width > 0 else { continue }
                let gap = min(1, width * 0.06)
                let bar = CGRect(x: offset + gap, y: 0, width: width - gap * 2, height: size.height)
                context.fill(Path(roundedRect: bar, cornerRadius: min(3, width / 3)),
                             with: .color(NativeFormat.color(slice.color)))
                offset += width
            }
        }
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}
