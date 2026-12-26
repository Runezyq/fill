import SwiftUI
import FillCore
#if os(macOS)
import UniformTypeIdentifiers
#endif

struct AboutView: View {
    @Environment(AppUpdateService.self) private var updateService
    @Environment(AppStore.self) private var store
    @Environment(\.openURL) private var openURL
    #if os(macOS)
    @State private var launchAndDock = MacLaunchAndDockManager.shared
    #endif

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }
    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    var body: some View {
        #if os(macOS)
        DetailPageScaffold(title: "关于", subtitle: "盏 · Fill \(version)（\(build)）") {
            DetailSectionCard(title: "盏 · Fill") {
                DetailBodyText("查看编程助手的任务进度、剩余额度和 API 花费，记录订阅与续费。")
                Divider()
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("版本").font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: "\(version) (\(build))")
                            .font(.callout.weight(.medium)).monospacedDigit()
                    }
                    Spacer()
                    updateControl
                }
                if case .updateAvailable(let manifest) = updateService.state, !manifest.notes.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("发现新版本 \(manifest.version)（Build \(manifest.build) · \(manifest.releasedAt)）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BrandPalette.studioSky)
                        ForEach(manifest.notes, id: \.self) { note in
                            Text("· \(note)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            DetailSectionCard(title: "作者手记") {
                VStack(alignment: .leading, spacing: 10) {
                    DetailBodyText("做「盏」最初只是想把自己每天看 Agent 进度、查额度这件事打磨顺手。以前一直守着「如无必要，勿增实体」的底线，后来慢慢觉得，在克制之外给工具留一点生活里的温度和趣味，它才像摆在桌边的一只活的器物，而不是冷冰冰的代码。")
                    DetailBodyText("如果你在日常使用里冒出什么有意思的点子，或者碰到任何小毛病，都很欢迎来一起聊。")
                }
                Divider()
                Link(destination: URL(string: "https://github.com/Runezyq/fill/issues")!) {
                    HStack(spacing: 10) {
                        Image(systemName: "ladybug").frame(width: 20)
                        Text("反馈问题或提建议").font(.callout.weight(.medium))
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
            }
            DetailSectionCard(title: "官网与源码") {
                linkRow("Fill 官网", url: "https://runezyq.github.io/fill/")
                Divider()
                linkRow("GitHub", url: "https://github.com/Runezyq/fill")
            }
            launchSection
        }
        .task { launchAndDock.refreshLaunchStatus() }
        #else
        EditorScroll(maxWidth: 660) {
            EditorCard(title: "盏 · Fill") {
                DetailBodyText("查看编程助手的任务进度、剩余额度和 API 花费，记录订阅与续费。")
                Divider()
                EditorRow(title: "版本") {
                    Text(verbatim: "\(version) (\(build))").font(.callout.weight(.medium)).monospacedDigit()
                }
                Divider()
                Button {
                    Task { await updateService.checkNow() }
                } label: {
                    Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                .disabled(updateService.state == .checking)
                updateNotes
            }
            authorCard
            EditorCard(title: "官网与源码") {
                Link("Fill 官网", destination: URL(string: "https://runezyq.github.io/fill/")!)
                Divider()
                Link("GitHub", destination: URL(string: "https://github.com/Runezyq/fill")!)
            }
            EditorCard(title: "价格目录") {
                NavigationLink {
                    PricingCatalogSettingsView(service: store.pricing)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "tag").frame(width: 22)
                        Text("价格目录").font(.callout.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(.primary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.pricing")
            }
        }
        .localizedNavigationTitle("关于应用").nativeInlineTitle()
        #endif
    }

    #if os(macOS)
    private var launchSection: some View {
        DetailSectionCard(title: "启动") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("隐藏程序坞图标").font(.subheadline.weight(.medium))
                    Text("从菜单栏打开主窗口").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 10)
                Toggle("", isOn: Binding(get: { launchAndDock.hideDockIcon }, set: { launchAndDock.hideDockIcon = $0 }))
                    .labelsHidden().toggleStyle(.switch)
                    .accessibilityIdentifier("settings.hide-dock-icon")
            }
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("登录时启动").font(.subheadline.weight(.medium))
                    Text(verbatim: AppLocalization.localize(launchAndDock.launchStatusSummary))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                Toggle("", isOn: Binding(get: { launchAndDock.isLaunchAtLoginEnabled }, set: { enabled in
                    Task { await launchAndDock.setLaunchAtLogin(enabled) }
                }))
                .labelsHidden().toggleStyle(.switch)
                .disabled(launchAndDock.isUpdatingLaunch)
                .accessibilityIdentifier("settings.launch-at-login")
            }
            if launchAndDock.requiresSystemApproval {
                HStack {
                    Text("需要在系统登录项中允许开启").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("打开登录项设置") { launchAndDock.openSystemLoginItemsSettings() }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                }
            }
            if let launchIssue = launchAndDock.launchIssue {
                Label(launchIssue, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }
        }
    }
    #endif

    @ViewBuilder private var updateControl: some View {
        Button {
            if let release = updateService.availableRelease, let url = URL(string: release.downloadURL) {
                openURL(url)
            } else {
                Task { await updateService.checkNow() }
            }
        } label: {
            switch updateService.state {
            case .checking:
                HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("检查中…") }
            case .upToDate:
                Label("已是最新", systemImage: "checkmark.circle.fill").foregroundStyle(BrandPalette.signal)
            case .updateAvailable(let release):
                Label("有新版 \(release.version) ↗", systemImage: "arrow.down.circle.fill").foregroundStyle(BrandPalette.studioSky)
            case .failed:
                Label("重试检查", systemImage: "arrow.clockwise").foregroundStyle(.secondary)
            case .idle:
                Label("检查更新", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(BrandPalette.studioSky)
            }
        }
        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
    }

    @ViewBuilder private var updateStatusText: some View {
        switch updateService.state {
        case .idle: Text("点击检查官网最新版").font(.caption).foregroundStyle(.secondary)
        case .checking: ProgressView().controlSize(.small)
        case .upToDate(let v, _):
            Label("已是最新版 \(v)", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(BrandPalette.signal)
        case .updateAvailable(let manifest):
            Button("下载 \(manifest.version) ↗") {
                if let url = URL(string: manifest.downloadURL) { openURL(url) }
            }.font(.caption.weight(.semibold)).foregroundStyle(BrandPalette.accent)
        case .failed(let message): Text(message).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var updateNotes: some View {
        if case .updateAvailable(let manifest) = updateService.state, !manifest.notes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("发现新版本 \(manifest.version)（Build \(manifest.build) · \(manifest.releasedAt)）")
                    .font(.caption.weight(.semibold)).foregroundStyle(BrandPalette.accent)
                ForEach(manifest.notes, id: \.self) { note in
                    Text("· \(note)").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.vertical, 2)
        }
    }

    private var authorCard: some View {
        EditorCard(title: "作者手记") {
            DetailBodyText("做「盏」最初只是想把自己每天看 Agent 进度、查额度这件事打磨顺手。以前一直守着「如无必要，勿增实体」的底线，后来慢慢觉得，在克制之外给工具留一点生活里的温度和趣味，它才像摆在桌边的一只活的器物，而不是冷冰冰的代码。")
            DetailBodyText("如果你在日常使用里冒出什么有意思的点子，或者碰到任何小毛病，都很欢迎来一起聊。")
            Divider()
            Link(destination: URL(string: "https://github.com/Runezyq/fill/issues")!) {
                Label("反馈问题或提建议", systemImage: "ladybug")
            }
        }
    }

    @ViewBuilder private var authorSection: some View {
        Section("作者手记") {
            VStack(alignment: .leading, spacing: 8) {
                Text("做「盏」最初只是想把自己每天看 Agent 进度、查额度这件事打磨顺手。以前一直守着「如无必要，勿增实体」的底线，后来慢慢觉得，在克制之外给工具留一点生活里的温度和趣味，它才像摆在桌边的一只活的器物，而不是冷冰冰的代码。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("如果你在日常使用里冒出什么有意思的点子，或者碰到任何小毛病，都很欢迎来一起聊。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.vertical, 2)
            Link(destination: URL(string: "https://github.com/Runezyq/fill/issues")!) {
                Label("反馈问题或提建议", systemImage: "ladybug")
            }
        }
    }

    private func linkRow(_ title: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 10) {
                Image(systemName: "globe").frame(width: 20)
                Text(LocalizedStringKey(title)).font(.callout.weight(.medium))
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
    }
}
