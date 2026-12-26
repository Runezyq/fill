import SwiftUI
import FillCore
#if os(macOS)
import UniformTypeIdentifiers
#endif

#if os(macOS)
struct PrivacyDisclaimerSettingsView: View {
    var body: some View {
        DetailPageScaffold(title: "隐私与免责声明", subtitle: "隐私、免责声明与开源素材许可") {
            privacySections
            disclaimerSections
            licenseSections
        }
    }

    @ViewBuilder private var privacySections: some View {
        DetailSectionCard(title: "本机记录") {
            DetailBodyText("账号、金额、日期和用量保存在你的设备上。应用不收集这些记录，也没有开发者自建服务器。")
        }
        DetailSectionCard(title: "自动汇率") {
            DetailBodyText("自动模式向 Frankfurter 请求 ECB 的公开参考汇率，不发送账号、金额、用量或 Codex 数据。可在设置中切换为手动或自定义币种；断网时继续使用上次汇率。")
        }
        DetailSectionCard(title: "Codex 额度趋势") {
            DetailBodyText("默认不保存额度历史。你开启趋势后，仅在本机保留额度比例、窗口与时间，最多 30 天；可暂停或清空。记录较密集时优先保留较近的观测。")
            DetailBodyText("不会保存聊天、任务标题、项目路径或登录凭据，趋势不经账本同步到 iCloud。目录摘要用于区分来源，不代表账号身份；切换 Codex 账号后需要重新确认。")
        }
        DetailSectionCard(title: "iCloud 同步") {
            DetailBodyText("启用后，记录同步至你的 iCloud 私有数据库，供同一 Apple 账号的设备使用。离线时先保存在本机，重新联网并打开应用后继续同步。")
            DetailBodyText("外观和通知授权分别保留在各台设备。当前是否可用，请查看设置中的 iCloud 状态。")
        }
        DetailSectionCard(title: "导出与分享") {
            DetailBodyText("邮箱和套餐仅供本机账号页显示，不写入分享卡片。")
            DetailBodyText("打开主页卡片时，盏会通过已登录的 GitHub CLI 查询用户名和同名仓库。首次公开前可检查每个文件，确认后才会按设置更新。")
        }
    }

    @ViewBuilder private var disclaimerSections: some View {
        DetailSectionCard(title: "免责声明 · 只读监测与估算说明") {
            DetailBodyText("实时任务进度、额度剩余百分比、重置倒计时与 12 周热力图均基于本机公开元数据、用户手动配置与参考汇率推算，仅供参考，不代表各 AI 服务商的官方账单或可用额度承诺。")
            DetailBodyText("价格来自本机价格目录，未保证与官网实时同步。服务商随时可能调整套餐、限额策略与定价，请以各服务商官方页面与实际扣款账单为准。")
        }
        DetailSectionCard(title: "第三方工具兼容性") {
            DetailBodyText("本应用以只读方式兼容监测 Codex、Antigravity、Claude Code、Gemini CLI、Cursor 及用户自行接入的第三方 Agent 数据源。上述工具升级后若改变本地日志结构或目录规范，可能导致部分指标暂时无法读取或显示偏差。")
            DetailBodyText("接入的第三方 Agent 数据仅在本机读取，请确认来源可信。")
        }
        DetailSectionCard(title: "通知与提醒") {
            DetailBodyText("系统提醒和额度重置通知受系统通知权限、专注模式、网络状况及省电策略影响，不保证 100% 必达或实时送达，不构成生产环境告警 SLA，请勿将其作为唯一关键告警依赖。")
        }
        DetailSectionCard(title: "本机数据与导出分享责任") {
            DetailBodyText("账本、设置和复盘记录默认保存在设备上。开发者无法查看或找回这些数据。")
            DetailBodyText("脱敏复盘支持导出 Markdown 与 PNG 图片；在对外分享前，请您再次核对其中包含的会话标题、工具分布与金额统计是否适合公开。")
        }
        DetailSectionCard(title: "品牌归属与独立声明") {
            DetailBodyText("OpenAI、ChatGPT、Codex、Anthropic、Claude、Google、Gemini、Antigravity、Cursor 及其他服务商名称、商标与图标均归各自权利人所有，仅用于识别对应工具。盏 · Fill 是独立应用，与上述任何服务商无官方合作、背书或从属关系。")
            DetailBodyText("使用本应用不影响您与各服务商之间已签署的服务条款；如因不可抗力、第三方接口变更或使用方式不当导致的间接损失，本应用按「现状（AS IS）」提供，不承担超出法律强制规定范围的责任。")
        }
    }

