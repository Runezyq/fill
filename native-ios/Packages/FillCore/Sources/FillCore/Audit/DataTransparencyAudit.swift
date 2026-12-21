import Foundation

/// Health status of a monitored local Agent data source.
public enum AgentSourceAuditStatus: String, Codable, Equatable, Hashable, Sendable {
    case normal
    case notInstalled
    case parseError
}

/// Stable identifier for any built-in or third-party data source in transparency audits.
public enum AgentSourceAuditID: Hashable, Codable, Sendable, Identifiable {
    case codex
    case antigravity
    case claudeCode
    case geminiCLI
    case cursor
    case localAgent(String)
    case bridge(String)

    public var id: String { rawKey }

    public var rawKey: String {
        switch self {
        case .codex: return "codex"
        case .antigravity: return "antigravity"
        case .claudeCode: return "claude-code"
        case .geminiCLI: return "gemini-cli"
        case .cursor: return "cursor"
        case .localAgent(let id): return "local:\(id)"
        case .bridge(let id): return "bridge:\(id)"
        }
    }

    public var devTaskSource: DevTaskSource {
        switch self {
        case .codex: return .codex
        case .antigravity: return .antigravity
        case .claudeCode: return .claudeCode
        case .geminiCLI: return .geminiCLI
        case .cursor: return .cursor
        case .localAgent(let id):
            let name = LocalAgentKind(rawValue: id)?.displayName ?? id
            return .thirdParty(id: id, name: name)
        case .bridge(let id):
            return .thirdParty(id: id, name: id)
        }
    }

    public var isBuiltIn: Bool {
        switch self {
        case .codex, .antigravity, .claudeCode, .geminiCLI, .cursor: return true
        case .localAgent, .bridge: return false
        }
    }
}

/// Single source of truth for what Fill reads and strictly never reads from each source.
public struct AgentSourceReadContract: Equatable, Sendable {
    public let defaultPaths: [String]
    public let readFields: [String]
    public let neverReadFields: [String]
    public let helperDisclosure: String?

    public init(
        defaultPaths: [String],
        readFields: [String],
        neverReadFields: [String],
        helperDisclosure: String? = nil
    ) {
        self.defaultPaths = defaultPaths
        self.readFields = readFields
        self.neverReadFields = neverReadFields
        self.helperDisclosure = helperDisclosure
    }

