import SwiftUI
import TokenfieldCore

struct BackupRestorePreviewSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(BackupCenterStore.self) private var center
    @Environment(\.dismiss) private var dismiss
    let previewID: UUID
    private var preview: BackupRestorePreview? { center.restorePreview.flatMap { $0.id == previewID ? $0 : nil } }
    private var stale: Bool { preview.map { $0.baselineRevision != store.revision || $0.baselineReadable != store.canSynchronize } ?? true }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let preview {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(preview.sourceName).font(.headline).textSelection(.enabled)
                            Text("导出于 \(DateCodec.date(preview.candidate.backup.exportedAt)?.formatted(date: .abbreviated, time: .shortened) ?? "未知时间")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        NativeCard {
                            SectionHeading(title: "备份中有什么")
                            BackupCountsGrid(counts: preview.candidate.counts)
                        }
                        if let difference = preview.difference {
                            comparisonCard(difference, preview: preview)
                        } else {
                            NativeCard {
                                Label("当前账本无法读取", systemImage: "exclamationmark.triangle").font(.headline)
                                Text("恢复前会先保留原始文件，再写入这份有效备份。若原文件无法另存，恢复会停止。")
                                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if stale {
                            NativeCard {
                                Label("当前数据已更新", systemImage: "arrow.triangle.2.circlepath").font(.headline)
                                Text("刷新对比后再决定，避免覆盖刚发生的更改。")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                Button("刷新预览") { Task { await center.refreshPreview(store: store, previewID: previewID) } }
                                    .modifier(SecondaryActionStyle()).disabled(center.isBusy)
                                    .accessibilityIdentifier("backup.preview.refresh")
                            }
                        }
                        if let issue = center.lastIssue {
                            Label(issue, systemImage: "exclamationmark.circle").font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("backup.preview.issue")
                        }
                        Text("恢复会替换当前账号、到期事项、使用记录、历史月报及计算设置。未保存的设置编辑也会被替换。当前可读数据会先生成“恢复前保护”备份，之后可从历史中找回。外观、通知授权和 Codex 趋势不变。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if center.isBusy { ProgressView("正在保留当前数据并恢复…").controlSize(.small) }
                    }.padding(NativeLayoutMetrics.pageInset).frame(maxWidth: 700, alignment: .leading).frame(maxWidth: .infinity)
                } else {
                    ContentUnavailableView("预览已关闭", systemImage: "doc")
                }
            }
            .background { AppBackdrop() }
            .localizedNavigationTitle("恢复预览").nativeInlineTitle()
            .nativeBottomActions {
                #if os(iOS)
                cancelButton
                Spacer()
                restoreButton
                #else
                actions
                #endif
            }
        }
        .nativeEditorSize(height: 700)
        .interactiveDismissDisabled(center.isBusy)
    }
    private func comparisonCard(_ difference: BackupDifference, preview: BackupRestorePreview) -> some View {
        NativeCard {
            SectionHeading(title: difference.hasChanges ? "将发生的变化" : "内容一致，无需恢复")
            if let current = preview.currentCounts {
                comparisonRow("服务账号", before: current.accounts, after: preview.candidate.counts.accounts, changes: difference.accounts)
                comparisonRow("到期事项", before: current.expiries, after: preview.candidate.counts.expiries, changes: difference.expiries)
                comparisonRow("使用记录", before: current.usage, after: preview.candidate.counts.usage, changes: difference.usage)
                comparisonRow("历史月报", before: current.statements, after: preview.candidate.counts.statements, changes: difference.statements)
            }
            Label(difference.settingsChanged ? "计算与提醒设置会更新" : "计算与提醒设置相同",
                  systemImage: difference.settingsChanged ? "slider.horizontal.3" : "checkmark")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
    private func comparisonRow(_ title: String, before: Int, after: Int, changes: BackupDifference.Changes) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.subheadline.weight(.medium))
                Spacer(minLength: 12)
                Text("\(before) → \(after)").font(.subheadline).monospacedDigit()
            }
            Text(changes.hasChanges ? "新增 \(changes.added)，删除 \(changes.removed)，修改 \(changes.modified)" : "内容相同")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { cancelButton; Spacer(minLength: 12); restoreButton }
            VStack(spacing: 12) { restoreButton; cancelButton }
        }
    }
    private var cancelButton: some View {
        Button("取消") { center.cancelPreview(previewID: previewID); dismiss() }
            .modifier(SecondaryActionStyle()).keyboardShortcut(.cancelAction).disabled(center.isBusy)
            .accessibilityIdentifier("backup.preview.cancel")
    }
    private var restoreButton: some View {
        Button("备份当前数据并恢复", role: .destructive) {
            Task { if await center.restore(store: store, previewID: previewID) { dismiss() } }
        }
        .modifier(DestructiveActionStyle())
        .disabled(center.isBusy || stale || preview == nil || preview?.difference?.hasChanges == false)
        .accessibilityIdentifier("backup.preview.restore")
    }
}