    @ViewBuilder private var licenseSections: some View {
        DetailSectionCard(title: "开源与素材许可") {
            DetailBodyText("生活换算图标取自 Lucide，按 ISC 许可使用，许可全文随应用资源 Lucide-LICENSE.txt 附带，详见项目 CREDITS.md。")
            DetailBodyText("任务完成、等待审批与额度回满的提示音取自 Wikimedia Commons 的公有领域录音：京都诗仙堂鹿威、玻璃杯与泡茶倒水录音，分别截取后转为本地 AAC 片段。")
            DetailBodyText("Codex、Antigravity、Claude、Gemini、Cursor、DeepSeek Harness、OpenCode、WorkBuddy、Qwen、MiniMax、Kimi、GLM 等名称与标识归各自权利人所有，仅用于识别本机工具。")
        }
    }
}
#if os(macOS)
struct SyncFolderSettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(FolderSyncService.self) private var folderSync
    @State private var selectingSyncFolder = false
    @State private var candidateSyncFolder: URL?
    @State private var confirmingSyncFolder = false
    @State private var syncPickerIssue: String?

    var body: some View {
        DetailPageScaffold(title: "同步文件夹", subtitle: "在 Mac 与 iPhone 之间同步账本、网关花费和 Codex 额度摘要") {
            DetailSectionCard(title: "同步状态") {
                HStack(spacing: 12) {
                    Image(systemName: folderSync.folderName == nil ? "icloud" : "checkmark.icloud")
                        .foregroundStyle(folderSync.folderName == nil ? Color.secondary : BrandPalette.signal)
                    Text(folderSync.folderName == nil ? "尚未连接同步文件夹" : "已连接同步文件夹")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(BrandPalette.ink)
                    Spacer()
                }
                Label(AppLocalization.localize(folderSync.detail), systemImage: "folder.badge.gearshape")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.folder-sync.status")
                if let syncPickerIssue { Text(syncPickerIssue).font(.caption).foregroundStyle(.orange) }
                Divider()
                HStack(spacing: 8) {
                    Button(folderSync.folderName == nil ? "选择同步文件夹…" : "更换文件夹…") { selectingSyncFolder = true }
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: folderSync.folderName == nil, size: .small))
                        .disabled(folderSync.isSyncing)
                        .accessibilityIdentifier("settings.folder-sync.select")
                    if folderSync.folderName != nil {
                        Button("立即检查") { Task { await folderSync.sync(store: store) } }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                            .disabled(folderSync.isSyncing)
                        Button("断开") { folderSync.disconnect() }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                            .disabled(folderSync.isSyncing)
                    }
                }
                DetailBodyText("在 iCloud Drive 建一个专用私有文件夹，Mac 和 iPhone 各选一次。应用打开后会自动检查。密钥和派工记录留在本机。")
            }
        }
        .fileImporter(isPresented: $selectingSyncFolder, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            do {
                syncPickerIssue = nil
                candidateSyncFolder = try result.get().first
                confirmingSyncFolder = candidateSyncFolder != nil
            } catch { syncPickerIssue = "暂时无法选择同步文件夹。" }
        }
        .confirmationDialog("连接账本同步文件夹？", isPresented: $confirmingSyncFolder, titleVisibility: .visible) {
            Button("连接并合并账本") {
                guard let candidateSyncFolder else { return }
                Task { await folderSync.connect(candidateSyncFolder, store: store) }
                self.candidateSyncFolder = nil
            }
            Button("取消", role: .cancel) { candidateSyncFolder = nil }
        } message: {
            Text("Fill 会在所选文件夹中合并账本与 Codex 额度摘要。请确认这是你自己的私有文件夹。")
        }
    }
}
#endif