    public static func contract(
        for sourceID: AgentSourceAuditID,
        helperContext: AccountHelperAuditContext = .disabled
    ) -> AgentSourceReadContract {
        switch sourceID {
        case .codex:
            if helperContext.helperEnabled {
                let canSwitch = helperContext.allowCodexQuickSwitch
                return AgentSourceReadContract(
                    defaultPaths: ["~/.codex/sessions/", "~/.codex/session_index.jsonl", "~/.codex/config.toml", "~/.codex/models_cache.json"],
                    readFields: [
                        "timestamp",
                        "type (token_count / turn_context)",
                        "model / service_tier（会话与默认档）",
                        "models.slug / service_tiers（倍速说明）",
                        "info.total_token_usage",
                        "rate_limits (5h / 7d)",
                        "session_meta.id",
                        "本机 Helper 加盐指纹（不进 App 明文）"
                    ],
                    neverReadFields: [
                        "message.content",
                        "prompt",
                        "response",
                        "tool_output",
                        "App 进程永不读取 auth.json / 明文 Token"
                    ],
                    helperDisclosure: canSwitch
                        ? "已开启本机账号助手。助手管理 Codex 登录文件 auth.json、提供商配置和本机保险箱。选用 CC Switch 导入时只读其数据库。应用只接收入口名称、主机名、指纹和状态，不接收密钥。"
                        : "已开启账号识别助手（未开启一键切号）：独立本机 Helper 仅读取账号 ID 生成加盐指纹，不写入 auth.json，明文不落盘、不进 App。"
                )
            }
            return AgentSourceReadContract(
                defaultPaths: ["~/.codex/sessions/", "~/.codex/session_index.jsonl", "~/.codex/config.toml", "~/.codex/models_cache.json"],
                readFields: [
                    "timestamp",
                    "type (token_count / turn_context)",
                    "model / service_tier（会话与默认档）",
                    "models.slug / service_tiers（倍速说明）",
                    "info.total_token_usage",
                    "rate_limits (5h / 7d)",
                    "session_meta.id"
                ],
                neverReadFields: [
                    "message.content",
                    "prompt",
                    "response",
                    "tool_output",
                    "auth.json / API Key"
                ]
            )
        case .antigravity:
            if helperContext.helperEnabled {
                let canGuide = helperContext.allowAntigravityGuidedSwitch
                return AgentSourceReadContract(
                    defaultPaths: [
                        "~/.gemini/antigravity/conversation_summaries.db",
                        "~/.gemini/antigravity/plugin_data/" + FillStorage.quotaPlugin + "/"
                    ],
                    readFields: [
                        "session.phase",
                        "pool.remainingPercent",
                        "pool.resetsAt",
                        "dailyUsage.tokens",
                        "dailyUsage.requests",
                        "本机 Helper 单向加盐指纹（由 agy login --status 计算）"
                    ],
                    neverReadFields: [
                        "对话正文",
                        "附件内容",
                        "Keychain 凭据与 Electron Safe Storage",
                        "明文账号邮箱（哈希后立即丢弃）"
                    ],
                    helperDisclosure: canGuide
                        ? "已开启账号切换助手：本机 Helper 仅将 agy login --status 输出在内存中转成加盐哈希，明文不落盘；切号走官方 agy logout / agy login 流程，绝不碰 Keychain 与 Electron 加密存储。"
                        : "已开启账号识别助手（未开启切号引导）：本机 Helper 仅在内存中把 agy login --status 转为加盐指纹，明文不落盘、不进 App。"
                )
            }
            return AgentSourceReadContract(
                defaultPaths: [
                    "~/.gemini/antigravity/conversation_summaries.db",
                    "~/.gemini/antigravity/plugin_data/" + FillStorage.quotaPlugin + "/"
                ],
                readFields: [
                    "session.phase",
                    "pool.remainingPercent",
                    "pool.resetsAt",
                    "dailyUsage.tokens",
                    "dailyUsage.requests"
                ],
                neverReadFields: [
                    "对话正文",
                    "附件内容",
                    "OAuth Token",
                    "账号邮箱"
                ]
            )
        case .claudeCode:
            return AgentSourceReadContract(
                defaultPaths: ["~/.claude/projects/"],
                readFields: [
                    "message.id / requestId",
                    "timestamp",
                    "model",
                    "usage.input / cache / output_tokens"
                ],
                neverReadFields: [
                    "message.content",
                    "prompt",
                    "代码片段",
                    "credentials / API Key"
                ]
            )
        case .geminiCLI:
            return AgentSourceReadContract(
                defaultPaths: ["~/.gemini/tmp/*/chats/*.json"],
                readFields: [
                    "timestamp",
                    "model",
                    "tokens.input / cached / output / thoughts / tool"
                ],
                neverReadFields: [
                    "对话正文",
                    "Prompt",
                    "Google 凭据",
                    "环境变量"
                ]
            )
        case .cursor:
            return AgentSourceReadContract(
                defaultPaths: ["Cursor 本地只读状态"],
                readFields: [
                    "session.phase",
                    "usage_summary"
                ],
                neverReadFields: [
                    "源代码内容",
                    "聊天正文",
                    "登录凭据"
                ]
            )
        case .localAgent(let id):
            let defaultPath = LocalAgentKind(rawValue: id).map { "~/\($0.defaultDirectory)/" } ?? "~/." + FillStorage.service + "/"
            return AgentSourceReadContract(
                defaultPaths: [defaultPath],
                readFields: [
                    "session.status / updatedAt",
                    "dailyUsage.totalTokens",
                    "dailyUsage.requests",
                    "model"
                ],
                neverReadFields: [
                    "对话正文",
                    "附件文件",
                    "API Key",
                    "个人文档"
                ]
            )
        case .bridge(let id):
            return AgentSourceReadContract(
                defaultPaths: ["~/" + FillStorage.bridge + "/\(id).json"],
                readFields: [
                    "schemaVersion",
                    "agentId / displayName",
                    "updatedAt",
                    "sessions (phase / activity)",
                    "quotaWindows",
                    "dailyUsage",
                    "pricing"
                ],
                neverReadFields: [
                    "对话正文",
                    "prompt / response",
                    "工具输出",
                    "任何凭据 / 密钥"
                ]
            )
        }
    }
}

/// Field-level diagnostic produced by `BridgeValidator` or local source probes.
/// Strictly omits raw field values to guarantee zero secret or prompt leakage.
public struct BridgeValidationDiagnostic: Equatable, Hashable, Identifiable, Sendable {
    public enum Code: String, Codable, Equatable, Hashable, Sendable {
        case malformedJSON
        case fileTooLarge
        case unsupportedSchemaVersion
        case missingField
        case typeMismatch
        case invalidFormat
        case negativeValue
        case outOfRange
        case invalidTimestamp
        case duplicateID
        case agentIDMismatch
        case unreadableSource
    }

    public let fileName: String
    public let line: Int?
    public let fieldPath: String
    public let code: Code
    public let expected: String
    public let actualType: String

    public var id: String {
        "\(fileName)#\(line.map(String.init) ?? "-")#\(fieldPath)#\(code.rawValue)"
    }

    public init(
        fileName: String,
        line: Int? = nil,
        fieldPath: String,
        code: Code,
        expected: String,
        actualType: String
    ) {
        self.fileName = fileName
        self.line = line
        self.fieldPath = fieldPath
        self.code = code
        self.expected = expected
        self.actualType = actualType
    }

    public var shortSummary: String {
        let location = line.map { "\(fileName):\($0) · \(fieldPath)" } ?? "\(fileName) · \(fieldPath)"
        return "\(location)：期望 \(expected)，实际为 \(actualType) [\(code.rawValue)]"
    }
}

/// Pure, file-system-free validator for `~/.fill/agent-bridge/<agent-id>.json` files.
public enum BridgeValidator {
    /// Strict whitelist of top-level keys that `AgentBridgeReport` decodes.
    public static let allowedTopLevelKeys: Set<String> = [
        "schemaVersion", "agentId", "displayName", "updatedAt",
        "sessions", "quotaWindows", "dailyUsage", "pricing"
    ]

