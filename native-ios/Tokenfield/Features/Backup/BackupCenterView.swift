import SwiftUI
import UniformTypeIdentifiers
import TokenfieldCore

struct BackupCenterView: View {
    @Environment(AppStore.self) private var store
    @Environment(BackupCenterStore.self) private var center
    @Environment(\.dynamicTypeSize) private var typeSize
    var openImportOnAppear = false
    @State private var didOpenImport = false
    @State private var importing = false
    @State private var exporting = false
    @State private var preparingExport = false
    @State private var exportDocument = BackupExportDocument(data: Data())
    @State private var exportType = UTType.json
    @State private var exportName = "tokenfield-backup"
    @State private var fileIssue: String?
    @State private var originalToRemove: BackupProtectedOriginal?
    @State private var presentedPreview: BackupRestorePreview?

    private var busy: Bool { center.isBusy || preparingExport }

    var body: some View {
        ExperiencePage(maximumWidth: 1000) { width in
            VStack(alignment: .leading, spacing: 22) {
                PageIntro(eyebrow: "本机保存，放心迁移", title: "备份与恢复", detail: "先看清变化，再恢复到你需要的记录。")
                currentDataCard
                automaticCard
                if let issue = center.lastIssue { issueCard(issue) }
                historyCard
                if !center.protectedOriginals.isEmpty { originalsCard }
                Text("本机备份不会自动传到另一台设备。导出 JSON 后，可在 Mac 或 iPhone 导入；重要备份请另存到“文件”或你选择的位置。外观、通知授权和 Codex 额度趋势不包含在账本备份中。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .localizedNavigationTitle("备份与恢复").nativeInlineTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await center.refresh() } } label: { Label("刷新", systemImage: "arrow.clockwise") }
                    .disabled(busy).accessibilityIdentifier("backup.refresh")
            }
        }
        .task {
            if openImportOnAppear && !didOpenImport { didOpenImport = true; importing = true }
            await center.refresh()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json], allowsMultipleSelection: false, onCompletion: readImport)
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: exportType, defaultFilename: exportName) { result in
            if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError { fileIssue = error.localizedDescription }
        }
        .onChange(of: center.restorePreview?.id, initial: true) { _, id in
            if let current = presentedPreview?.id {
                if current != id { presentedPreview = nil }
            } else { presentedPreview = center.restorePreview }
        }
        .sheet(item: Binding(get: { presentedPreview }, set: { value in
            let previous = presentedPreview?.id
            presentedPreview = value
            if value == nil, let previous { center.cancelPreview(previewID: previous) }
        }), onDismiss: {
            // A later candidate gets its own sheet and confirmation, never an old dismissal.
            if presentedPreview == nil { presentedPreview = center.restorePreview }
        }) { preview in
            BackupRestorePreviewSheet(previewID: preview.id)
        }
        .confirmationDialog("移除这份原始文件副本？", isPresented: Binding(get: { originalToRemove != nil }, set: { if !$0 { originalToRemove = nil } }), titleVisibility: .visible) {
            if let original = originalToRemove {
                Button("移除这份原始副本", role: .destructive) {
                    originalToRemove = nil
                    Task { _ = await center.removeProtectedOriginal(id: original.id) }
                }
            }
            Button("取消", role: .cancel) { originalToRemove = nil }
        } message: {
            Text("请先导出并确认已保存到其他位置。移除后无法再从本机中心取回这份原始副本；当前账本与普通备份不受影响。")
        }
        .alert("操作未完成", isPresented: Binding(get: { fileIssue != nil }, set: { if !$0 { fileIssue = nil } })) {
            Button("知道了", role: .cancel) { fileIssue = nil }
        } message: { Text(fileIssue ?? "") }
    }

    private var currentDataCard: some View {
        NativeCard {
            SectionHeading(title: "这台设备的账本", subtitle: store.canSynchronize ? "更改会先保存在本机" : "当前数据需要恢复，原文件仍在本机")
            if store.canSynchronize {
                BackupCountsGrid(counts: BackupCounts(store.backup))
            } else {
                Label("当前文件无法读取。导入有效备份后，会先另存原始文件再恢复。", systemImage: "exclamationmark.triangle")
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                ShareLink(item: store.dataFileURL) { Label("导出当前原始文件", systemImage: "square.and.arrow.up") }
                    .modifier(SecondaryActionStyle())
            }
            #if os(iOS)
            VStack(spacing: 10) { mainActions }
            #else
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { mainActions }
                VStack(alignment: .leading, spacing: 12) { mainActions }
            }
            #endif
            if busy { ProgressView(center.isBusy ? "正在处理备份…" : "正在准备导出…").controlSize(.small) }
            Text(LocalizedStringKey(center.statusText)).font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("backup.status")
        }
    }
    @ViewBuilder private var mainActions: some View {
        Button { Task { _ = await center.createManual(store: store) } } label: {
            Text("立即备份").nativeExpandedActionLabel()
        }
            .modifier(PrimaryActionStyle()).disabled(busy || !store.canSynchronize)
            .accessibilityIdentifier("backup.manual")
        Button { exportCurrent() } label: { Text("导出当前数据").nativeExpandedActionLabel() }
            .modifier(SecondaryActionStyle()).disabled(busy || !store.canSynchronize)
            .accessibilityIdentifier("backup.export-current")
        Button { importing = true } label: { Text("导入 JSON…").nativeExpandedActionLabel() }
            .modifier(SecondaryActionStyle()).disabled(busy)
            .accessibilityIdentifier("backup.import")
    }
    private var automaticCard: some View {
        NativeCard {
            Toggle(isOn: Binding(get: { center.automaticEnabled }, set: { value in Task { await center.setAutomaticEnabled(value, store: store) } })) {
                Label("自动本机备份", systemImage: "clock.arrow.circlepath").font(.headline)
            }.disabled(busy).accessibilityIdentifier("backup.automatic")
            if let entry = center.latestAutomatic {
                LabeledContent("最近自动备份", value: entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline).accessibilityIdentifier("backup.last-automatic")
            }
            Text("首次运行保存有效数据。以后在账本变化或重新打开应用时检查：内容有变化且距上次满 24 小时，才新增一份。关闭后仍可手动备份。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var historyCard: some View {
        NativeCard {
            SectionHeading(title: "备份历史", subtitle: "最多保留 20 份、30 天、100 MB；重要备份请导出另存")
            if center.isLoading && !center.isLoaded {
                ProgressView("正在读取本机备份…")
            } else if center.entries.isEmpty {
                Label("还没有本机备份", systemImage: "externaldrive").font(.headline)
                Text("点“立即备份”保存当前记录，或导入其他设备导出的 JSON。")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(center.entries) { entry in
                    archiveRow(entry)
                    if entry.id != center.entries.last?.id { Divider() }
                }
            }
            if center.unreadableCount > 0 {
                Label("\(center.unreadableCount) 个文件无法作为有效备份读取，已保留原文件。", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func archiveRow(_ entry: BackupArchiveEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.createdAt, format: .dateTime.year().month().day().hour().minute()).font(.subheadline.weight(.medium))
                Spacer(minLength: 12)
                Text(LocalizedStringKey(entry.reason.displayTitle)).font(.caption).foregroundStyle(.secondary)
            }
            Text("服务 \(entry.counts.accounts) · 事项 \(entry.counts.expiries) · 使用记录 \(entry.counts.usage) · 月报 \(entry.counts.statements)")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                Button("预览恢复") { Task { await center.preview(entryID: entry.id, store: store) } }
                    .modifier(SecondaryActionStyle()).disabled(busy).accessibilityIdentifier("backup.preview.\(entry.id)")
                Button("导出") { exportEntry(entry.id) }
                    .modifier(SecondaryActionStyle()).disabled(busy).accessibilityIdentifier("backup.export.\(entry.id)")
                Spacer(minLength: 0)
                Text(ByteCountFormatter.string(fromByteCount: Int64(entry.bytes), countStyle: .file)).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }
    private var originalsCard: some View {
        NativeCard {
            SectionHeading(title: "原始文件保护", subtitle: "恢复损坏账本前另存的原文件，请先导出再移除；它们不是有效 JSON 备份")
            ForEach(center.protectedOriginals) { original in
                VStack(alignment: .leading, spacing: 10) {
                    Text(original.createdAt, format: .dateTime.year().month().day().hour().minute()).font(.subheadline)
                    HStack {
                        Button("导出原始副本") { exportOriginal(original.id) }.modifier(SecondaryActionStyle()).disabled(busy)
                        Button("移除副本…", role: .destructive) { originalToRemove = original }
                            .modifier(SecondaryActionStyle(tint: .red)).disabled(busy)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }
    private func issueCard(_ issue: String) -> some View {
        NativeCard {
            Label(issue, systemImage: "exclamationmark.circle").font(.subheadline)
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("backup.issue")
            Button("关闭提示") { center.dismissIssue() }.modifier(SecondaryActionStyle())
        }
    }
    private func readImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            if let url = urls.first { Task { await center.preview(fileURL: url, store: store) } }
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError { fileIssue = error.localizedDescription }
        }
    }
    private func exportCurrent() {
        guard store.canSynchronize else { fileIssue = BackupRestoreIssue.unreadable.localizedDescription; return }
        var value = store.backup; value.exportedAt = DateCodec.iso(Date())
        let snapshot = value
        Task {
            await prepareExport(name: "tokenfield-backup-\(DateCodec.day(Date()))", type: .json) {
                try await Task.detached(priority: .utility) { try snapshot.portableEncoded() }.value
            }
        }
    }
    private func exportEntry(_ id: String) {
        Task { await prepareExport(name: "tokenfield-backup-\(id.prefix(8))", type: .json) { try await center.export(entryID: id) } }
    }
    private func exportOriginal(_ id: String) {
        Task { await prepareExport(name: "tokenfield-original-\(id.prefix(8))", type: .data) { try await center.exportProtectedOriginal(id: id) } }
    }
    @MainActor private func prepareExport(name: String, type: UTType, read: () async throws -> Data) async {
        guard !preparingExport else { return }
        preparingExport = true
        defer { preparingExport = false }
        do {
            exportDocument = BackupExportDocument(data: try await read()); exportType = type; exportName = name
            exporting = true
        } catch { fileIssue = "无法生成导出文件：\(error.localizedDescription)" }
    }
}

private struct BackupExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .data] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

extension BackupArchiveReason {
    var displayTitle: String {
        switch self { case .automatic: return "自动备份"; case .manual: return "手动备份"; case .beforeRestore: return "恢复前保护" }
    }
}

struct BackupCountsGrid: View {
    let counts: BackupCounts
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), alignment: .leading), count: typeSize.isAccessibilitySize ? 2 : 4)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
            metric("服务", counts.accounts); metric("到期事项", counts.expiries)
            metric("使用记录", counts.usage); metric("历史月报", counts.statements)
        }
    }
    private func metric(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(value.formatted()).font(.title2.weight(.semibold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
    }
}
