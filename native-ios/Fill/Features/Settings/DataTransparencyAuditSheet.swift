#if os(macOS)
import AppKit
import SwiftUI
import FillCore

/// Compact, single-line Overview pill displayed on first launch (or when any source has a parse error).
struct DataTransparencyOverviewBanner: View {
    let report: AgentDataAuditReport
    let onInspect: () -> Void
    let onDismiss: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tone: Color = report.hasIssues ? BrandPalette.warning : Color.secondary
        HStack(spacing: 10) {
            Image(systemName: report.hasIssues ? "exclamationmark.shield.fill" : "checkmark.shield")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tone)

            Text(bannerHeadline)
                .font(.caption.weight(.medium))
                .foregroundStyle(report.hasIssues ? BrandPalette.warning : .secondary)
                .lineLimit(1)

            Spacer(minLength: 6)

            Button("查看清单", action: onInspect)
                .buttonStyle(WorkspacePressStyle())
                .font(.caption.weight(.semibold))
                .foregroundStyle(report.hasIssues ? BrandPalette.warning : BrandPalette.ink)
                .accessibilityIdentifier("overview.audit-banner.inspect")

            if !report.hasIssues {
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(WorkspacePressStyle())
                .help("知道了")
                .accessibilityLabel("知道了")
                .accessibilityIdentifier("overview.audit-banner.dismiss")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(
            report.hasIssues
                ? BrandPalette.warning.opacity(scheme == .dark ? 0.14 : 0.09)
                : (scheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.03)),
            in: Capsule(style: .continuous)
        )
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    report.hasIssues ? BrandPalette.warning.opacity(0.32) : BrandPalette.hairline(),
                    lineWidth: 0.85
                )
        }
        .accessibilityIdentifier("overview.audit-banner")
    }

    private var bannerHeadline: String {
        if report.hasIssues {
            return "检测到 \(report.activeNormalCount) 个正常源 · \(report.issueCount) 个解析异常"
        }
        return "只读就绪 · \(report.activeNormalCount) 个本地数据源，零对话正文读取"
    }
}

