import SwiftUI
import FillCore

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
                            Text(verbatim: preview.sourceName).font(.headline).lineLimit(2)
                                .truncationMode(.middle).textSelection(.enabled)
                            Text("导出于 \(DateCodec.date(preview.candidate.backup.exportedAt)?.formatted(date: .abbreviated, time: .shortened) ?? "未知时间")")
                                .font(.caption).foregroundStyle(.secondary)
                            if !preview.baselineReadable {
                                Label("当前账本无法读取。先保留原始文件，成功后才会写入备份。", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(BrandPalette.warning).font(.callout)
                            } else if let difference = preview.difference, difference.hasChanges {
                                Label("确认后将整本替换，当前账本会先备份到本机。", systemImage: "arrow.triangle.2.circlepath")
                                    .font(.callout)
                                if difference.accounts.removed > 0 {
                                    Text("当前有 \(difference.accounts.removed) 个账号不在备份中，将从账本移除。")
                                        .font(.callout).foregroundStyle(BrandPalette.warning)
                                }
                            } else {
                                Label("内容一致，无需恢复", systemImage: "checkmark.circle").font(.callout)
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
                        BackupAccountReview(review: preview.review)
                            .id(preview.baselineRevision)
                        #if os(macOS)
                        BackupConnectionReview(providers: preview.review.providers)
                        #endif
                        if let difference = preview.difference {
                            comparisonCard(difference, preview: preview)
                        } else {
                            NativeCard {
                                BackupCountsGrid(counts: preview.candidate.counts)
                            }
                        }
                        if let issue = center.lastIssue {
                            Label(issue, systemImage: "exclamationmark.circle").font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("backup.preview.issue")
                        }
                        Text("恢复会替换未保存的账本设置。外观、通知授权和 Codex 趋势保持不变。")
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
        #if os(macOS)
        .nativeEditorSize(height: min(720, (NSScreen.main?.visibleFrame.height ?? 800) - 100))
        #endif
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
            let changes = preview.review.settings.map { setting in
                switch setting {
                case .currency: "显示货币"
                case .rates: "汇率"
                case .reminders: "提前提醒时间"
                case .displayName: "显示名"
                }
            }
            Label(changes.isEmpty ? "设置不变" : "将更新" + changes.joined(separator: "、"),
                  systemImage: changes.isEmpty ? "checkmark" : "slider.horizontal.3")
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