    public static func validate(
        _ data: Data,
        fileName: String,
        expectedAgentID: String? = nil,
        now: Date = Date()
    ) -> [BridgeValidationDiagnostic] {
        let safeFileName = (fileName as NSString).lastPathComponent

        if data.isEmpty {
            return [BridgeValidationDiagnostic(
                fileName: safeFileName,
                fieldPath: "$",
                code: .malformedJSON,
                expected: "非空 JSON 对象",
                actualType: "EmptyData"
            )]
        }

        if data.count > AgentBridgeReport.maximumFileBytes {
            return [BridgeValidationDiagnostic(
                fileName: safeFileName,
                fieldPath: "$",
                code: .fileTooLarge,
                expected: "<= \(AgentBridgeReport.maximumFileBytes) bytes",
                actualType: "OversizedFile"
            )]
        }

        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            return [BridgeValidationDiagnostic(
                fileName: safeFileName,
                fieldPath: "$",
                code: .malformedJSON,
                expected: "合法 JSON 对象",
                actualType: "InvalidJSON"
            )]
        }

        guard let root = parsed as? [String: Any] else {
            return [BridgeValidationDiagnostic(
                fileName: safeFileName,
                fieldPath: "$",
                code: .typeMismatch,
                expected: "JSON Object",
                actualType: actualTypeName(parsed)
            )]
        }

        // 1. Check schemaVersion first; refuse partial guesses when unsupported.
        guard let rawVersion = root["schemaVersion"] else {
            return [BridgeValidationDiagnostic(
                fileName: safeFileName,
                fieldPath: "schemaVersion",
                code: .missingField,
                expected: "Int == 1",
                actualType: "Missing"
            )]
        }
        guard let version = exactInt(rawVersion) else {
            return [BridgeValidationDiagnostic(
                fileName: safeFileName,
                fieldPath: "schemaVersion",
                code: .typeMismatch,
                expected: "Int == 1",
                actualType: actualTypeName(rawVersion)
            )]
        }
        guard version == 1 else {
            return [BridgeValidationDiagnostic(
                fileName: safeFileName,
                fieldPath: "schemaVersion",
                code: .unsupportedSchemaVersion,
                expected: "1",
                actualType: "UnsupportedVersion"
            )]
        }

        var diagnostics: [BridgeValidationDiagnostic] = []

        // 2. agentId
        if let rawAgentID = root["agentId"] {
            if let agentID = rawAgentID as? String {
                if !AgentBridgeReport.isAgentID(agentID) {
                    diagnostics.append(.init(
                        fileName: safeFileName,
                        fieldPath: "agentId",
                        code: .invalidFormat,
                        expected: "1..48 位小写字母/数字/连字符（首尾非连字符）",
                        actualType: "String"
                    ))
                } else if let expectedAgentID, agentID != expectedAgentID {
                    diagnostics.append(.init(
                        fileName: safeFileName,
                        fieldPath: "agentId",
                        code: .agentIDMismatch,
                        expected: "与文件名一致的 agentId",
                        actualType: "MismatchedString"
                    ))
                }
            } else {
                diagnostics.append(.init(
                    fileName: safeFileName,
                    fieldPath: "agentId",
                    code: .typeMismatch,
                    expected: "String",
                    actualType: actualTypeName(rawAgentID)
                ))
            }
        } else {
            diagnostics.append(.init(
                fileName: safeFileName,
                fieldPath: "agentId",
                code: .missingField,
                expected: "String",
                actualType: "Missing"
            ))
        }

        // 3. displayName
        if let rawName = root["displayName"] {
            if let name = rawName as? String {
                if !isShortText(name, maximum: 40) {
                    diagnostics.append(.init(
                        fileName: safeFileName,
                        fieldPath: "displayName",
                        code: .invalidFormat,
                        expected: "1..40 字单行文本（无首尾空白与控制字符）",
                        actualType: "String"
                    ))
                }
            } else {
                diagnostics.append(.init(
                    fileName: safeFileName,
                    fieldPath: "displayName",
                    code: .typeMismatch,
                    expected: "String",
                    actualType: actualTypeName(rawName)
                ))
            }
        } else {
            diagnostics.append(.init(
                fileName: safeFileName,
                fieldPath: "displayName",
                code: .missingField,
                expected: "String",
                actualType: "Missing"
            ))
        }

        // 4. updatedAt
        var reportUpdatedAt: Date?
        if let rawUpdated = root["updatedAt"] {
            if let ts = rawUpdated as? String {
                if let parsedDate = parseISO8601(ts) {
                    reportUpdatedAt = parsedDate
                    if parsedDate > now.addingTimeInterval(30) {
                        diagnostics.append(.init(
                            fileName: safeFileName,
                            fieldPath: "updatedAt",
                            code: .invalidTimestamp,
                            expected: "<= 当前时间 + 30s",
                            actualType: "FutureTimestamp"
                        ))
                    }
                } else {
                    diagnostics.append(.init(
                        fileName: safeFileName,
                        fieldPath: "updatedAt",
                        code: .invalidTimestamp,
                        expected: "ISO 8601 时间戳",
                        actualType: "String"
                    ))
                }
            } else {
                diagnostics.append(.init(
                    fileName: safeFileName,
                    fieldPath: "updatedAt",
                    code: .typeMismatch,
                    expected: "ISO 8601 String",
                    actualType: actualTypeName(rawUpdated)
                ))
            }
        } else {
            diagnostics.append(.init(
                fileName: safeFileName,
                fieldPath: "updatedAt",
                code: .missingField,
                expected: "ISO 8601 String",
                actualType: "Missing"
            ))
        }