/// Human-centered Data Transparency & Bridge JSON Validation sheet.
/// Never auto-mutates user files; gives full read/never-read transparency, per-source toggles,
/// exact field-level diagnostics, and one-click redacted plain-text copy.
struct DataTransparencyAuditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DataTransparencyAuditStore.self) private var auditStore
    @Environment(CodexMonitorStore.self) private var codex
    @Environment(AntigravityMonitorStore.self) private var antigravity
    @Environment(ClaudeCodeMonitorStore.self) private var claudeCode
    @Environment(GeminiCLIMonitorStore.self) private var geminiCLI
    @Environment(CursorMonitorStore.self) private var cursor
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @Environment(AgentVisibilityPreferences.self) private var visibility
    @Environment(MultiAccountStore.self) private var multiAccount

    @State private var copiedDiagnostics = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .continuumGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 18).padding(.top, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summaryCard

                    if let report = auditStore.report {
                        sourceSection(
                            title: "内置工具",
                            subtitle: "关闭某项后，概览、额度和战报将不再统计它。",
                            items: report.builtInSources
                        )

                        sourceSection(
                            title: "第三方 Agent 与桥接文件",
                            subtitle: "查看已接入的工具和桥接文件。发现格式错误时会列出对应字段。",
                            items: report.thirdPartySources,
                            emptyHint: "还没有第三方工具。可以在设置里选择预设或复制接入提示词。"
                        )
                    } else {
                        ProgressView("正在体检本地数据源…")
                            .frame(maxWidth: .infinity, minHeight: 160)
                    }
                }
                .padding(20)
            }

            Divider()
            footerBar
        }
        .frame(minWidth: 680, idealWidth: 732, minHeight: 510, idealHeight: 622)
        .accessibilityIdentifier("settings.data-audit")
        .task {
            await refreshAudit()
            auditStore.markIntroBannerSeen()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                .font(.title3.weight(.semibold))
                .foregroundStyle(BrandPalette.accent)
                .frame(width: 34, height: 34)
                .background(BrandPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("数据源体检与读取透明")
                    .font(.headline)
                Text("查看每个工具从哪里读取、读取哪些字段。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                Task { await refreshAudit() }
            } label: {
                Label(auditStore.isScanning ? "体检中…" : "重新体检", systemImage: "arrow.clockwise")
            }
            .workspaceAction()
            .controlSize(.small)
            .disabled(auditStore.isScanning)

            Button("完成") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .workspaceAction(prominent: true)
                .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var summaryCard: some View {
        let report = auditStore.report
        let normalCount = report?.activeNormalCount ?? 0
        let issueCount = report?.issueCount ?? 0
        let disabledCount = report?.sources.filter { !$0.isEnabled }.count ?? 0
        let totalCount = report?.sources.count ?? 0

        return HStack(spacing: 12) {
            metricPill(title: "正常", value: "\(normalCount)", color: BrandPalette.signal)
            metricPill(title: "解析异常", value: "\(issueCount)", color: issueCount > 0 ? BrandPalette.warning : .secondary)
            metricPill(title: "已停用", value: "\(disabledCount)", color: .secondary)
            metricPill(title: "总来源", value: "\(totalCount)", color: BrandPalette.accent)
            Spacer()
            if let date = report?.generatedAt {
                Text("上次体检 \(WorkspaceUsageLabel.time(date, now: Date()))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .continuumGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func metricPill(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(color)
        }
        .frame(minWidth: 62, alignment: .leading)
    }

    private func sourceSection(
        title: String,
        subtitle: String,
        items: [AgentSourceAudit],
        emptyHint: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if items.isEmpty, let emptyHint {
                Text(emptyHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .continuumGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ForEach(items) { item in
                    sourceRow(item)
                }
            }
        }
    }

    private func sourceRow(_ item: AgentSourceAudit) -> some View {
        let source = item.id.devTaskSource
        let badge = statusAppearance(for: item)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ToolMark(id: source.rawValue, size: 18)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(item.isEnabled ? BrandPalette.accent : .secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        (item.isEnabled ? BrandPalette.accent : Color.secondary).opacity(0.11),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(item.displayName)
                            .font(.subheadline.weight(.semibold))
                        Text(badge.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(badge.color)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(badge.color.opacity(0.12), in: Capsule())
                        if item.isEnabled && item.recordCount > 0 {
                            Text("\(item.recordCount) 条记录")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 8) {
                        Text(item.resolvedPaths.joined(separator: " · "))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let firstPath = item.resolvedPaths.first,
                           firstPath.hasPrefix("~") || firstPath.hasPrefix("/") {
                            Button {
                                auditStore.revealInFinder(redactedPath: firstPath)
                            } label: {
                                Label("Finder", systemImage: "folder")
                                    .labelStyle(.iconOnly)
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("在 Finder 中显示该只读路径")
                        }
                    }
                }

                Spacer(minLength: 8)

                Toggle("", isOn: Binding(
                    get: { visibility.isEnabled(source) },
                    set: { enabled in
                        visibility.setEnabled(source, enabled)
                        Task { await refreshAudit() }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("audit.toggle.\(item.id.rawKey)")
            }

            // Read whitelist (green) vs Never-read guarantee (gray strikethrough)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    Text("仅读取")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BrandPalette.signal)
                        .frame(width: 44, alignment: .leading)
                    FlowTagList(tags: item.readFields, tint: BrandPalette.signal, strikethrough: false)
                }

                HStack(alignment: .top, spacing: 6) {
                    Text("绝不碰")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)
                    FlowTagList(tags: item.neverReadFields, tint: .secondary, strikethrough: true)
                }

                if let helperDisclosure = item.helperDisclosure, !helperDisclosure.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "person.2.badge.gearshape")
                            .font(.caption2)
                            .foregroundStyle(BrandPalette.accent)
                            .padding(.top, 1)
                        Text(helperDisclosure)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BrandPalette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }

            if let issue = item.issueSummary, !issue.isEmpty, item.isEnabled {
                Text(issue)
                    .font(.caption)
                    .foregroundStyle(BrandPalette.warning)
            }

            if !item.diagnostics.isEmpty, item.isEnabled {
                VStack(alignment: .leading, spacing: 4) {
                    Text("字段级校验诊断（不含任何原始值，不自动改动原文件）")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BrandPalette.warning)
                    ForEach(item.diagnostics.prefix(8)) { diag in
                        Text("• \(diag.shortSummary)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    }
                    if item.diagnostics.count > 8 {
                        Text("… 另有 \(item.diagnostics.count - 8) 条诊断，点击底部「复制脱敏诊断」查看完整列表")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BrandPalette.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(14)
        .continuumGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    item.isEnabled && item.status == .parseError ? BrandPalette.warning.opacity(0.45) : Color.primary.opacity(0.06),
                    lineWidth: 1
                )
        )
    }

    private func statusAppearance(for item: AgentSourceAudit) -> (label: String, color: Color) {
        if !item.isEnabled {
            return ("已停用", .secondary)
        }
        switch item.status {
        case .normal: return ("正常", BrandPalette.signal)
        case .notInstalled: return ("未检测到", .secondary)
        case .parseError: return ("解析异常", BrandPalette.warning)
        }
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            Text("诊断文本已自动将用户主目录替换为 ~ 并剔除邮箱与字段原始值。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                if auditStore.copyRedactedDiagnostics() {
                    copiedDiagnostics = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copiedDiagnostics = false
                    }
                }
            } label: {
                Label(copiedDiagnostics ? "已复制脱敏诊断" : "复制脱敏诊断", systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc")
            }
            .workspaceAction()
            .controlSize(.small)
            .disabled(auditStore.report == nil)
            .accessibilityIdentifier("audit.copy-diagnostics")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func refreshAudit() async {
        await auditStore.runAudit(
            codex: codex,
            antigravity: antigravity,
            claudeCode: claudeCode,
            geminiCLI: geminiCLI,
            cursor: cursor,
            agentBridge: agentBridge,
            visibility: visibility,
            helperContext: multiAccount.preferences.auditContext
        )
    }
}

/// Lightweight wrapping chip row for read / never-read field lists.
private struct FlowTagList: View {
    let tags: [String]
    let tint: Color
    let strikethrough: Bool

    var body: some View {
        SourceFlow(spacing: 5) {
            ForEach(tags, id: \.self) { tag in
                Text(tag)
                    .font(.caption2.monospaced())
                    .strikethrough(strikethrough, color: tint.opacity(0.75))
                    .foregroundStyle(strikethrough ? tint.opacity(0.85) : tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tint.opacity(strikethrough ? 0.08 : 0.11), in: Capsule())
            }
        }
    }
}

/// Simple SwiftUI Layout that wraps subviews onto new lines cleanly without GeometryReader loops.

#endif
