import Observation
import SwiftUI
import FillCore

@MainActor @Observable
final class OrganizationUsageStore {
    private(set) var values: [OrganizationProvider: OrganizationUsage] = [:]
    private(set) var problems: [OrganizationProvider: String] = [:]
    private(set) var connected = Set<OrganizationProvider>()
    private(set) var working = Set<OrganizationProvider>()
    private let client = OrganizationUsageClient()

    func loadSaved() async {
        for provider in OrganizationProvider.allCases where values[provider] == nil && !working.contains(provider) {
            do {
                if let key = try OrganizationUsageKeychain.load(provider) {
                    connected.insert(provider)
                    try await update(provider, key: key, remember: false)
                }
            } catch { problems[provider] = Self.message(error) }
        }
    }

    func connect(_ provider: OrganizationProvider, key: String) async -> Bool {
        do { try await update(provider, key: key.trimmingCharacters(in: .whitespacesAndNewlines), remember: true); return true }
        catch { problems[provider] = Self.message(error); return false }
    }

    func refresh(_ provider: OrganizationProvider) async {
        do {
            guard let key = try OrganizationUsageKeychain.load(provider) else { throw OrganizationUsageIssue.invalidKey }
            try await update(provider, key: key, remember: false)
        } catch { problems[provider] = Self.message(error) }
    }

    func disconnect(_ provider: OrganizationProvider) {
        guard !working.contains(provider) else { return }
        do {
            try OrganizationUsageKeychain.remove(provider)
            connected.remove(provider); values.removeValue(forKey: provider); problems.removeValue(forKey: provider)
        } catch { problems[provider] = Self.message(error) }
    }

    private func update(_ provider: OrganizationProvider, key: String, remember: Bool) async throws {
        guard working.insert(provider).inserted else { throw OrganizationUsageIssue.unavailable }
        defer { working.remove(provider) }
        let reading = try await client.fetch(provider, key: key)
        if remember { try OrganizationUsageKeychain.save(key, for: provider) }
        values[provider] = reading
        connected.insert(provider)
        problems.removeValue(forKey: provider)
    }

    private static func message(_ error: Error) -> String {
        (error as? OrganizationUsageIssue)?.errorDescription ?? OrganizationUsageIssue.unavailable.localizedDescription
    }
}

struct AIServicesUsageView: View {
    @Environment(FolderSyncService.self) private var folderSync
    @Environment(AppStore.self) private var appStore
    @State private var organizations = OrganizationUsageStore()
    @State private var editor: OrganizationProvider?

    var body: some View {
        Form {
            Section("已绑定服务") {
                if let codex = folderSync.sharedUsage.codex {
                    let stale = Date().timeIntervalSince(codex.observedAt) > 900 || (codex.resetsAt.map { $0 <= Date() } ?? false)
                    summary("Codex 5 小时额度", value: "剩余 \(codex.remaining.formatted(.number.precision(.fractionLength(0...1))))%",
                            scope: "Mac 的官方额度查询", observed: codex.observedAt, stale: stale)
                } else {
                    summary("Codex 5 小时额度", value: nil, scope: "Mac 的官方额度查询", observed: nil)
                }
                if let weekly = folderSync.sharedUsage.codexWeekly {
                    let stale = Date().timeIntervalSince(weekly.observedAt) > 900 || (weekly.resetsAt.map { $0 <= Date() } ?? false)
                    summary("Codex 7 天额度", value: "剩余 \(weekly.remaining.formatted(.number.precision(.fractionLength(0...1))))%",
                            scope: "Mac 的官方额度查询", observed: weekly.observedAt, stale: stale)
                }
                #if os(iOS)
                if folderSync.folderName == nil { Text("在 Mac 和 iPhone 连接同一个账本文件夹后，手机会读取 Mac 上报的摘要。").font(.footnote).foregroundStyle(.secondary) }
                #endif
                Button("刷新摘要") { Task { await refreshSummary() } }
            }
            ForEach(OrganizationProvider.allCases) { provider in
                Section(provider.title) { organization(provider) }
            }
        }
        .nativeGroupedForm().scrollContentBackground(.hidden).background { AppBackdrop() }
        .localizedNavigationTitle("AI 服务用量")
        .task { await refreshSummary(); await organizations.loadSaved() }
        .workspaceSheet(item: $editor) { provider in
            OrganizationCredentialView(provider: provider, store: organizations)
        }
    }

