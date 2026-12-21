import Foundation

public enum WorkDigestPeriod: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case daily
    case weekly

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .daily: return "今日复盘"
        case .weekly: return "近 7 天复盘"
        }
    }

    public var lookbackSeconds: TimeInterval {
        switch self {
        case .daily: return 24 * 3600
        case .weekly: return 7 * 86400
        }
    }
}

public struct WorkDigestSessionInput: Equatable, Sendable {
    public var source: DevTaskSource
    public var title: String
    public var startedAt: Date?
    public var lastActivityAt: Date?
    public var modules: [String]
    public var activityCount: Int

    public init(
        source: DevTaskSource,
        title: String,
        startedAt: Date? = nil,
        lastActivityAt: Date? = nil,
        modules: [String] = [],
        activityCount: Int = 0
    ) {
        self.source = source
        self.title = title
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.modules = modules
        self.activityCount = activityCount
    }
}

public struct WorkDigestSourceBreakdown: Identifiable, Equatable, Sendable {
    public var id: String { source.rawValue }
    public var source: DevTaskSource
    public var sessionCount: Int
    public var estimatedMinutes: Int

    public init(source: DevTaskSource, sessionCount: Int, estimatedMinutes: Int) {
        self.source = source
        self.sessionCount = sessionCount
        self.estimatedMinutes = estimatedMinutes
    }
}

public struct WorkDigestReport: Equatable, Sendable {
    public var period: WorkDigestPeriod
    public var generatedAt: Date
    public var totalSessions: Int
    public var totalEstimatedMinutes: Int
    public var sourceBreakdown: [WorkDigestSourceBreakdown]
    public var topModules: [(name: String, count: Int)]
    public var markdown: String

    public static func == (lhs: WorkDigestReport, rhs: WorkDigestReport) -> Bool {
        lhs.period == rhs.period
            && lhs.generatedAt == rhs.generatedAt
            && lhs.totalSessions == rhs.totalSessions
            && lhs.totalEstimatedMinutes == rhs.totalEstimatedMinutes
            && lhs.sourceBreakdown == rhs.sourceBreakdown
            && lhs.markdown == rhs.markdown
    }
}

/// Fill 2.5 Pro — Privacy-safe Markdown / Obsidian AI Work Digest Exporter.
/// Uses strictly metadata (tool names, sanitized session titles, module counts, elapsed duration).
/// Never exports chat content, prompts, source code, or terminal output.
public enum WorkDigestExportEngine {
    public static func generate(
        sessions: [WorkDigestSessionInput],
        period: WorkDigestPeriod,
        codexStatus: CodexStatusSummary? = nil,
        now: Date = Date()
    ) -> WorkDigestReport {
        let cutoff = now.addingTimeInterval(-period.lookbackSeconds)
        let filtered = sessions.filter { s in
            guard let t = s.lastActivityAt ?? s.startedAt else { return false }
            return t >= cutoff && t <= now.addingTimeInterval(60)
        }

        var countsBySource: [DevTaskSource: Int] = [:]
        var minutesBySource: [DevTaskSource: Int] = [:]
        var moduleCounts: [String: Int] = [:]

        for item in filtered {
            countsBySource[item.source, default: 0] += 1
            let mins = estimateMinutes(for: item)
            minutesBySource[item.source, default: 0] += mins
            for mod in item.modules where !mod.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                moduleCounts[mod, default: 0] += 1
            }
        }

        let breakdown = DevTaskSource.allCases.compactMap { src -> WorkDigestSourceBreakdown? in
            guard let count = countsBySource[src], count > 0 else { return nil }
            return WorkDigestSourceBreakdown(
                source: src,
                sessionCount: count,
                estimatedMinutes: minutesBySource[src] ?? count * 8
            )
        }.sorted { lhs, rhs in
            if lhs.sessionCount != rhs.sessionCount { return lhs.sessionCount > rhs.sessionCount }
            return lhs.estimatedMinutes > rhs.estimatedMinutes
        }

        let topModules = moduleCounts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(6)
            .map { (name: $0.key, count: $0.value) }

        let totalMinutes = breakdown.reduce(0) { $0 + $1.estimatedMinutes }
        let markdown = renderMarkdown(
            period: period,
            generatedAt: now,
            filtered: filtered,
            breakdown: breakdown,
            topModules: topModules,
            totalMinutes: totalMinutes,
            codexStatus: codexStatus
        )

        return WorkDigestReport(
            period: period,
            generatedAt: now,
            totalSessions: filtered.count,
            totalEstimatedMinutes: totalMinutes,
            sourceBreakdown: breakdown,
            topModules: topModules,
            markdown: markdown
        )
    }

    private static func estimateMinutes(for item: WorkDigestSessionInput) -> Int {
        if let start = item.startedAt, let end = item.lastActivityAt, end > start {
            let rawMinutes = Int((end.timeIntervalSince(start) / 60).rounded())
            // Clamp single session duration to [3, 180] minutes to avoid overnight idle inflation.
            return min(max(rawMinutes, 3), 180)
        }
        return max(5, min(item.activityCount * 2, 45))
    }

    private static func renderMarkdown(
        period: WorkDigestPeriod,
        generatedAt: Date,
        filtered: [WorkDigestSessionInput],
        breakdown: [WorkDigestSourceBreakdown],
        topModules: [(name: String, count: Int)],
        totalMinutes: Int,
        codexStatus: CodexStatusSummary?
    ) -> String {
        let dayFmt = DateFormatter()
        dayFmt.locale = Locale(identifier: "zh_CN")
        dayFmt.dateFormat = "yyyy-MM-dd"
        let dateStr = dayFmt.string(from: generatedAt)

        var lines: [String] = []
        lines.append("# Fill AI 开发复盘 · \(period.label)（\(dateStr)）")
        lines.append("")
        lines.append("> 已脱敏生成：仅包含工具分布、活跃时长、模块统计与会话标题，不包含任何对话正文、命令参数或源码。")
        lines.append("")
        lines.append("## 概览")
        lines.append("- **活跃会话数**：\(filtered.count) 个")
        lines.append("- **估算协同耗时**：\(formatMinutes(totalMinutes))")
        if let codex = codexStatus {
            let five = codex.fiveHour.map { "\($0.isCurrent ? "" : "上次 ")\(Int($0.observation.remaining.rounded()))%" } ?? "--"
            let week = codex.weekly.map { "\($0.isCurrent ? "" : "上次 ")\(Int($0.observation.remaining.rounded()))%" } ?? "--"
            lines.append("- **Codex 当前余量**：5h \(five) · 7d \(week)")
        }

        if !breakdown.isEmpty {
            lines.append("")
            lines.append("## 工具分布")
            for row in breakdown {
                lines.append("- **\(row.source.displayName)**：\(row.sessionCount) 个会话 · 约 \(formatMinutes(row.estimatedMinutes))")
            }
        }

        if !topModules.isEmpty {
            lines.append("")
            lines.append("## 高频调用模块")
            for mod in topModules {
                lines.append("- `\(mod.name)`（\(mod.count) 次）")
            }
        }

        if !filtered.isEmpty {
            lines.append("")
            lines.append("## 最近会话清单")
            for item in filtered.prefix(12) {
                let clean = item.title.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                lines.append("- [\(item.source.displayName)] \(clean.isEmpty ? "未命名会话" : clean)")
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func formatMinutes(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        let h = minutes / 60
        let m = minutes % 60
        return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分"
    }
}
