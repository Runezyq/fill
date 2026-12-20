#if os(macOS)
import AppKit
import Foundation
import Observation
import TokenfieldCore

/// Coordinates read-only health checks, field-level `agent-bridge` JSON validation,
/// and human-controlled transparency reporting across all local & third-party Agent sources.
@MainActor
@Observable
final class DataTransparencyAuditStore {
    private static let seenSchemaVersionKey = "audit.transparency.seen-schema-version.v1"

    private let defaults: UserDefaults
    private(set) var report: AgentDataAuditReport?
    private(set) var isScanning = false
    private(set) var seenSchemaVersion: Int
    @ObservationIgnored private var hasRunInitialAudit = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.seenSchemaVersion = defaults.integer(forKey: Self.seenSchemaVersionKey)
    }

    var shouldShowOverviewBanner: Bool {
        guard let report else { return false }
        if report.hasIssues { return true }
        return seenSchemaVersion < AgentDataAuditReport.currentSchemaVersion
    }

    var issueCount: Int {
        report?.issueCount ?? 0
    }

    var hasIssues: Bool {
        report?.hasIssues ?? false
    }

    func markIntroBannerSeen() {
        seenSchemaVersion = AgentDataAuditReport.currentSchemaVersion
        defaults.set(seenSchemaVersion, forKey: Self.seenSchemaVersionKey)
    }

    func runInitialAuditIfNeeded(
        codex: CodexMonitorStore,
        antigravity: AntigravityMonitorStore,
        claudeCode: ClaudeCodeMonitorStore,
        geminiCLI: GeminiCLIMonitorStore,
        cursor: CursorMonitorStore,
        agentBridge: AgentBridgeMonitorStore,
        visibility: AgentVisibilityPreferences,
        helperContext: AccountHelperAuditContext = .disabled
    ) async {
        guard !hasRunInitialAudit else { return }
        hasRunInitialAudit = true
        await runAudit(
            codex: codex,
            antigravity: antigravity,
            claudeCode: claudeCode,
            geminiCLI: geminiCLI,
            cursor: cursor,
            agentBridge: agentBridge,
            visibility: visibility,
            helperContext: helperContext
        )
    }

    func runAudit(
        codex: CodexMonitorStore,
        antigravity: AntigravityMonitorStore,
        claudeCode: ClaudeCodeMonitorStore,
        geminiCLI: GeminiCLIMonitorStore,
        cursor: CursorMonitorStore,
        agentBridge: AgentBridgeMonitorStore,
        visibility: AgentVisibilityPreferences,
        helperContext: AccountHelperAuditContext = .disabled
    ) async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        // Snapshot main-actor store state before hopping off the main thread for bridge file inspection.
        struct MonitorCapture: Sendable {
            let id: AgentSourceAuditID
            let displayName: String
            let enabled: Bool
            let directoryPath: String?
            let issue: String?
            let hasHealthyLog: Bool
            let recordCount: Int
            let lastModified: Date?
        }

        let builtInCaptures: [MonitorCapture] = [
            MonitorCapture(
                id: .codex,
                displayName: visibility.displayName(for: .codex),
                enabled: visibility.isEnabled(.codex),
                directoryPath: codex.directory?.path,
                issue: codex.issue,
                hasHealthyLog: codex.hasHealthyLog,
                recordCount: codex.snapshot?.sessions.count ?? 0,
                lastModified: codex.snapshot?.scannedAt
            ),
            MonitorCapture(
                id: .antigravity,
                displayName: visibility.displayName(for: .antigravity),
                enabled: visibility.isEnabled(.antigravity),
                directoryPath: antigravity.directory?.path,
                issue: antigravity.issue,
                hasHealthyLog: antigravity.hasHealthyLog || antigravity.snapshot?.accountQuota != nil || antigravity.snapshot?.quotaBridge?.hasAnyUsage == true,
                recordCount: (antigravity.snapshot?.sessions.count ?? 0) + (antigravity.snapshot?.dailyTokenUsage.count ?? 0),
                lastModified: antigravity.snapshot?.accountQuota?.updatedAt ?? antigravity.snapshot?.scannedAt
            ),
            MonitorCapture(
                id: .claudeCode,
                displayName: visibility.displayName(for: .claudeCode),
                enabled: visibility.isEnabled(.claudeCode),
                directoryPath: claudeCode.directory?.path,
                issue: claudeCode.issue,
                hasHealthyLog: claudeCode.hasHealthyLog,
                recordCount: (claudeCode.snapshot?.sessions.count ?? 0) + (claudeCode.snapshot?.dailyTokenUsage.count ?? 0),
                lastModified: claudeCode.snapshot?.scannedAt
            ),
            MonitorCapture(
                id: .geminiCLI,
                displayName: visibility.displayName(for: .geminiCLI),
                enabled: visibility.isEnabled(.geminiCLI),
                directoryPath: geminiCLI.directory?.path,
                issue: geminiCLI.issue,
                hasHealthyLog: geminiCLI.hasHealthyLog,
                recordCount: (geminiCLI.snapshot?.sessions.count ?? 0) + (geminiCLI.snapshot?.dailyTokenUsage.count ?? 0),
                lastModified: geminiCLI.snapshot?.lastUpdatedAt
            ),
            MonitorCapture(
                id: .cursor,
                displayName: visibility.displayName(for: .cursor),
                enabled: visibility.isEnabled(.cursor),
                directoryPath: cursor.directory?.path,
                issue: cursor.issue,
                hasHealthyLog: cursor.hasHealthyLog,
                recordCount: cursor.snapshot?.sessions.count ?? 0,
                lastModified: cursor.snapshot?.lastUpdatedAt
            )
        ]

        // Local native third-party agents (e.g., DeepSeek Harness)
        var localCaptures: [MonitorCapture] = []
        for kind in LocalAgentKind.allCases {
            let dir = agentBridge.directory(for: kind)
            let issue = agentBridge.issue(for: kind)
            let live = agentBridge.report(for: kind.id)
            // Always surface DeepSeek Harness or any installed/connected local agent.
            guard kind == .deepSeekHarness || dir != nil || issue != nil || live != nil else { continue }
            let source = kind.source
            localCaptures.append(MonitorCapture(
                id: .localAgent(kind.id),
                displayName: visibility.displayName(for: source),
                enabled: visibility.isEnabled(source),
                directoryPath: dir?.path,
                issue: issue,
                hasHealthyLog: dir != nil && issue == nil,
                recordCount: (live?.sessions.count ?? 0) + (live?.dailyUsage.count ?? 0),
                lastModified: live?.updatedAt
            ))
        }

        let bridgeDirURL = agentBridge.bridgeDirectory ?? CodexMonitorStore.userHomeDirectory()?
            .appendingPathComponent(AgentBridgeMonitorStore.defaultBridgeRelativePath, isDirectory: true)
        let bridgeIssue = agentBridge.bridgeIssue
        let liveBridgeNames: [String: String] = Dictionary(
            uniqueKeysWithValues: agentBridge.discoveredAgents.map { ($0.id, visibility.displayName(for: $0.source)) }
        )
        let disabledBridgeIDs: Set<String> = Set(
            agentBridge.discoveredAgents
                .filter { !visibility.isEnabled($0.source) }
                .map(\.id)
        )

        let builtReport = await Task.detached(priority: .utility) { () -> AgentDataAuditReport in
            let now = Date()
            var probes: [AgentSourceProbe] = []
            var disabled: Set<AgentSourceAuditID> = []

            for capture in builtInCaptures + localCaptures {
                if !capture.enabled {
                    disabled.insert(capture.id)
                }
                let status: AgentSourceAuditStatus
                if let issue = capture.issue, !issue.isEmpty {
                    status = .parseError
                } else if capture.hasHealthyLog || capture.directoryPath != nil {
                    status = .normal
                } else {
                    status = .notInstalled
                }
                let paths = capture.directoryPath.map { [$0] } ?? []
                probes.append(AgentSourceProbe(
                    id: capture.id,
                    displayName: capture.displayName,
                    status: status,
                    resolvedPaths: paths,
                    lastModified: capture.lastModified,
                    recordCount: capture.recordCount,
                    issueSummary: capture.issue,
                    diagnostics: []
                ))
            }

            // Probe all JSON files in ~/.tokenfield/agent-bridge/ strictly read-only.
            if let dirURL = bridgeDirURL {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue {
                    do {
                        let files = try FileManager.default.contentsOfDirectory(
                            at: dirURL,
                            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey],
                            options: [.skipsHiddenFiles]
                        )
                        .filter { $0.pathExtension.lowercased() == "json" }
                        .sorted { $0.lastPathComponent < $1.lastPathComponent }

                        for fileURL in files {
                            let agentID = fileURL.deletingPathExtension().lastPathComponent
                            let auditID = AgentSourceAuditID.bridge(agentID)
                            let displayName = liveBridgeNames[agentID] ?? agentID
                            if disabledBridgeIDs.contains(agentID) {
                                disabled.insert(auditID)
                                probes.append(AgentSourceProbe(
                                    id: auditID,
                                    displayName: displayName,
                                    status: .normal,
                                    resolvedPaths: [fileURL.path],
                                    lastModified: nil,
                                    recordCount: 0,
                                    issueSummary: nil,
                                    diagnostics: []
                                ))
                                continue
                            }

                            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
                            if values?.isSymbolicLink == true {
                                let diag = BridgeValidationDiagnostic(
                                    fileName: fileURL.lastPathComponent,
                                    fieldPath: "$",
                                    code: .unreadableSource,
                                    expected: "常规 JSON 文件（不跟随符号链接）",
                                    actualType: "SymbolicLink"
                                )
                                probes.append(AgentSourceProbe(
                                    id: auditID,
                                    displayName: displayName,
                                    status: .parseError,
                                    resolvedPaths: [fileURL.path],
                                    lastModified: values?.contentModificationDate,
                                    recordCount: 0,
                                    issueSummary: "拒绝读取符号链接文件",
                                    diagnostics: [diag]
                                ))
                                continue
                            }

                            do {
                                let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
                                let diagnostics = BridgeValidator.validate(
                                    data,
                                    fileName: fileURL.lastPathComponent,
                                    expectedAgentID: agentID,
                                    now: now
                                )
                                let recordCount: Int
                                if diagnostics.isEmpty,
                                   let decoded = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                                    let sessions = (decoded["sessions"] as? [Any])?.count ?? 0
                                    let daily = (decoded["dailyUsage"] as? [Any])?.count ?? 0
                                    let quotas = (decoded["quotaWindows"] as? [Any])?.count ?? 0
                                    recordCount = sessions + daily + quotas
                                } else {
                                    recordCount = 0
                                }
                                probes.append(AgentSourceProbe(
                                    id: auditID,
                                    displayName: displayName,
                                    status: diagnostics.isEmpty ? .normal : .parseError,
                                    resolvedPaths: [fileURL.path],
                                    lastModified: values?.contentModificationDate,
                                    recordCount: recordCount,
                                    issueSummary: diagnostics.isEmpty ? nil : "检测到 \(diagnostics.count) 处桥接字段异常",
                                    diagnostics: diagnostics
                                ))
                            } catch {
                                let diag = BridgeValidationDiagnostic(
                                    fileName: fileURL.lastPathComponent,
                                    fieldPath: "$",
                                    code: .unreadableSource,
                                    expected: "可读 JSON 文件",
                                    actualType: "UnreadableFile"
                                )
                                probes.append(AgentSourceProbe(
                                    id: auditID,
                                    displayName: displayName,
                                    status: .parseError,
                                    resolvedPaths: [fileURL.path],
                                    lastModified: values?.contentModificationDate,
                                    recordCount: 0,
                                    issueSummary: "文件不可读或权限不足",
                                    diagnostics: [diag]
                                ))
                            }
                        }
                    } catch {
                        if let bridgeIssue, !bridgeIssue.isEmpty {
                            probes.append(AgentSourceProbe(
                                id: .bridge("directory"),
                                displayName: "第三方桥接目录",
                                status: .parseError,
                                resolvedPaths: [dirURL.path],
                                lastModified: nil,
                                recordCount: 0,
                                issueSummary: bridgeIssue,
                                diagnostics: [
                                    BridgeValidationDiagnostic(
                                        fileName: dirURL.lastPathComponent,
                                        fieldPath: "$",
                                        code: .unreadableSource,
                                        expected: "可读目录",
                                        actualType: "PermissionDenied"
                                    )
                                ]
                            ))
                        }
                    }
                }
            }

            return AgentDataAuditor.makeReport(
                probes: probes,
                disabled: disabled,
                helperContext: helperContext,
                now: now
            )
        }.value

        self.report = builtReport
    }

    func revealInFinder(redactedPath: String) {
        guard let home = CodexMonitorStore.userHomeDirectory() else { return }
        let expanded: String
        if redactedPath.hasPrefix("~/") {
            expanded = home.appendingPathComponent(String(redactedPath.dropFirst(2))).path
        } else {
            expanded = redactedPath
        }
        let url = URL(fileURLWithPath: expanded)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let parent = url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: parent.path) {
                NSWorkspace.shared.open(parent)
            }
        }
    }

    func copyRedactedDiagnostics() -> Bool {
        guard let report else { return false }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let text = DiagnosticRedactor.plainText(report, appVersion: version)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return true
    }
}
#endif
