import SwiftUI
import FillCore

struct ExpiryEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Expiry
    @State private var confirmingDelete = false
    @State private var validationMessage: String?
    @FocusState private var editingTitle: Bool
    private let quickTitles = ["完全重置券", "免费试用到期", "中转站额度到期", "活动赠送额度"]

    init(expiry: Expiry) { _draft = State(initialValue: expiry) }

    var body: some View {
        NavigationStack {
            EditorScroll(maxWidth: 580) {
                EditorCard(title: "到期项", footer: "重置券、试用期、赠送额度，到期前提醒你用掉。提醒可在设置中开启。") {
                    TextField("名称", text: $draft.title).textFieldStyle(.roundedBorder).focused($editingTitle).accessibilityIdentifier("expiry.title")
                    Divider()
                    EditorRow(title: "快速填写") {
                        Menu("快速填写") {
                            ForEach(quickTitles, id: \.self) { title in Button(title) { draft.title = title } }
                        }
                        .labelsHidden()
                    }
                    Divider()
                    EditorRow(title: "关联账号") {
                        Picker("关联账号", selection: $draft.accountId) {
                            Text("不关联").tag(Int?.none)
                            ForEach(store.accounts) { Text($0.name).tag(Optional($0.id)) }
                        }.labelsHidden().accessibilityIdentifier("expiry.account")
                    }
                    Divider()
                    EditorRow(title: "到期时间") {
                        DatePicker("到期时间", selection: Binding(get: {
                            DateCodec.date(draft.expiresAt) ?? Date()
                        }, set: { draft.expiresAt = DateCodec.iso($0) }), displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                    }
                    Divider()
                    Toggle("已经用掉了 / 已完成", isOn: $draft.done).toggleStyle(.switch).accessibilityIdentifier("expiry.done")
                }
                if let message = validationMessage {
                    Text(message).font(.callout).foregroundStyle(.red)
                }
                if draft.id != 0 {
                    EditorCard {
                        Button("删除到期项", role: .destructive) { confirmingDelete = true }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                            .accessibilityIdentifier("expiry.delete")
                    }
                }
            }
            .nativeScrollDismissesKeyboard()
            .nativeValidationFeedback(validationMessage)
            .nativeEditingBar(isEditing: true) {
                Button("取消") { dismiss() }.modifier(SecondaryActionStyle()).accessibilityIdentifier("editor.cancel")
                Spacer()
                Button("保存", action: save).modifier(PrimaryActionStyle()).accessibilityIdentifier("editor.save")
            }
            .localizedNavigationTitle(draft.id == 0 ? "添加到期项" : "编辑到期项")
            .nativeInlineTitle()
            .toolbar {
                #if os(macOS)
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.workspaceAction().keyboardShortcut(.cancelAction).accessibilityIdentifier("editor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).workspaceAction(prominent: true).keyboardShortcut(.defaultAction).fontWeight(.semibold).accessibilityIdentifier("editor.save")
                }
                #endif
            }
            .confirmationDialog("删除「\(draft.title)」？", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("删除到期项", role: .destructive) {
                    if store.deleteExpiry(id: draft.id) { dismiss() }
                }
                Button("取消", role: .cancel) { }
            }
        }
        .nativeEditorSize(height: 480)
    }

    private func save() {
        editingTitle = false
        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.title.isEmpty { draft.title = "到期项" }
        if store.saveExpiry(draft) { dismiss() }
        else { validationMessage = store.errorMessage ?? "保存失败，请重试。" }
    }
}
