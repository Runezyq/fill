import Foundation

/// A local presentation mapping. Ledger keys, billing routes and public-file identifiers never change.
public enum AgentIdentity: String, CaseIterable, Sendable {
    case codex, antigravity, cursor, opencode, workbuddy, qwen, minimax, kimi, deepseek, glm
    case claudeCode = "claude-code"
    case geminiCLI = "gemini-cli"
    case deepSeekHarness = "deepseek-harness"

    public init?(source: String) {
        let raw = source.lowercased()
        let value = raw.hasPrefix("bridge:") ? String(raw.dropFirst(7))
            : raw.hasPrefix("external/") ? String(raw.dropFirst(9)) : raw
        switch value.filter({ $0.isLetter || $0.isNumber }) {
        case "codex", "openaicodex": self = .codex
        case "antigravity", "googleantigravity", "agy": self = .antigravity
        case "cursor", "cursoragent": self = .cursor
        case "claudecode", "claude": self = .claudeCode
        case "gemini", "geminicli": self = .geminiCLI
        case "deepseekharness", "dsh", "deepseekcli": self = .deepSeekHarness
        case "deepseek": self = .deepseek
        case "opencode", "opencodeai": self = .opencode
        case "workbuddy", "tencentworkbuddy": self = .workbuddy
        case "qwencode", "qwen": self = .qwen
        case "minimax", "minimaxcode": self = .minimax
        case "kimi", "kimicode", "kimicli": self = .kimi
        case "glm", "glmcode": self = .glm
        default: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .cursor: "Cursor"
        case .claudeCode: "Claude Code"
        case .geminiCLI: "Gemini CLI"
        case .deepSeekHarness: "DeepSeek Harness"
        case .deepseek: "DeepSeek"
        case .opencode: "OpenCode"
        case .workbuddy: "WorkBuddy"
        case .qwen: "Qwen Code"
        case .minimax: "MiniMax Code"
        case .kimi: "Kimi"
        case .glm: "GLM"
        }
    }

    public var asset: String {
        switch self {
        case .geminiCLI: "gemini"
        case .qwen, .minimax, .kimi, .deepseek, .glm: rawValue
        default: "agent-" + rawValue
        }
    }
}