        // 5. sessions (optional)
        if let rawSessions = root["sessions"], !(rawSessions is NSNull) {
            if let list = rawSessions as? [Any] {
                if list.count > 32 {
                    diagnostics.append(.init(
                        fileName: safeFileName,
                        fieldPath: "sessions",
                        code: .outOfRange,
                        expected: "Array count <= 32",
                        actualType: "Array"
                    ))
                }
                var seenIDs: Set<String> = []
                for (idx, item) in list.enumerated() {
                    let prefix = "sessions[\(idx)]"
                    guard let obj = item as? [String: Any] else {
                        diagnostics.append(.init(
                            fileName: safeFileName,
                            fieldPath: prefix,
                            code: .typeMismatch,
                            expected: "Object",
                            actualType: actualTypeName(item)
                        ))
                        continue
                    }
                    validateSession(obj, prefix: prefix, fileName: safeFileName, reportTime: reportUpdatedAt, seenIDs: &seenIDs, into: &diagnostics)
                }
            } else {
                diagnostics.append(.init(
                    fileName: safeFileName,
                    fieldPath: "sessions",
                    code: .typeMismatch,
                    expected: "Array",
                    actualType: actualTypeName(rawSessions)
                ))
            }
        }

        // 6. quotaWindows (optional)
        if let rawQuotas = root["quotaWindows"], !(rawQuotas is NSNull) {
            if let list = rawQuotas as? [Any] {
                if list.count > 16 {
                    diagnostics.append(.init(
                        fileName: safeFileName,
                        fieldPath: "quotaWindows",
                        code: .outOfRange,
                        expected: "Array count <= 16",
                        actualType: "Array"
                    ))
                }
                var seenIDs: Set<String> = []
                for (idx, item) in list.enumerated() {
                    let prefix = "quotaWindows[\(idx)]"
                    guard let obj = item as? [String: Any] else {
                        diagnostics.append(.init(
                            fileName: safeFileName,
                            fieldPath: prefix,
                            code: .typeMismatch,
                            expected: "Object",
                            actualType: actualTypeName(item)
                        ))
                        continue
                    }
                    validateQuotaWindow(obj, prefix: prefix, fileName: safeFileName, reportTime: reportUpdatedAt, seenIDs: &seenIDs, into: &diagnostics)
                }
            } else {
                diagnostics.append(.init(
                    fileName: safeFileName,
                    fieldPath: "quotaWindows",
                    code: .typeMismatch,
                    expected: "Array",
                    actualType: actualTypeName(rawQuotas)
                ))
            }
        }

        // 7. dailyUsage (optional)
        if let rawDaily = root["dailyUsage"], !(rawDaily is NSNull) {
            if let list = rawDaily as? [Any] {
                if list.count > 90 {
                    diagnostics.append(.init(
                        fileName: safeFileName,
                        fieldPath: "dailyUsage",
                        code: .outOfRange,
                        expected: "Array count <= 90",
                        actualType: "Array"
                    ))
                }
                var seenDates: Set<String> = []
                for (idx, item) in list.enumerated() {
                    let prefix = "dailyUsage[\(idx)]"
                    guard let obj = item as? [String: Any] else {
                        diagnostics.append(.init(
                            fileName: safeFileName,
                            fieldPath: prefix,
                            code: .typeMismatch,
                            expected: "Object",
                            actualType: actualTypeName(item)
                        ))
                        continue
                    }
                    validateDailyUsage(obj, prefix: prefix, fileName: safeFileName, seenDates: &seenDates, into: &diagnostics)
                }
            } else {
                diagnostics.append(.init(
                    fileName: safeFileName,
                    fieldPath: "dailyUsage",
                    code: .typeMismatch,
                    expected: "Array",
                    actualType: actualTypeName(rawDaily)
                ))
            }
        }

        // 8. pricing (optional)
        if let rawPricing = root["pricing"], !(rawPricing is NSNull) {
            if let obj = rawPricing as? [String: Any] {
                validatePricing(obj, fileName: safeFileName, into: &diagnostics)
            } else {
                diagnostics.append(.init(
                    fileName: safeFileName,
                    fieldPath: "pricing",
                    code: .typeMismatch,
                    expected: "Object",
                    actualType: actualTypeName(rawPricing)
                ))
            }
        }