#else
struct PrivacyDisclaimerSettingsView: View {
    var body: some View {
        EditorScroll(maxWidth: 660) {
            privacyCard("本机记录", texts: [
                "账号、金额、日期和用量保存在你的设备上。应用不收集这些记录，也没有开发者自建服务器。"
            ])
            privacyCard("自动汇率", texts: [
                "自动模式向 Frankfurter 请求 ECB 的公开参考汇率，不发送账号、金额、用量或 Codex 数据。可在设置中切换为手动或自定义币种；断网时继续使用上次汇率。"
            ])
            privacyCard("iCloud 同步", texts: [
                "启用后，记录同步至你的 iCloud 私有数据库，供同一 Apple 账号的设备使用。离线时先保存在本机，重新联网并打开应用后继续同步。",
                "外观和通知授权分别保留在各台设备。当前是否可用，请查看设置中的 iCloud 状态。"
            ])
            privacyCard("导出与分享", texts: ["分享月报前可预览金额和署名。"])
            privacyCard("只读监测与估算说明", texts: [
                "实时任务进度、额度剩余百分比、重置倒计时与 12 周热力图均基于本机公开元数据、用户手动配置与参考汇率推算，仅供参考，不代表各 AI 服务商的官方账单或可用额度承诺。",
                "价格来自本机价格目录，未保证与官网实时同步。服务商随时可能调整套餐、限额策略与定价，请以各服务商官方页面与实际扣款账单为准。"
            ])
            privacyCard("第三方工具兼容性", texts: [
                "本应用以只读方式兼容监测 Codex、Antigravity、Claude Code、Gemini CLI、Cursor 及用户自行接入的第三方 Agent 数据源。上述工具升级后若改变本地日志结构或目录规范，可能导致部分指标暂时无法读取或显示偏差。",
                "接入的第三方 Agent 数据仅在本机读取，请确认来源可信。"
            ])
            privacyCard("通知与提醒", texts: [
                "系统提醒和额度重置通知受系统通知权限、专注模式、网络状况及省电策略影响，不保证 100% 必达或实时送达，不构成生产环境告警 SLA，请勿将其作为唯一关键告警依赖。"
            ])
            privacyCard("本机数据与导出分享责任", texts: [
                "账本、设置和复盘记录默认保存在设备上。开发者无法查看或找回这些数据。",
                "脱敏复盘支持导出 Markdown 与 PNG 图片；在对外分享前，请您再次核对其中包含的会话标题、工具分布与金额统计是否适合公开。"
            ])
            privacyCard("品牌归属与独立声明", texts: [
                "OpenAI、ChatGPT、Codex、Anthropic、Claude、Google、Gemini、Antigravity、Cursor 及其他服务商名称、商标与图标均归各自权利人所有，仅用于识别对应工具。盏 · Fill 是独立应用，与上述任何服务商无官方合作、背书或从属关系。",
                "使用本应用不影响您与各服务商之间已签署的服务条款；如因不可抗力、第三方接口变更或使用方式不当导致的间接损失，本应用按「现状（AS IS）」提供，不承担超出法律强制规定范围的责任。"
            ])
            privacyCard("开源与素材许可", texts: [
                "生活换算图标取自 Lucide，按 ISC 许可使用，许可全文随应用资源 Lucide-LICENSE.txt 附带。提示音取自 Wikimedia Commons 的公有领域录音：京都诗仙堂鹿威、玻璃杯与泡茶倒水录音。"
            ])
        }
        .localizedNavigationTitle("隐私与免责声明").nativeInlineTitle()
    }

    private func privacyCard(_ title: String, texts: [String]) -> some View {
        EditorCard(title: title) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(texts, id: \.self) { text in
                    DetailBodyText(text)
                }
            }
        }
    }
}
#endif
