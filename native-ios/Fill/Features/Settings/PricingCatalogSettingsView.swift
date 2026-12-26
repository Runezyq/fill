import SwiftUI
import UniformTypeIdentifiers
import FillCore

struct PricingCatalogSettingsView: View {
    let service: PricingCatalogService
    var embedded = false
    @State private var importing = false
    @State private var exporting = false
    @State private var confirmRestore = false
    @State private var confirmImport = false
    @State private var pendingData: Data?
    @State private var pendingSummary = ""
    @State private var document: JSONDocument?
    @State private var actionMessage: String?

    var body: some View {
        platformBody
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json], allowsMultipleSelection: false, onCompletion: readImport)
            .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                          defaultFilename: "fill-pricing-catalog") { result in
                switch result {
                case .success: actionMessage = "当前价格目录已导出"
                case .failure(let error): if !isCancelled(error) { actionMessage = "导出失败：\(error.localizedDescription)" }
                }
            }
            .confirmationDialog("替换本机价格目录？", isPresented: $confirmImport, titleVisibility: .visible) {
                Button("导入并替换") {
                    guard let pendingData else { return }
                    do { try service.importData(pendingData); actionMessage = nil } catch { actionMessage = nil }
                    self.pendingData = nil
                }
                Button("取消", role: .cancel) { pendingData = nil }
            } message: {
                Text("\(pendingSummary)。只影响本机后续的价格参考，已保存的账号费用和历史月报保持原值。")
            }
            .confirmationDialog("恢复内置价格目录？", isPresented: $confirmRestore, titleVisibility: .visible) {
                Button("恢复内置目录", role: .destructive) {
                    do { try service.restoreBundled(); actionMessage = nil } catch { actionMessage = nil }
                }
                Button("取消", role: .cancel) {}
            } message: { Text("本机导入的目录将被替换。可先导出当前目录留存。") }
    }

    @ViewBuilder private var platformBody: some View {
        #if os(macOS)
        if embedded {
            macSections
        } else {
            DetailPageScaffold(title: "价格目录", subtitle: "本机参考价格与目录导入导出") { macSections }
        }
        #else
        EditorScroll(maxWidth: 660) {
            EditorCard(title: "当前目录", footer: "日期属于各个条目，不代表整个目录均已在该日核验。目录只保存在这台设备，不通过 iCloud 同步。") {
                catalogRow("来源", service.isBundled ? "内置目录" : "导入的本地目录")
                Divider()
                catalogRow("套餐", "\(service.catalog.plans.count) 个")
                Divider()
                catalogRow("API 模型", "\(service.catalog.models.count) 个")
                Divider()
                catalogRow("最近条目核验日期", service.catalog.latestCheck)
                if let status = service.statusText.isEmpty ? nil : service.statusText {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                if let error = service.errorMessage { Text(error).font(.caption).foregroundStyle(.red) }
            }
            EditorCard(title: "更新目录", footer: "从可信来源取得维护后的 JSON，核对官网价格后导入。App 会校验数据格式；格式有效不代表价格已获官方认证。套餐和 API 的实际价格、地区与税费以各官网为准。") {
                Button { importing = true } label: { Label("导入价格目录 JSON", systemImage: "square.and.arrow.down") }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .accessibilityIdentifier("catalog.import")
                Button { exportCatalog() } label: { Label("导出当前价格目录", systemImage: "square.and.arrow.up") }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .accessibilityIdentifier("catalog.export")
                Button("恢复内置目录", role: .destructive) { confirmRestore = true }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .accessibilityIdentifier("catalog.restore")
                if let actionMessage { Text(actionMessage).font(.footnote).foregroundStyle(.secondary) }
            }
            ForEach(service.catalog.providers.filter { provider in
                !service.catalog.plans(for: provider.key).isEmpty || !service.catalog.models(for: provider.key).isEmpty
            }) { provider in
                EditorCard(title: provider.name) {
                    let plans = service.catalog.plans(for: provider.key)
                    let models = service.catalog.models(for: provider.key)
                    ForEach(Array(plans.enumerated()), id: \.element.id) { index, plan in
                        if index > 0 { Divider() }
                        VStack(alignment: .leading, spacing: 5) {
                            EditorRow(title: plan.name) {
                                Text(verbatim: "\(plan.currency.rawValue) \(plan.price.formatted()) / 月")
                                    .font(.callout.weight(.medium)).monospacedDigit()
                            }
                            Text(plan.limits).font(.caption).foregroundStyle(.secondary)
                            sourceLink(plan.source, checked: plan.checked)
                        }.padding(.vertical, 2)
                    }
                    ForEach(Array(models.enumerated()), id: \.element.id) { index, model in
                        if index > 0 || !plans.isEmpty { Divider() }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.name).font(.callout.weight(.medium))
                            Text("每百万 token：输入 \(model.currency.rawValue) \(model.input.formatted()) · 输出 \(model.currency.rawValue) \(model.output.formatted())")
                                .font(.caption).foregroundStyle(.secondary)
                            if let cached = model.cachedInput {
                                Text("缓存命中输入 \(model.currency.rawValue) \(cached.formatted()) / 百万 token")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if let note = model.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                            sourceLink(model.source, checked: model.checked)
                        }.padding(.vertical, 2)
                    }
                }
            }
        }
        .localizedNavigationTitle("价格目录").nativeInlineTitle()
        #endif
    }

