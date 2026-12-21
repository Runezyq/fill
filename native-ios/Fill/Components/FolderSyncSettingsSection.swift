import SwiftUI
import UniformTypeIdentifiers

struct FolderSyncSettingsSection: View {
    let service: FolderSyncService
    let store: AppStore
    @State private var selecting = false
    @State private var candidate: URL?
    @State private var confirming = false
    @State private var pickerIssue: String?

    var body: some View {
        Section {
            if let folder = service.folderName {
                LabeledContent("已选文件夹", value: folder)
                if let last = service.lastSynced {
                    LabeledContent("本机上次同步") { Text(last, format: .dateTime.month().day().hour().minute()) }
                }
                if let peers = service.peerCount, peers > 0 {
                    LabeledContent("检测到的其他设备", value: peers.formatted())
                }
            }
            if service.isSyncing { ProgressView("正在检查同步文件夹…").controlSize(.small) }
            Label(service.detail, systemImage: "folder.badge.gearshape")
                .font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("settings.folder-sync.status")
            if let pickerIssue { Text(pickerIssue).font(.footnote).foregroundStyle(.red) }
            Button(service.folderName == nil ? "选择同步文件夹…" : "更换同步文件夹…") { selecting = true }
                .disabled(service.isSyncing).accessibilityIdentifier("settings.folder-sync.select")
            if service.folderName != nil {
                Button("立即检查") { Task { await service.sync(store: store) } }.disabled(service.isSyncing)
                Button("断开文件夹同步") { service.disconnect() }.disabled(service.isSyncing)
            }
        } header: { Text("账本文件夹同步") } footer: {
            Text("在 iCloud Drive 建一个专用私有文件夹，Mac 和 iPhone 各选一次。应用打开后会自动检查。同步账本操作、网关花费和 Codex 额度摘要。密钥和派工记录留在本机。")
        }
        .fileImporter(isPresented: $selecting, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            do {
                pickerIssue = nil
                candidate = try result.get().first
                confirming = candidate != nil
            } catch { pickerIssue = "暂时无法选择同步文件夹。" }
        }
        .confirmationDialog("连接账本同步文件夹？", isPresented: $confirming, titleVisibility: .visible) {
            Button("连接并合并账本") {
                guard let candidate else { return }
                Task { await service.connect(candidate, store: store) }
                self.candidate = nil
            }
            Button("取消", role: .cancel) { candidate = nil }
        } message: {
            Text("Fill 会在「\(candidate?.lastPathComponent ?? "")」中合并账本，并共享网关花费和 Codex 额度摘要。请确认这是你自己的私有文件夹。")
        }
    }
}