        return diagnostics
    }

    // MARK: - Section Validators

    private static func validateSession(
        _ obj: [String: Any],
        prefix: String,
        fileName: String,
        reportTime: Date?,
        seenIDs: inout Set<String>,
        into diagnostics: inout [BridgeValidationDiagnostic]
    ) {
        if let rawID = obj["id"] {
            if let id = rawID as? String {
                if !isRecordID(id) {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).id", code: .invalidFormat, expected: "1..96 位字母/数字/._-", actualType: "String"))
                } else if !seenIDs.insert(id).inserted {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).id", code: .duplicateID, expected: "唯一会话 id", actualType: "DuplicateString"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).id", code: .typeMismatch, expected: "String", actualType: actualTypeName(rawID)))
            }
        } else {
            diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).id", code: .missingField, expected: "String", actualType: "Missing"))
        }

        if let rawPhase = obj["phase"] {
            if let phase = rawPhase as? String {
                if CodexTaskPhase(rawValue: phase) == nil {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).phase", code: .invalidFormat, expected: "合法 CodexTaskPhase 枚举值", actualType: "String"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).phase", code: .typeMismatch, expected: "String", actualType: actualTypeName(rawPhase)))
            }
        } else {
            diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).phase", code: .missingField, expected: "String", actualType: "Missing"))
        }

        var sessionUpdated: Date?
        if let rawUpdated = obj["updatedAt"] {
            if let ts = rawUpdated as? String, let parsed = parseISO8601(ts) {
                sessionUpdated = parsed
                if let reportTime, parsed > reportTime {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).updatedAt", code: .invalidTimestamp, expected: "<= 顶层 updatedAt", actualType: "TimestampAfterReport"))
                }
            } else if rawUpdated is String {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).updatedAt", code: .invalidTimestamp, expected: "ISO 8601 时间戳", actualType: "String"))
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).updatedAt", code: .typeMismatch, expected: "ISO 8601 String", actualType: actualTypeName(rawUpdated)))
            }
        } else {
            diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).updatedAt", code: .missingField, expected: "ISO 8601 String", actualType: "Missing"))
        }

        if let rawStarted = obj["startedAt"], !(rawStarted is NSNull) {
            if let ts = rawStarted as? String, let parsed = parseISO8601(ts) {
                if let sessionUpdated, parsed > sessionUpdated {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).startedAt", code: .invalidTimestamp, expected: "<= updatedAt", actualType: "TimestampAfterUpdatedAt"))
                }
            } else if rawStarted is String {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).startedAt", code: .invalidTimestamp, expected: "ISO 8601 时间戳", actualType: "String"))
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).startedAt", code: .typeMismatch, expected: "ISO 8601 String", actualType: actualTypeName(rawStarted)))
            }
        }

        if let rawActivity = obj["activity"], !(rawActivity is NSNull) {
            if let act = rawActivity as? String {
                if CodexActivity.Kind(rawValue: act) == nil {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).activity", code: .invalidFormat, expected: "合法 CodexActivity.Kind 枚举值", actualType: "String"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).activity", code: .typeMismatch, expected: "String", actualType: actualTypeName(rawActivity)))
            }
        }
    }

    private static func validateQuotaWindow(
        _ obj: [String: Any],
        prefix: String,
        fileName: String,
        reportTime: Date?,
        seenIDs: inout Set<String>,
        into diagnostics: inout [BridgeValidationDiagnostic]
    ) {
        if let rawID = obj["id"] {
            if let id = rawID as? String {
                if !isRecordID(id) {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).id", code: .invalidFormat, expected: "1..96 位字母/数字/._-", actualType: "String"))
                } else if !seenIDs.insert(id).inserted {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).id", code: .duplicateID, expected: "唯一窗口 id", actualType: "DuplicateString"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).id", code: .typeMismatch, expected: "String", actualType: actualTypeName(rawID)))
            }
        } else {
            diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).id", code: .missingField, expected: "String", actualType: "Missing"))
        }

        if let rawLabel = obj["label"] {
            if let label = rawLabel as? String {
                if !isShortText(label, maximum: 48) {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).label", code: .invalidFormat, expected: "1..48 字单行文本", actualType: "String"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).label", code: .typeMismatch, expected: "String", actualType: actualTypeName(rawLabel)))
            }
        } else {
            diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).label", code: .missingField, expected: "String", actualType: "Missing"))
        }

        if let rawObs = obj["observedAt"] {
            if let ts = rawObs as? String, let parsed = parseISO8601(ts) {
                if let reportTime, parsed > reportTime {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).observedAt", code: .invalidTimestamp, expected: "<= 顶层 updatedAt", actualType: "TimestampAfterReport"))
                }
            } else if rawObs is String {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).observedAt", code: .invalidTimestamp, expected: "ISO 8601 时间戳", actualType: "String"))
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).observedAt", code: .typeMismatch, expected: "ISO 8601 String", actualType: actualTypeName(rawObs)))
            }
        } else {
            diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).observedAt", code: .missingField, expected: "ISO 8601 String", actualType: "Missing"))
        }

        let hasPercent = obj["remainingPercent"] != nil && !(obj["remainingPercent"] is NSNull)
        let hasRemaining = obj["remaining"] != nil && !(obj["remaining"] is NSNull)
        if !hasPercent && !hasRemaining {
            diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).remainingPercent", code: .missingField, expected: "remainingPercent 或 remaining 至少填一项", actualType: "Missing"))
        }
        if let rawPct = obj["remainingPercent"], !(rawPct is NSNull) {
            if let num = exactDouble(rawPct) {
                if num < 0 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).remainingPercent", code: .negativeValue, expected: "Number in 0...100", actualType: "NegativeNumber"))
                } else if num > 100 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).remainingPercent", code: .outOfRange, expected: "Number in 0...100", actualType: "OutOfRangeNumber"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).remainingPercent", code: .typeMismatch, expected: "Number in 0...100", actualType: actualTypeName(rawPct)))
            }
        }
        var parsedRemaining: Double?
        if let rawRem = obj["remaining"], !(rawRem is NSNull) {
            if let num = exactDouble(rawRem) {
                parsedRemaining = num
                if num < 0 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).remaining", code: .negativeValue, expected: "Number >= 0", actualType: "NegativeNumber"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).remaining", code: .typeMismatch, expected: "Number >= 0", actualType: actualTypeName(rawRem)))
            }
            if let rawUnit = obj["unit"], !(rawUnit is NSNull) {
                if let u = rawUnit as? String, !isShortText(u, maximum: 20) {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).unit", code: .invalidFormat, expected: "1..20 字单行单位", actualType: "String"))
                } else if !(rawUnit is String) {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).unit", code: .typeMismatch, expected: "String", actualType: actualTypeName(rawUnit)))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).unit", code: .missingField, expected: "填写 remaining 时必须提供 unit", actualType: "Missing"))
            }
        }
        if let rawLimit = obj["limit"], !(rawLimit is NSNull) {
            if let limit = exactDouble(rawLimit) {
                if limit <= 0 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).limit", code: .outOfRange, expected: "Number > 0", actualType: limit < 0 ? "NegativeNumber" : "Zero"))
                } else if let parsedRemaining, parsedRemaining > limit {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).remaining", code: .outOfRange, expected: "<= limit", actualType: "OutOfRangeNumber"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).limit", code: .typeMismatch, expected: "Number > 0", actualType: actualTypeName(rawLimit)))
            }
        }
    }

    private static func validateDailyUsage(
        _ obj: [String: Any],
        prefix: String,
        fileName: String,
        seenDates: inout Set<String>,
        into diagnostics: inout [BridgeValidationDiagnostic]
    ) {
        if let rawDate = obj["date"] {
            if let day = rawDate as? String {
                if !isValidDayKey(day) {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).date", code: .invalidTimestamp, expected: "YYYY-MM-DD 合法日期", actualType: "String"))
                } else if !seenDates.insert(day).inserted {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).date", code: .duplicateID, expected: "每日仅一条记录", actualType: "DuplicateString"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).date", code: .typeMismatch, expected: "YYYY-MM-DD String", actualType: actualTypeName(rawDate)))
            }
        } else {
            diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).date", code: .missingField, expected: "YYYY-MM-DD String", actualType: "Missing"))
        }

        let metricKeys = ["totalTokens", "requests", "costUSD", "cost"]
        let hasAnyMetric = metricKeys.contains { key in
            obj[key] != nil && !(obj[key] is NSNull)
        }
        if !hasAnyMetric {
            diagnostics.append(.init(
                fileName: fileName,
                fieldPath: prefix,
                code: .missingField,
                expected: "totalTokens / requests / costUSD / cost 至少填一项",
                actualType: "EmptyObject"
            ))
        }

        for intKey in ["totalTokens", "requests", "inputTokens", "cachedTokens", "outputTokens"] {
            guard let raw = obj[intKey], !(raw is NSNull) else { continue }
            if let num = exactInt64(raw) {
                if num < 0 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).\(intKey)", code: .negativeValue, expected: "Int >= 0", actualType: "NegativeInt"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).\(intKey)", code: .typeMismatch, expected: "Int >= 0", actualType: actualTypeName(raw)))
            }
        }

        if let rawCostUSD = obj["costUSD"], !(rawCostUSD is NSNull) {
            if let num = exactDouble(rawCostUSD) {
                if num < 0 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).costUSD", code: .negativeValue, expected: "Number in 0...1,000,000", actualType: "NegativeNumber"))
                } else if num > 1_000_000 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).costUSD", code: .outOfRange, expected: "Number in 0...1,000,000", actualType: "OutOfRangeNumber"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).costUSD", code: .typeMismatch, expected: "Number", actualType: actualTypeName(rawCostUSD)))
            }
        }

        if let rawCost = obj["cost"], !(rawCost is NSNull) {
            if let num = exactDouble(rawCost) {
                if num < 0 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).cost", code: .negativeValue, expected: "Number in 0...100,000,000", actualType: "NegativeNumber"))
                } else if num > 100_000_000 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).cost", code: .outOfRange, expected: "Number in 0...100,000,000", actualType: "OutOfRangeNumber"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).cost", code: .typeMismatch, expected: "Number", actualType: actualTypeName(rawCost)))
            }
        }

        if let rawModel = obj["model"], !(rawModel is NSNull) {
            if let model = rawModel as? String {
                if !isShortText(model, maximum: 80) {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).model", code: .invalidFormat, expected: "1..80 字单行模型名", actualType: "String"))
                }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "\(prefix).model", code: .typeMismatch, expected: "String", actualType: actualTypeName(rawModel)))
            }
        }
    }

    private static func validatePricing(
        _ obj: [String: Any],
        fileName: String,
        into diagnostics: inout [BridgeValidationDiagnostic]
    ) {
        var inputVal: Double?
        var outputVal: Double?
        var cachedVal: Double?

        for key in ["inputPerMillion", "outputPerMillion"] {
            guard let raw = obj[key], !(raw is NSNull) else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "pricing.\(key)", code: .missingField, expected: "Number in 0...100,000", actualType: "Missing"))
                continue
            }
            if let num = exactDouble(raw) {
                if num < 0 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "pricing.\(key)", code: .negativeValue, expected: "Number >= 0", actualType: "NegativeNumber"))
                } else if num > 100_000 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "pricing.\(key)", code: .outOfRange, expected: "Number <= 100,000", actualType: "OutOfRangeNumber"))
                }
                if key == "inputPerMillion" { inputVal = num } else { outputVal = num }
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "pricing.\(key)", code: .typeMismatch, expected: "Number", actualType: actualTypeName(raw)))
            }
        }

        if let rawCached = obj["cachedInputPerMillion"], !(rawCached is NSNull) {
            if let num = exactDouble(rawCached) {
                if num < 0 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "pricing.cachedInputPerMillion", code: .negativeValue, expected: "Number >= 0", actualType: "NegativeNumber"))
                } else if num > 100_000 {
                    diagnostics.append(.init(fileName: fileName, fieldPath: "pricing.cachedInputPerMillion", code: .outOfRange, expected: "Number <= 100,000", actualType: "OutOfRangeNumber"))
                }
                cachedVal = num
            } else {
                diagnostics.append(.init(fileName: fileName, fieldPath: "pricing.cachedInputPerMillion", code: .typeMismatch, expected: "Number", actualType: actualTypeName(rawCached)))
            }
        }

        if let inputVal, let outputVal, inputVal <= 0, outputVal <= 0, (cachedVal ?? 0) <= 0 {
            diagnostics.append(.init(fileName: fileName, fieldPath: "pricing", code: .outOfRange, expected: "至少一项单价 > 0", actualType: "AllZero"))
        }
    }

    // MARK: - Helpers (Type-Only, Zero Value Leakage)

    static func actualTypeName(_ value: Any) -> String {
        if value is NSNull { return "Null" }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() { return "Bool" }
            let d = num.doubleValue
            if d.rounded() == d && abs(d) <= Double(Int64.max) { return "Int" }
            return "Number"
        }
        if value is String { return "String" }
        if value is [Any] { return "Array" }
        if value is [String: Any] { return "Object" }
        return "Unknown"
    }

    private static func exactInt(_ value: Any) -> Int? {
        guard let num = value as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        let d = num.doubleValue
        guard d.isFinite, d.rounded() == d, d >= Double(Int.min), d <= Double(Int.max) else { return nil }
        return Int(d)
    }

    private static func exactInt64(_ value: Any) -> Int64? {
        guard let num = value as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        let d = num.doubleValue
        guard d.isFinite, d.rounded() == d else { return nil }
        return num.int64Value
    }

    private static func exactDouble(_ value: Any) -> Double? {
        guard let num = value as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        let d = num.doubleValue
        return d.isFinite ? d : nil
    }

    private static func parseISO8601(_ string: String) -> Date? {
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(string) {
            return date
        }
        return try? Date.ISO8601FormatStyle().parse(string)
    }

    private static func isValidDayKey(_ date: String) -> Bool {
        guard date.count == 10 else { return false }
        let format = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day().dateSeparator(.dash)
        guard let parsed = try? format.parse(date) else { return false }
        return format.format(parsed) == date
    }

    private static func isRecordID(_ id: String) -> Bool {
        (1...96).contains(id.utf8.count) &&
            id.utf8.allSatisfy { b in
                (97...122).contains(b) || (65...90).contains(b) || (48...57).contains(b) || [45, 46, 95].contains(b)
            }
    }

    private static func isShortText(_ value: String, maximum: Int) -> Bool {
        (1...maximum).contains(value.count) &&
            value == value.trimmingCharacters(in: .whitespacesAndNewlines) &&
            value.rangeOfCharacter(from: .controlCharacters) == nil &&
            value.rangeOfCharacter(from: .newlines) == nil
    }
}