#if os(macOS)
    @ViewBuilder private var macSections: some View {

            DetailSectionCard(title: "当前目录") {
                catalogRow("来源", service.isBundled ? "内置目录" : "导入的本地目录")
                Divider()
                catalogRow("套餐", "\(service.catalog.plans.count) 个")
                Divider()
                catalogRow("API 模型", "\(service.catalog.models.count) 个")
                Divider()
                catalogRow("最近条目核验日期", service.catalog.latestCheck)
                DetailBodyText("日期属于各个条目，不代表整个目录均已在该日核验。目录只保存在这台设备，不通过 iCloud 同步。")
                if let status = service.statusText.isEmpty ? nil : service.statusText {
                    Text(status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let error = service.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            DetailSectionCard(title: "更新目录", footer: "从可信来源取得维护后的 JSON，核对官网价格后导入。App 会校验数据格式；格式有效不代表价格已获官方认证。套餐和 API 的实际价格、地区与税费以各官网为准。") {
                HStack(spacing: 10) {
                    Button { importing = true } label: { Label("导入价格目录 JSON", systemImage: "square.and.arrow.down") }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .accessibilityIdentifier("catalog.import")
                    Button { exportCatalog() } label: { Label("导出当前价格目录", systemImage: "square.and.arrow.up") }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .accessibilityIdentifier("catalog.export")
                    Spacer(minLength: 4)
                    Button("恢复内置目录", role: .destructive) { confirmRestore = true }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .accessibilityIdentifier("catalog.restore")
                }
                if let actionMessage {
                    Text(actionMessage).font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(service.catalog.providers.filter { provider in
                !service.catalog.plans(for: provider.key).isEmpty || !service.catalog.models(for: provider.key).isEmpty
            }) { provider in
                DetailSectionCard(title: provider.name) {
                    let plans = service.catalog.plans(for: provider.key)
                    let models = service.catalog.models(for: provider.key)
                    ForEach(Array(plans.enumerated()), id: \.element.id) { index, plan in
                        if index > 0 { Divider() }
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(plan.name).font(.callout.weight(.medium)).foregroundStyle(BrandPalette.ink)
                                Spacer(minLength: 6)
                                Text(verbatim: "\(plan.currency.rawValue) \(plan.price.formatted()) / 月")
                                    .font(.callout.monospacedDigit()).foregroundStyle(BrandPalette.ink)
                            }
                            Text(plan.limits).font(.caption).foregroundStyle(.secondary)
                            sourceLink(plan.source, checked: plan.checked)
                        }.padding(.vertical, 2)
                    }
                    ForEach(Array(models.enumerated()), id: \.element.id) { index, model in
                        if index > 0 || !plans.isEmpty { Divider() }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.name).font(.callout.weight(.medium)).foregroundStyle(BrandPalette.ink)
                            Text("每百万 token：输入 \(model.currency.rawValue) \(model.input.formatted()) · 输出 \(model.currency.rawValue) \(model.output.formatted())")
                                .font(.caption).foregroundStyle(.secondary)
                            if let cached = model.cachedInput {
                                Text("缓存命中输入 \(model.currency.rawValue) \(cached.formatted()) / 百万 token")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if let note = model.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                            sourceLink(model.source, checked: model.checked)
                        }.padding(.vertical, 2)
                    }
                }
            }
    }

#endif

    private func catalogRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(LocalizedStringKey(title)).font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(verbatim: value).font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(BrandPalette.ink)
        }
    }

    private func sourceLink(_ source: String, checked: String) -> some View {
        HStack {
            if let url = URL(string: source) { Link("官网价格", destination: url) }
            Spacer()
            Text("核验 \(checked)").foregroundStyle(.secondary)
        }.font(.caption)
    }

    private func exportCatalog() {
        do { document = JSONDocument(data: try service.exportData()); exporting = true }
        catch { actionMessage = "无法生成价格目录：\(error.localizedDescription)" }
    }

    private func readImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= Catalog.maximumDataBytes else { throw CatalogIssue.tooLarge }
                let data = try Data(contentsOf: url)
                let catalog = try Catalog.decode(data)
                pendingData = data
                pendingSummary = "包含 \(catalog.providers.count) 个服务商、\(catalog.plans.count) 个套餐、\(catalog.models.count) 个 API 模型"
                confirmImport = true
            } catch { actionMessage = "无法导入这个价格目录，当前目录已保留。\n\(error.localizedDescription)" }
        case .failure(let error):
            if !isCancelled(error) { actionMessage = "读取失败：\(error.localizedDescription)" }
        }
    }

    private func isCancelled(_ error: Error) -> Bool {
        let cocoa = error as NSError
        return cocoa.domain == NSCocoaErrorDomain && cocoa.code == NSUserCancelledError
    }
}