    private func refreshSummary() async {
        await folderSync.refreshLocalUsage(force: true)
        await folderSync.sync(store: appStore)
    }

    @ViewBuilder private func organization(_ provider: OrganizationProvider) -> some View {
        if let usage = organizations.values[provider] {
            if usage.costs.isEmpty {
                summary("本月组织账单", value: nil, scope: "UTC · 暂无账单条目", observed: usage.through ?? usage.checkedAt)
            }
            ForEach(usage.costs.keys.sorted(), id: \.self) { currency in
                let value = usage.costs[currency]!.formatted(.number.precision(.fractionLength(2...6)))
                summary("本月组织账单", value: "\(value) \(currency)", scope: "UTC · \(provider.title)", observed: usage.through ?? usage.checkedAt,
                        stale: organizations.problems[provider] != nil || (usage.through.map { Date().timeIntervalSince($0) > 24 * 3600 } ?? false))
            }
        } else if !organizations.connected.contains(provider) {
            Text("未连接组织账单").foregroundStyle(.secondary)
        }
        if organizations.working.contains(provider) { ProgressView("正在读取账单…") }
        if let problem = organizations.problems[provider] { Text(problem).font(.footnote).foregroundStyle(.red) }
        if organizations.connected.contains(provider) {
            Button("刷新账单") { Task { await organizations.refresh(provider) } }.disabled(organizations.working.contains(provider))
            Button("断开连接") { organizations.disconnect(provider) }.disabled(organizations.working.contains(provider))
        }
        Button(organizations.connected.contains(provider) ? "更换管理密钥…" : "连接管理密钥…") { editor = provider }
            .disabled(organizations.working.contains(provider))
            .accessibilityIdentifier("usage.connect.\(provider.rawValue)")
        Link("打开组织管理后台", destination: provider.console)
    }

    private func summary(_ title: String, value: String?, scope: String, observed: Date?, stale: Bool = false) -> some View {
        let value = value ?? "暂无数据"
        let time = observed?.formatted(date: .abbreviated, time: .shortened)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { Text(title); Spacer(minLength: 14); Text(value).monospacedDigit() }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 3) { Text(title); Text(value).monospacedDigit() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .safeUsageMetadata(scope: scope, time: time, stale: stale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(([value, scope] + (stale ? ["数据可能过期"] : []) + (time.map { [$0] } ?? [])).joined(separator: "，"))
    }
}

private extension View {
    func safeUsageMetadata(scope: String, time: String?, stale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            self
            Text([scope, time].compactMap { $0 }.joined(separator: " · "))
            if stale { Label("数据可能过期", systemImage: "clock.badge.exclamationmark") }
        }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct OrganizationCredentialView: View {
    let provider: OrganizationProvider
    let store: OrganizationUsageStore
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("连接 \(provider.title)").font(.headline)
            Text("管理密钥只保存在本机钥匙串，用于向该服务查询组织账单。").foregroundStyle(.secondary)
            SecureField("组织管理密钥", text: $key).textContentType(.password)
            if let issue = store.problems[provider] { Text(issue).font(.footnote).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("取消") { key = ""; dismiss() }.workspaceAction().disabled(store.working.contains(provider))
                Button(store.working.contains(provider) ? "正在核对…" : "连接") {
                    Task {
                        if await store.connect(provider, key: key) { key = ""; dismiss() }
                    }
                }.workspaceAction(prominent: true).disabled(key.isEmpty || store.working.contains(provider))
            }
        }.padding(24).frame(idealWidth: 410).interactiveDismissDisabled(store.working.contains(provider))
    }
}
