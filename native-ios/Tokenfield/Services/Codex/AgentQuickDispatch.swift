#if os(macOS)
import AppKit
import TokenfieldCore

/// Sandboxed, zero-privilege quick prompt dispatcher from the Menu Bar capsule.
/// Copies the user's instruction to the pasteboard and immediately activates the selected Agent's window.
@MainActor
enum AgentQuickDispatch {
    struct Outcome: Equatable {
        let target: DevTaskSource
        let activatedHost: Bool
        let message: String
    }

    private(set) static var recentPrompts: [String] = []

    @discardableResult
    static func send(prompt rawPrompt: String, to target: DevTaskSource) -> Outcome? {
        let trimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(trimmed, forType: .string)

        recentPrompts.removeAll { $0 == trimmed }
        recentPrompts.insert(trimmed, at: 0)
        if recentPrompts.count > 3 {
            recentPrompts.removeLast(recentPrompts.count - 3)
        }

        let activated = HostAppActivator.activate(source: target)
        let targetName = HostAppActivator.displayTargetName(for: target)
        let message = activated
            ? "已切到 \(targetName)，指令已复制（按 ⌘V 发送）"
            : "指令已复制，请打开 \(targetName) 后按 ⌘V 发送"
        return Outcome(target: target, activatedHost: activated, message: message)
    }
}
#endif