/// Raw probe collected by `Services/` and passed into pure `AgentDataAuditor`.
public struct AgentSourceProbe: Equatable, Sendable {
    public let id: AgentSourceAuditID
    public let displayName: String
    public let status: AgentSourceAuditStatus
    public let resolvedPaths: [String]
    public let lastModified: Date?
    public let recordCount: Int
    public let issueSummary: String?
    public let diagnostics: [BridgeValidationDiagnostic]

    public init(
        id: AgentSourceAuditID,
        displayName: String,
        status: AgentSourceAuditStatus,
        resolvedPaths: [String],
        lastModified: Date? = nil,
        recordCount: Int = 0,
        issueSummary: String? = nil,
        diagnostics: [BridgeValidationDiagnostic] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.status = status
        self.resolvedPaths = resolvedPaths
        self.lastModified = lastModified
        self.recordCount = recordCount
        self.issueSummary = issueSummary
        self.diagnostics = diagnostics
    }
}

/// User-facing transparency audit entry for one source.
public struct AgentSourceAudit: Identifiable, Equatable, Sendable {
    public let id: AgentSourceAuditID
    public let displayName: String
    public let status: AgentSourceAuditStatus
    public let isEnabled: Bool
    public let resolvedPaths: [String]
    public let readFields: [String]
    public let neverReadFields: [String]
    public let helperDisclosure: String?
    public let lastModified: Date?
    public let recordCount: Int
    public let issueSummary: String?
    public let diagnostics: [BridgeValidationDiagnostic]

