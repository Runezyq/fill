import SwiftUI
import FillCore
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Guided helper for Antigravity / AI subscription & dual-window (5h + 7d) reset configuration.
/// Supports BOTH direct 1-click 5h/7d reset setup AND 2-step AI prompt import.
struct AISubscriptionPromptSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case quickReset = "直接设 5h / 7d"
        case aiPrompt = "AI 提示词导入"
        var id: String { rawValue }
    }

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var mode: Mode = .quickReset
    @State private var enableFiveHour = true
    @State private var fiveRemainingHours = 4
    @State private var fiveRemainingMinutes = 30
    @State private var enableWeekly = true
    @State private var weekRemainingDays = 6
    @State private var weekRemainingHours = 0
    @State private var weekRemainingMinutes = 0
    @State private var quickLoaded = false

    @State private var copiedPrompt = false
    @State private var replyText = ""
    @State private var updateExisting = true
    @State private var feedbackMessage: String?

    private var parsed: ParsedAISubscription? {
        AISubscriptionPromptParser.parse(replyText)
    }

    private var antigravityAccount: Account? {
        store.accounts.first {
            $0.provider == "gemini"
                || $0.name.localizedCaseInsensitiveContains("antigravity")
                || $0.name.localizedCaseInsensitiveContains("gemini")
        }
    }

    private var matchingAccount: Account? {
        guard let parsed else { return nil }
        return store.accounts.first { account in
            account.name.localizedCaseInsensitiveCompare(parsed.name) == .orderedSame
                || (parsed.provider != "custom" && account.provider == parsed.provider)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    CohesiveSegmentedBar(
                        items: Mode.allCases.map { .init($0, title: $0.rawValue) },
                        selection: $mode
                    )

                    if mode == .quickReset {
                        quickResetCard
                    } else {
                        stepOneCard
                        stepTwoCard
                        if let parsed {
                            previewCard(parsed)
                        } else if !replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Label("未识别到有效的订阅字段，请确认粘贴了 AI 按模板输出的内容。", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }

                    if let feedbackMessage {
                        Label(feedbackMessage, systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BrandPalette.accent)
                    }
                }
                .padding(20)
            }
            .background { AppBackdrop() }
            .localizedNavigationTitle("Antigravity 周期与订阅导入")
            .nativeInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.workspaceAction()
                }
                ToolbarItem(placement: .confirmationAction) {
                    if mode == .quickReset {
                        Button("保存 5h / 7d 周期") {
                            applyQuickReset()
                        }
                        .workspaceAction(prominent: true)
                    } else {
                        Button(matchingAccount != nil && updateExisting ? "更新到账本" : "导入到账本") {
                            applyImport()
                        }
                        .workspaceAction(prominent: true)
                        .disabled(parsed == nil)
                    }
                }
            }
        }
        .nativeEditorSize(height: 620)
        .onAppear { loadExistingAntigravityDatesIfNeeded() }
    }

    private var computedFiveHourDate: Date {
        let totalSeconds = TimeInterval(max(1, fiveRemainingHours * 60 + fiveRemainingMinutes) * 60)
        return Date().addingTimeInterval(totalSeconds)
    }

    private var computedWeeklyDate: Date {
        let totalSeconds = TimeInterval(max(1, (weekRemainingDays * 24 + weekRemainingHours) * 60 + weekRemainingMinutes) * 60)
        return Date().addingTimeInterval(totalSeconds)
    }

    private var quickResetCard: some View {
        ContinuumCard(padding: 16, cornerRadius: 16) {
            Text("按剩余时长设置 Antigravity 的 5h 与 7d 重置")
                .font(.subheadline.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
            Text("直接填入「几天几小时几分后重置」，无需自己换算日期，保存后概览与算力日历会立即同步。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            Toggle("追踪 5h 窗口重置", isOn: $enableFiveHour)
                .toggleStyle(.switch)
            if enableFiveHour {
                HStack(spacing: 12) {
                    Text("多久后重置")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Stepper(value: $fiveRemainingHours, in: 0...5) {
                        Text("\(fiveRemainingHours) 小时")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    .fixedSize()
                    Stepper(value: $fiveRemainingMinutes, in: 0...59) {
                        Text("\(fiveRemainingMinutes) 分")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    .fixedSize()
                }
                Text("预计重置：\(computedFiveHourDate.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(BrandPalette.accent)
            }

            Divider()

            Toggle("追踪 7d 周重置", isOn: $enableWeekly)
                .toggleStyle(.switch)
            if enableWeekly {
                HStack(spacing: 10) {
                    Text("多久后重置")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Stepper(value: $weekRemainingDays, in: 0...7) {
                        Text("\(weekRemainingDays) 天")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    .fixedSize()
                    Stepper(value: $weekRemainingHours, in: 0...23) {
                        Text("\(weekRemainingHours) 小时")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    .fixedSize()
                    Stepper(value: $weekRemainingMinutes, in: 0...59) {
                        Text("\(weekRemainingMinutes) 分")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    .fixedSize()
                }
                Text("预计重置：\(computedWeeklyDate.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(BrandPalette.accent)
            }
        }
    }

    private var stepOneCard: some View {
        ContinuumCard(padding: 16, cornerRadius: 16) {
            HStack {
                Label("第 1 步 · 复制提示词发给 AI", systemImage: "doc.on.doc")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Button {
                    copyToClipboard(AISubscriptionPromptTemplate.promptText)
                    copiedPrompt = true
                } label: {
                    Label(copiedPrompt ? "已复制" : "复制提示词", systemImage: copiedPrompt ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: !copiedPrompt))
            }

            Text("将下方提示词（可附带订阅邮件或账单截图）发给 AI，自动提取金额、币种（CNY / USD / JPY）、续费日及 5h / 7d 重置时刻。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(AISubscriptionPromptTemplate.promptText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var stepTwoCard: some View {
        ContinuumCard(padding: 16, cornerRadius: 16) {
            HStack {
                Label("第 2 步 · 粘贴 AI 的回复", systemImage: "square.and.arrow.down")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Button {
                    if let text = readFromClipboard() {
                        replyText = text
                    }
                } label: {
                    Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(ContinuumGlassButtonStyle())
            }

            TextEditor(text: $replyText)
                .font(.system(size: 12, design: .monospaced))
                .frame(minHeight: 112, maxHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8)
                )
        }
    }

    private func previewCard(_ item: ParsedAISubscription) -> some View {
        let unifiedText = NativeFormat.convertedMoney(item.monthlyCost, currency: item.currency, settings: store.settings)
        let originalText = NativeFormat.money(item.monthlyCost, currency: item.currency)
        return ContinuumCard(padding: 16, cornerRadius: 16) {
            HStack {
                Label("解析预览", systemImage: "sparkles")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(BrandPalette.accent)
                Spacer()
                Text(item.currency.displayName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }

            VStack(alignment: .leading, spacing: 6) {
                previewRow("服务名称", item.name)
                previewRow("订阅费用", item.currency == store.settings.displayCurrency ? originalText : "\(originalText)（折合 \(unifiedText)）")
                previewRow("重置周期", item.resetKind == .hours ? "每 \(Int(item.resetHours ?? 5)) 小时" : item.resetKind.label)
                if let renewAt = item.renewAt { previewRow("续费日期", renewAt) }
                if let anchor = item.resetAnchor { previewRow("5h 重置锚点", anchor) }
                if let weekly = item.weeklyResetAnchor { previewRow("7d 周重置锚点", weekly) }
                if !item.note.isEmpty { previewRow("备注", item.note) }
            }

            if let existing = matchingAccount {
                Divider()
                Toggle("更新已有账户「\(existing.name)」", isOn: $updateExisting)
                    .font(.caption.weight(.medium))
            }
        }
    }

    private func previewRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.caption.weight(.semibold)).monospacedDigit()
        }
    }

    private func loadExistingAntigravityDatesIfNeeded() {
        guard !quickLoaded else { return }
        quickLoaded = true
        let now = Date()
        guard let existing = antigravityAccount else { return }
        if existing.resetKind == .hours, let next5 = Schedule.nextReset(existing, now: now) {
            enableFiveHour = true
            let totalMins = max(1, Int(round(next5.timeIntervalSince(now) / 60)))
            fiveRemainingHours = min(5, totalMins / 60)
            fiveRemainingMinutes = totalMins % 60
        } else {
            enableFiveHour = existing.resetKind == .hours
        }
        if let next7 = Schedule.nextWeeklyReset(existing, now: now) {
            enableWeekly = true
            let totalMins = max(1, Int(round(next7.timeIntervalSince(now) / 60)))
            let totalHours = totalMins / 60
            weekRemainingDays = min(7, totalHours / 24)
            weekRemainingHours = totalHours % 24
            weekRemainingMinutes = totalMins % 60
        } else {
            enableWeekly = false
            weekRemainingDays = 6
            weekRemainingHours = 0
            weekRemainingMinutes = 0
        }
    }

    private func applyQuickReset() {
        let now = Date()
        let targetFiveDate = computedFiveHourDate
        let targetWeekDate = computedWeeklyDate
        var account = antigravityAccount ?? {
            var blank = Account.blank(catalog: store.catalog, now: now)
            blank.name = "Antigravity (Gemini)"
            blank.provider = "gemini"
            blank.planId = "gemini-pro"
            blank.monthlyCost = 19.99
            blank.currency = .usd
            return blank
        }()

        if enableFiveHour {
            account.resetKind = .hours
            account.resetHours = account.resetHours ?? 5
            account.resetAnchor = DateCodec.iso(targetFiveDate)
        } else if enableWeekly {
            account.resetKind = .weekly
            account.resetAnchor = DateCodec.iso(targetWeekDate)
        } else {
            account.resetKind = .none
            account.resetAnchor = nil
        }
        account.weeklyResetAnchor = enableWeekly ? DateCodec.iso(targetWeekDate) : nil
        account.notifyReset = enableFiveHour || enableWeekly

        if store.saveAccount(account) {
            feedbackMessage = "已保存 Antigravity 5h / 7d 重置周期。"
            dismiss()
        }
    }

    private func applyImport() {
        guard let parsed else { return }
        let target = updateExisting ? matchingAccount : nil
        let account = parsed.applying(to: target)
        if store.saveAccount(account) {
            feedbackMessage = target != nil ? "已更新「\(account.name)」的费用与重置周期。" : "已添加「\(account.name)」到订阅账本。"
            dismiss()
        }
    }

    private func copyToClipboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #elseif canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
    }

    private func readFromClipboard() -> String? {
        #if os(macOS)
        return NSPasteboard.general.string(forType: .string)
        #elseif canImport(UIKit)
        return UIPasteboard.general.string
        #else
        return nil
        #endif
    }
}
