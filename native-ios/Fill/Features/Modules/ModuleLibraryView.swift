#if os(macOS)
import AppKit
import SwiftUI
import FillCore
import UniformTypeIdentifiers

struct ModuleLibraryButton: View {
    @State private var showing = false
    var introduction = false
    var body: some View {
        let modules = ModuleLibrary.shared
        Button { showing = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "square.grid.2x2").font(.system(size: 18)).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(introduction ? "选择要用的功能" : "功能模块").font(.body.weight(.medium))
                    Text(introduction ? "从实时活动、账本或分享开始" : "已启用 \(modules.enabled.count) 项 · \(modules.cards.count) 个扩展")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.callout.weight(.medium)).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("settings.modules")
        .workspaceSheet(isPresented: $showing) { ModuleLibraryView() }
    }
}

struct BuiltInModuleList: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var showCacheActions = true
    private var library: ModuleLibrary { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(library.entries) { item in
                if item.id != library.entries.first?.id { Divider().padding(.leading, 38) }
                HStack(spacing: 12) {
                    Image(systemName: item.symbol).font(.system(size: 17)).frame(width: 26)
                        .foregroundStyle(library.enabled.contains(item.id) ? Color.primary : Color.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AppLocalization.tr(item.title)).font(.body.weight(.medium))
                        Text(AppLocalization.tr(item.detail)).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Toggle(AppLocalization.tr(item.title), isOn: Binding(
                        get: { library.enabled.contains(item.id) },
                        set: { library.set(item.id, enabled: $0) }
                    )).labelsHidden().toggleStyle(.switch)
                        .accessibilityIdentifier("modules." + item.id)
                }
                .frame(minHeight: 59)
                if showCacheActions && item.id == "cache" && library.features.contains("cache.preview") {
                    LocalCacheControls().padding(.leading, 38).padding(.bottom, 14)
                }
            }
        }.animation(FillMotion.page(reduceMotion: reduceMotion), value: library.enabled)
    }
}

struct ModuleLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var preview: DashboardExtension?
    @State private var removing: DashboardExtension?
    @State private var copied = false
    @State private var tab = 0
    private var library: ModuleLibrary { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("功能模块").font(.title2.weight(.semibold))
                Spacer()
                CohesiveSegmentedBar(items: [.init(0, "内置"), .init(1, "扩展")], selection: $tab,
                                     expandsHorizontally: true, label: "模块类型", compact: true)
                    .frame(width: 148)
                Button("完成") { dismiss() }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22).frame(height: 72)
            Divider()
            ScrollView {
                WorkspaceDestination(tab) { page in
                    if page == 0 { BuiltInModuleList() } else { extensions }
                }.padding(.horizontal, 24).padding(.vertical, 12)
            }
            if let error = library.issue {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.orange).padding(.horizontal, 22).padding(.bottom, 12)
            }
            Divider()
            HStack {
                Text(tab == 0 ? "关闭模块会移除展开的配置，保留原有数据。" : "扩展只能读取你选择的本地汇总指标。")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if tab == 1 {
                    Button("导入扩展") { importing = true }
                        .buttonStyle(ContinuumGlassButtonStyle())
                        .accessibilityIdentifier("modules.import")
                }
            }.padding(.horizontal, 22).frame(height: 56)
        }
        .frame(width: 586, height: 574)
        .onExitCommand { dismiss() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                preview = try DashboardExtension.read(url)
            } catch where (error as NSError).code == NSUserCancelledError { }
              catch { library.issue = error.localizedDescription }
        }
        .alert("在概览中添加扩展？", isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } }),
               presenting: preview) { card in
            Button("添加") { library.install(card) }
            Button("取消", role: .cancel) {}
        } message: { card in
            Text(verbatim: card.title + "\n" + card.metrics.map(\.label).joined(separator: " · "))
        }
        .alert("移除这个扩展？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { card in
            Button("移除", role: .destructive) { library.remove(card) }
            Button("取消", role: .cancel) {}
        } message: { card in
            Text("将移除「\(card.title)」在 Fill 中的副本。原文件和用量数据会保留。")
        }
    }

    private var extensions: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("让 Agent 制作概览卡片").font(.headline)
                    Text("复制提示词，告诉它你想看哪些数据，再导入生成的 JSON。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button {
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.setString(DashboardExtension.prompt, forType: .string)
                } label: {
                    Label(copied ? "已复制" : "复制提示词", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(width: 91)
                }
                .buttonStyle(ContinuumGlassButtonStyle())
                .accessibilityIdentifier("modules.prompt")
            }
            Divider()
            if library.cards.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.stack").font(.system(size: 31)).foregroundStyle(.secondary)
                    Text("还没有扩展").font(.title3.weight(.medium))
                    Text("支持 Token 用量、活跃天数、Agent 排名和 API 花费。")
                        .font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 186)
            }
            ForEach(library.cards) { card in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: card.title).font(.body.weight(.medium))
                        Text(verbatim: card.metrics.map(\.label).joined(separator: " · "))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { removing = card } label: { Image(systemName: "trash") }
                        .buttonStyle(ContinuumGlassButtonStyle()).accessibilityLabel("移除扩展")
                }
            }
        }.padding(.vertical, 12)
    }
}

private extension DashboardExtension.Metric {
    var label: String {
        switch self {
        case .todayTokens: "今日 Token"
        case .periodTokens: "周期用量"
        case .activeDays: "活跃天数"
        case .topAgent: "用量最多"
        case .agentCount: "活跃工具"
        case .apiCost: "今日 API 花费"
        case .alerts: "用量提醒"
        }
    }
}

struct ExtensionCards: View {
    let trend: UsageTrend
    @Environment(CodexMonitorStore.self) private var codex

    var body: some View {
        ForEach(ModuleLibrary.shared.cards) { card in
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: card.title).font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .leading), count: min(4, card.metrics.count)), alignment: .leading, spacing: 12) {
                    ForEach(card.metrics, id: \.rawValue) { metric in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: metric.label).font(.callout).foregroundStyle(.secondary)
                            Text(verbatim: value(metric)).font(.title3.weight(.medium)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.76)
                        }
                    }
                }
            }.padding(.vertical, 12)
            Divider()
        }
    }

    private func value(_ key: DashboardExtension.Metric) -> String {
        switch key {
        case .todayTokens: trend.days.last?.tokens?.formatted() ?? "—"
        case .periodTokens: trend.total.formatted()
        case .activeDays: trend.activeDays.formatted()
        case .topAgent: trend.sources.max { $0.tokens < $1.tokens }?.name ?? "—"
        case .agentCount: trend.sources.count.formatted()
        case .apiCost: ModuleLibrary.shared.spending ? codex.billing.spend?.amountLabel ?? "—" : "—"
        case .alerts: ModuleLibrary.shared.spending ? codex.billing.notices.count.formatted() : "—"
        }
    }
}
#endif