    public init(
        id: AgentSourceAuditID,
        displayName: String,
        status: AgentSourceAuditStatus,
        isEnabled: Bool,
        resolvedPaths: [String],
        readFields: [String],
        neverReadFields: [String],
        helperDisclosure: String? = nil,
        lastModified: Date?,
        recordCount: Int,
        issueSummary: String?,
        diagnostics: [BridgeValidationDiagnostic]
    ) {
        self.id = id
        self.displayName = displayName
        self.status = status
        self.isEnabled = isEnabled
        self.resolvedPaths = resolvedPaths
        self.readFields = readFields
        self.neverReadFields = neverReadFields
        self.helperDisclosure = helperDisclosure
        self.lastModified = lastModified
        self.recordCount = recordCount
        self.issueSummary = issueSummary
        self.diagnostics = diagnostics
    }
}

/// Snapshot of all local and bridge data sources for the transparency & health panel.
public struct AgentDataAuditReport: Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let generatedAt: Date
    public let sources: [AgentSourceAudit]

    public var hasIssues: Bool {
        sources.contains { $0.isEnabled && $0.status == .parseError }
    }

    public var activeNormalCount: Int {
        sources.filter { $0.isEnabled && $0.status == .normal }.count
    }

    public var issueCount: Int {
        sources.filter { $0.isEnabled && $0.status == .parseError }.count
    }

    public var builtInSources: [AgentSourceAudit] {
        sources.filter { $0.id.isBuiltIn }
    }

    public var thirdPartySources: [AgentSourceAudit] {
        sources.filter { !$0.id.isBuiltIn }
    }

    public init(generatedAt: Date, sources: [AgentSourceAudit]) {
        self.generatedAt = generatedAt
        self.sources = sources
    }
}

