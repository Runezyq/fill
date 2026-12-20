import SwiftUI
import TokenfieldCore

struct AboutView: View {
    @Environment(AppUpdateService.self) private var updateService
    @Environment(\.openURL) private var openURL

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    var body: some View {
        Form {
            Section("盏 · Fill") {
                Text("查看编程助手的任务进度、剩余额度和 API 花费，记录订阅与续费。")
                LabeledContent("版本", value: "\(version) (\(build))")
                HStack {
                    Button {
                        Task { await updateService.checkNow() }
                    } label: {
                        Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(updateService.state == .checking)

                    Spacer()

                    switch updateService.state {
                    case .idle:
                        Text("点击检查官网最新版").font(.caption).foregroundStyle(.secondary)
                    case .checking:
                        ProgressView().controlSize(.small)
                    case .upToDate(let v, _):
                        Label("已是最新版 \(v)", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(BrandPalette.signal)
                    case .updateAvailable(let manifest):
                        Button("下载 \(manifest.version) ↗") {
                            if let url = URL(string: manifest.downloadURL) {
                                openURL(url)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BrandPalette.accent)
                    case .failed(let message):
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if case .updateAvailable(let manifest) = updateService.state, !manifest.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("发现新版本 \(manifest.version)（Build \(manifest.build) · \(manifest.releasedAt)）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BrandPalette.accent)
                        ForEach(manifest.notes, id: \.self) { note in
                            Text("· \(note)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            Section("官网与源码") {
                Link("Fill 官网", destination: URL(string: "https://runezyq.github.io/fill/")!)
                Link("GitHub", destination: URL(string: "https://github.com/Runezyq/fill")!)
            }
        }
        .nativeGroupedForm()
        .scrollContentBackground(.hidden)
        .background { AppBackdrop() }
        .localizedNavigationTitle("关于应用").nativeInlineTitle()
    }
}

struct DisclaimerView: View {
    let catalog: Catalog

    var body: some View {
        Form {
            Section("只读监测与估算说明") {
                Text("实时任务进度、额度剩余百分比、重置倒计时、12 周热力图与订阅 ROI 体检均基于本机公开元数据、用户手动配置与参考汇率推算，仅供参考，不代表各 AI 服务商的官方账单或可用额度承诺。")
                Text("价格来自本机价格目录，未保证与官网实时同步。服务商随时可能调整套餐、限额策略与定价，请以各服务商官方页面与实际扣款账单为准。")
                #if os(macOS)
                NavigationLink("查看价格来源", value: MacDetailRoute.pricingSources)
                    .accessibilityIdentifier("disclaimer.sources")
                #else
                NavigationLink("查看价格来源") { PricingSourcesView(catalog: catalog) }
                    .accessibilityIdentifier("disclaimer.sources")
                #endif
            }
            Section("第三方工具兼容性") {
                Text("本应用以只读方式兼容监测 Codex、Antigravity、Claude Code、Gemini CLI、Cursor 及用户自行配置的自定义插件目录。上述第三方工具升级后若改变本地日志结构或目录规范，可能导致部分指标暂时无法读取或显示偏差。")
                Text("自定义插件路径与外部 Webhook 地址由用户自主填写与授权，请仅配置您信任的本机目录与接收端。")
            }
            Section("通知、手机推送与自动化钩子") {
                Text("系统提醒、手机推送哨兵（Bark / 飞书 / 钉钉 / 企业微信 / 自定义 Webhook）与 Apple 快捷指令钩子受系统通知权限、网络状况、第三方平台限流及省电策略影响，不保证 100% 必达或实时送达，不构成生产环境告警 SLA，请勿将其作为唯一关键告警依赖。")
            }
            Section("本机数据与导出分享责任") {
                Text("账本、设置、快照备份与复盘记录均默认保存在您的个人设备中，开发者不持有、不访问、也无法代为找回您的本地数据。建议定期导出重要备份。")
                Text("脱敏复盘支持导出 Markdown 与 PNG 图片；在对外分享前，请您再次核对其中包含的会话标题、工具分布与金额统计是否适合公开。")
            }
            Section("品牌归属与独立声明") {
                Text("OpenAI、ChatGPT、Codex、Anthropic、Claude、Google、Gemini、Antigravity、Cursor 及其他服务商名称、商标与图标均归各自权利人所有，仅用于识别对应工具。盏 · Fill 是独立应用，与上述任何服务商无官方合作、背书或从属关系。")
                Text("使用本应用不影响您与各服务商之间已签署的服务条款；如因不可抗力、第三方接口变更或使用方式不当导致的间接损失，本应用按「现状（AS IS）」提供，不承担超出法律强制规定范围的责任。")
            }
        }
        .nativeGroupedForm()
        .scrollContentBackground(.hidden)
        .background { AppBackdrop() }
        .localizedNavigationTitle("免责声明").nativeInlineTitle()
    }
}

struct PrivacyView: View {
    var body: some View {
        Form {
            Section("本机记录") {
                Text("账号、金额、日期和用量保存在你的设备上。应用不收集这些记录，也没有开发者自建服务器。")
            }
            Section("自动汇率") {
                Text("自动模式向 Frankfurter 请求 ECB 的公开参考汇率，不发送账号、金额、用量或 Codex 数据。可在设置中切换为手动或自定义币种；断网时继续使用上次汇率。")
            }
            Section("本机备份与恢复") {
                Text("自动备份默认开启，仅保存在当前设备的应用数据目录。最多保留 20 份、30 天、100 MB，可在备份中心关闭自动备份或导出重要副本。")
                Text("备份包含账本记录与计算设置，不包含同步日志、云账号标识、外观、通知授权或 Codex 趋势。恢复前会先保护当前数据；损坏的原始文件单独保留，只在你明确导出或移除时处理。")
            }
            #if os(macOS)
            Section("Codex 额度趋势") {
                Text("默认不保存额度历史。你开启趋势后，仅在本机保留额度比例、窗口与时间，最多 30 天；可暂停或清空。记录较密集时优先保留较近的观测。")
                Text("不会保存聊天、任务标题、项目路径或登录凭据，趋势不会进入账本备份或 iCloud。目录摘要用于区分来源，不代表账号身份；切换 Codex 账号后需要重新确认。")
            }
            #endif
            Section("iCloud 同步") {
                Text("启用后，记录同步至你的 iCloud 私有数据库，供同一 Apple 账号的设备使用。离线时先保存在本机，重新联网并打开应用后继续同步。")
                Text("外观和通知授权分别保留在各台设备。当前是否可用，请查看设置中的 iCloud 状态。")
            }
            Section("导出与分享") {
                Text("备份与月报仅在你主动导出或分享时交给所选位置或接收方。分享前请确认其中的账号名称、金额和署名。")
            }
        }
        .nativeGroupedForm()
        .scrollContentBackground(.hidden)
        .background { AppBackdrop() }
        .localizedNavigationTitle("数据隐私").nativeInlineTitle()
    }
}

struct PricingSourcesView: View {
    let catalog: Catalog

    var body: some View {
        Form {
            Section {
                ForEach(catalog.providers.filter { provider in
                    catalog.plans.contains { $0.provider == provider.key } || catalog.models.contains { $0.provider == provider.key }
                }) { provider in
                    if let source = catalog.plans.first(where: { $0.provider == provider.key })?.source ?? catalog.models.first(where: { $0.provider == provider.key })?.source,
                       let url = URL(string: source) {
                        Link(destination: url) { Label(provider.name, systemImage: "arrow.up.right.square") }
                    }
                }
            } header: { Text("服务商官网") } footer: {
                Text("最近核对：\(catalog.latestCheck)。各条价格的核对日期见比价页。")
            }
        }
        .nativeGroupedForm()
        .scrollContentBackground(.hidden)
        .background { AppBackdrop() }
        .localizedNavigationTitle("价格来源").nativeInlineTitle()
    }
}
