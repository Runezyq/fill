#if os(macOS)
import SwiftUI

struct DispatchTaskEditor: View {
    let store: DispatchStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var title = ""
    @State private var detail = ""
    @State private var route = DispatchRoute.auto
    @State private var attempt: DispatchDraft?
    @State private var isSubmitting = false
    @State private var issue: String?

    private var ready: Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return !title.isEmpty && title.unicodeScalars.count <= 120 && !detail.isEmpty && detail.unicodeScalars.count <= 2000
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新建任务").font(.title2.weight(.semibold))
            TextField("任务名称", text: $title).focused($nameFocused)
                .accessibilityIdentifier("dispatch.task.title")
            Picker("执行方式", selection: $route) {
                ForEach(DispatchRoute.allCases) { item in Text(item.title).tag(item) }
            }
            Text("任务说明").font(.callout.weight(.medium))
            TextEditor(text: $detail)
                .font(.body).padding(6)
                .frame(minHeight: 105)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary) }
                .accessibilityLabel("任务说明")
                .accessibilityIdentifier("dispatch.task.detail")
            HStack {
                Text("写清操作入口、期望结果和验收条件。").foregroundStyle(.secondary)
                Spacer()
                Text("\(detail.unicodeScalars.count) / 2000").monospacedDigit().foregroundStyle(.secondary)
            }.font(.caption)
            if let issue {
                Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(isSubmitting)
                Button(isSubmitting ? "正在提交…" : "提交任务", action: submit)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!ready || isSubmitting).accessibilityIdentifier("dispatch.task.submit")
            }
        }
        .padding(24).frame(width: 520)
        .interactiveDismissDisabled(isSubmitting)
        .task { nameFocused = true }
    }

    private func submit() {
        guard ready, !isSubmitting else { return }
        let unchanged = attempt?.title == title && attempt?.detail == detail && attempt?.route == route
        let draft = DispatchDraft(id: unchanged ? attempt?.id ?? UUID() : UUID(), title: title, detail: detail, route: route)
        attempt = draft
        isSubmitting = true
        issue = nil
        Task {
            defer { isSubmitting = false }
            do { try await store.submit(draft); dismiss() }
            catch { issue = (error as? LocalizedError)?.errorDescription ?? "暂时无法提交，请用当前表单重试。" }
        }
    }
}

struct DispatchInbox: View {
    let store: DispatchStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: DispatchCard?
    @State private var reply = ""
    @State private var submitted = Set<Int>()
    @State private var working = false
    @State private var issue: String?

    private var cards: [DispatchCard] { (store.snapshot?.cards ?? []).filter { !submitted.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("待我处理").font(.title2.weight(.semibold))
            if cards.isEmpty {
                ContentUnavailableView("没有待处理的事项", systemImage: "checkmark.circle")
                    .frame(maxHeight: 180)
            } else if let selected, cards.contains(where: { $0.id == selected.id }) {
                Text(selected.title).font(.headline)
                ScrollView { Text(selected.text).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .frame(maxHeight: 150)
                if selected.kind == "ask" {
                    ForEach(selected.options.indices, id: \.self) { index in
                        Button(selected.options[index]) { act(on: selected, choice: index) }.disabled(working)
                    }
                    TextField("回复", text: $reply, axis: .vertical).lineLimit(1...3)
                    Button("提交回复") { act(on: selected, text: reply) }
                        .disabled(working || reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || reply.unicodeScalars.count > 500)
                } else {
                    Button("标记已处理") { act(on: selected) }.disabled(working)
                }
                Button("返回待处理列表") { self.selected = nil; reply = ""; issue = nil }.disabled(working)
            } else {
                List(cards) { card in
                    Button {
                        selected = card; issue = nil
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.title).font(.body.weight(.medium))
                            Text(card.rule).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                }.frame(minHeight: 150, maxHeight: 300)
            }
            if let issue { Text(issue).foregroundStyle(.red).font(.callout) }
            HStack { Spacer(); Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).disabled(working) }
        }
        .padding(24).frame(width: 490)
        .interactiveDismissDisabled(working)
    }

    private func act(on card: DispatchCard, choice: Int? = nil, text: String? = nil) {
        guard !working else { return }
        working = true
        issue = nil
        Task {
            defer { working = false }
            do {
                try await store.answer(card, choice: choice, text: text)
                submitted.insert(card.id); selected = nil; reply = ""
            } catch { issue = (error as? LocalizedError)?.errorDescription ?? "提交失败，请刷新后再试。" }
        }
    }
}
#endif
