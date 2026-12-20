import SwiftUI
import TokenfieldCore
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif

struct ReportView: View {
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
            ContinuumPageShell(
                eyebrow: "LEDGER · STATEMENT",
                title: "月度账单",
                subtitle: selectedStatement == nil ? "实时汇总本月订阅与余额费用，随时定格存档或导出图片" : "正在查看 \(selectedStatement?.month ?? "") 已保存的历史月报"
            ) {
                Button(action: addHistory) {
                    Label("补录月份", systemImage: "plus")
                }
                .buttonStyle(ContinuumGlassButtonStyle())
                .accessibilityIdentifier("report.add-history")

                Button(action: exportImage) {
                    Label(rendering ? "正在生成…" : exportButtonTitle, systemImage: "square.and.arrow.up")
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                .disabled(displayedBackup.accounts.isEmpty || rendering)
                .accessibilityIdentifier("report.share")
            } content: { width in
                reportBody(width: width)
            }
            #else
            ExperiencePage(maximumWidth: 1120) { width in
                reportBody(width: width)
            }
            .localizedNavigationTitle("月报").nativeInlineTitle()
            #endif
        }
        .sheet(item: $sheet) { destination in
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

    private func reportBody(width: CGFloat) -> some View {
        let wide = width >= 740 && !typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 20) {
            AdaptiveColumns(wide: wide) {
                VStack(spacing: 18) {
                    monthTimelineCard.continuumScrollBand()
                    actionsCard.continuumScrollBand()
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
                    .transition(TokenfieldMotion.stageTransition(forward: true, reduceMotion: reduceMotion))
                    .animation(TokenfieldMotion.page(reduceMotion: reduceMotion), value: selectedStatementID)
                    .frame(maxWidth: 440)
                    .frame(maxWidth: .infinity)
                }
                .continuumScrollBand()
            }

            Text("完整数据可在「设置 → 备份与恢复」中导出备份。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var monthTimelineCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 20) {
            HStack {
                SectionHeading(title: "月份归档", subtitle: "选择本月或已保存的账单")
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
        }
    }

    private func monthOptionRow(id: String?, title: String, subtitle: String, symbol: String) -> some View {
        let selected = selectedStatementID == id
        return Button {
            withAnimation(TokenfieldMotion.page(reduceMotion: reduceMotion)) {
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
                    Text(title).font(.subheadline.weight(selected ? .semibold : .medium))
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary)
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

    private var actionsCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 20) {
            SectionHeading(title: "月报操作")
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
                        Label("保存本月", systemImage: "bookmark")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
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
            withAnimation(TokenfieldMotion.page(reduceMotion: reduceMotion)) {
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
            .frame(width: 360).environment(\.colorScheme, colorScheme).environment(\.dynamicTypeSize, .large))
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
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Tokenfield-\(context.month)-\(UUID().uuidString.prefix(8)).png")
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
    private var spend: SpendPresentation { SpendPresentation(backup: backup, catalog: catalog) }
    private var slices: [SpendSlice] { spend.slices }
    private var models: [String] {
        Array(Set(backup.accounts.flatMap { $0.models.components(separatedBy: CharacterSet(charactersIn: ",，、")) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("TOKENFIELD")
                    .font(.system(size: 10.5, weight: .bold, design: .default))
                    .tracking(1.1)
                Spacer()
                Text(context.month)
                    .font(.caption.weight(.semibold).monospacedDigit())
            }.foregroundStyle(Color.primary.opacity(0.65))

            VStack(alignment: .leading, spacing: 6) {
                Text("这个月我在 AI 上花了").font(.subheadline).foregroundStyle(Color.primary.opacity(0.7))
                Text(spend.totalMoney)
                    .font(.system(size: 54, weight: .bold, design: .default))
                    .monospacedDigit()
                    .modifier(NativeNumericFeedback())
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                Text("平均每天 \(spend.dailyMoney(days: context.days)) · \(backup.accounts.count) 个 AI")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 28)
            VStack(spacing: 12) {
                GeometryReader { geometry in
                    HStack(spacing: 3) {
                        ForEach(slices) { slice in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(reportColor(slice.color))
                                .frame(width: max(0, geometry.size.width - Double(max(0, slices.count - 1)) * 3) * spend.fraction(for: slice))
                        }
                    }
                }.frame(height: 8).accessibilityHidden(true)
                ForEach(slices.prefix(4)) { slice in
                    HStack(spacing: 8) {
                        Circle().fill(reportColor(slice.color)).frame(width: 8, height: 8)
                        Text(slice.account.name).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Text(spend.money(for: slice)).monospacedDigit().fontWeight(.medium)
                        Text("\(spend.percentage(for: slice))%")
                            .font(.caption2).foregroundStyle(.secondary).frame(minWidth: 30, alignment: .trailing)
                    }.font(.caption)
                }
                if slices.count > 4 { Text("还有 \(slices.count - 4) 个 AI").font(.caption).foregroundStyle(.secondary) }
                if !models.isEmpty {
                    Text(models.prefix(6).joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            HStack(alignment: .lastTextBaseline) {
                Text(backup.settings.handle.isEmpty ? "盏 · Fill" : "@" + backup.settings.handle.trimmingCharacters(in: CharacterSet(charactersIn: "@")))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(spend.serial).fontDesign(.monospaced)
            }.font(.caption2).foregroundStyle(.secondary)
        }
        .padding(26).frame(minHeight: 460)
        .foregroundStyle(.primary)
        .continuumGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func reportColor(_ hex: String) -> Color { NativeFormat.color(hex) }
}