/// Pure builder combining service-layer probes with user source toggles and single-source read contracts.
public enum AgentDataAuditor {
    public static func makeReport(
        probes: [AgentSourceProbe],
        disabled: Set<AgentSourceAuditID>,
        helperContext: AccountHelperAuditContext = .disabled,
        now: Date = Date()
    ) -> AgentDataAuditReport {
        let audited = probes.map { probe -> AgentSourceAudit in
            let enabled = !disabled.contains(probe.id)
            let contract = AgentSourceReadContract.contract(for: probe.id, helperContext: helperContext)
            let safePaths = (probe.resolvedPaths.isEmpty ? contract.defaultPaths : probe.resolvedPaths)
                .map(DiagnosticRedactor.redactPath)
            return AgentSourceAudit(
                id: probe.id,
                displayName: probe.displayName,
                status: probe.status,
                isEnabled: enabled,
                resolvedPaths: safePaths,
                readFields: contract.readFields,
                neverReadFields: contract.neverReadFields,
                helperDisclosure: contract.helperDisclosure,
                lastModified: enabled ? probe.lastModified : nil,
                recordCount: enabled ? max(0, probe.recordCount) : 0,
                issueSummary: enabled ? probe.issueSummary.map(DiagnosticRedactor.redactFreeText) : nil,
                diagnostics: enabled ? probe.diagnostics : []
            )
        }
        return AgentDataAuditReport(generatedAt: now, sources: audited)
    }
}

/// Produces privacy-safe, copyable plain-text diagnostics with home paths and emails stripped.
public enum DiagnosticRedactor {
    public static let maxDiagnosticsInReport = 50

    public static func redactPath(_ raw: String) -> String {
        var result = raw
        // Replace /private/Users/<name> or /Users/<name> with ~
        if let regex = try? NSRegularExpression(pattern: #"(?:/private)?/Users/[^/\s"']+"#) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "~")
        }
        return redactEmails(result)
    }

    public static func redactFreeText(_ raw: String) -> String {
        redactPath(raw)
    }

    public static func redactEmails(_ raw: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#) else {
            return raw
        }
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        return regex.stringByReplacingMatches(in: raw, options: [], range: range, withTemplate: "<redacted-email>")
    }

    public static func plainText(_ report: AgentDataAuditReport, appVersion: String = "") -> String {
        let iso = Date.ISO8601FormatStyle().format(report.generatedAt)
        var lines: [String] = []
        lines.append("Fill 数据透明度与体检诊断（已脱敏）")
        if !appVersion.isEmpty {
            lines.append("版本：\(appVersion)")
        }
        lines.append("生成时间：\(iso)")
        lines.append("汇总：正常 \(report.activeNormalCount) · 异常 \(report.issueCount) · 共 \(report.sources.count) 个数据源")
        lines.append("")

        var allDiagnostics: [(source: String, diag: BridgeValidationDiagnostic)] = []
        for source in report.sources {
            let stateLabel: String
            if !source.isEnabled {
                stateLabel = "已停用（不读取）"
            } else {
                switch source.status {
                case .normal: stateLabel = "正常"
                case .notInstalled: stateLabel = "未检测到"
                case .parseError: stateLabel = "解析异常"
                }
            }
            let pathText = source.resolvedPaths.map(redactPath).joined(separator: ", ")
            lines.append("- \(source.displayName) [\(source.id.rawKey)]：\(stateLabel) | 记录数 \(source.recordCount) | 路径：\(pathText)")
            if let issue = source.issueSummary, !issue.isEmpty {
                lines.append("  异常摘要：\(redactFreeText(issue))")
            }
            for diag in source.diagnostics {
                allDiagnostics.append((source.displayName, diag))
            }
        }

        if !allDiagnostics.isEmpty {
            lines.append("")
            lines.append("字段级校验诊断（不含任何字段原始值）：")
            let shown = allDiagnostics.prefix(maxDiagnosticsInReport)
            for item in shown {
                lines.append("  * [\(item.source)] \(redactFreeText(item.diag.shortSummary))")
            }
            if allDiagnostics.count > maxDiagnosticsInReport {
                lines.append("  … 另有 \(allDiagnostics.count - maxDiagnosticsInReport) 条诊断已省略")
            }
        }
        return lines.joined(separator: "\n")
    }
}
