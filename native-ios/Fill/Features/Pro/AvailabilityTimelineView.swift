#if os(macOS)
import SwiftUI
import FillCore

/// Multi-tool Availability Calendar & Live Recommendation.
struct AvailabilityTimelineView: View {
    @Environment(AppStore.self) private var store
    @Environment(CodexMonitorStore.self) private var codexMonitor
    @Environment(AntigravityMonitorStore.self) private var antigravityMonitor
    @Environment(ClaudeCodeMonitorStore.self) private var claudeCodeMonitor
    @Environment(FolderSyncService.self) private var folderSync
    @Environment(AgentVisibilityPreferences.self) private var agentVisibility
    @Environment(MultiAccountStore.self) private var multiAccount

    @Environment(\.fillJumpToTab) private var jumpToTab

    private func markID(_ tool: String) -> String {
        let raw = tool.hasPrefix("switch-") ? String(tool.dropFirst(7)) : tool
        if raw.hasPrefix("antigravity-") { return "antigravity" }
        if raw.hasPrefix("codex-") { return "codex" }
        return raw
    }

    var body: some View {
        ContinuumPageShell(
            eyebrow: "CAPACITY · CALENDAR",
            title: "算力日历",
            subtitle: nil,
            maximumWidth: 1180
        ) {
            Button { jumpToTab?(4) } label: { Label("返回任务", systemImage: "chevron.left") }
                .buttonStyle(ContinuumGlassButtonStyle())
        } content: { width in
            PageTimeline(interval: 60) { date in
                PageSnapshot(refreshID: date, read: calendarSnapshot) { snapshot in
                    VStack(alignment: .leading, spacing: 18) {
                        recommendationHero(snapshot, now: snapshot.generatedAt)
                        toolAvailabilityGrid(snapshot, now: snapshot.generatedAt, width: width)
                        resetTimelineSection(snapshot, now: snapshot.generatedAt)
                    }
                }
            }
        }
    }

    private func calendarSnapshot() -> AvailabilityTimelineSnapshot {
        let now = Date()
        return AvailabilityTimelineEngine.build(
            codexQuota: codexMonitor.workspaceQuota(syncedUsage: folderSync.sharedUsage, now: now),
            codexConnected: codexMonitor.hasHealthyLog,
            antigravityConnected: antigravityMonitor.hasHealthyLog,
            claudeCodeConnected: claudeCodeMonitor.hasHealthyLog,
            accounts: store.accounts,
            antigravityReport: antigravityMonitor.report(at: now),
            visibleSources: Set(agentVisibility.enabledSources),
            multiAccounts: multiAccount.allResolvedAccounts(now: now),
            switchRecommendations: multiAccount.allRecommendations(now: now),
            now: now
        )
    }

    private func recommendationHero(_ snapshot: AvailabilityTimelineSnapshot, now: Date) -> some View {
        let rec = snapshot.recommendedTool
        let nextMilestone = snapshot.nextReset

        return ContinuumCard(padding: 22, cornerRadius: 22, emphasized: true) {
            HStack(alignment: .center, spacing: 18) {
                if let rec {
                    ToolMark(id: markID(rec.id), size: 46)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(rec == nil ? "当前工具" : "当前可用")
                        .font(.callout.weight(.medium)).foregroundStyle(BrandPalette.tide)
                    if let rec {
                        Text(rec.name)
                            .font(.title.weight(.semibold))
                        Text(AppLocalization.localize(rec.summaryLine))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("等待接入工具或配置周期")
                            .font(.headline)
                        Text(nextMilestone == nil ? "接入后可查看下一次重置时间。" : "已知的重置时间仍可查看。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if let nextMilestone {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("下次重置")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(verbatim: [nextMilestone.toolName, nextMilestone.accountAlias,
                                        AppLocalization.localize(nextMilestone.windowLabel)]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.callout.weight(.semibold))
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2)
                        Text(AppLocalization.localize(Schedule.countdown(nextMilestone.resetsAt, now: now)))
                            .font(.system(.title, design: .rounded, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(nextMilestone.isRecoveryPoint ? Color.orange : BrandPalette.accent)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("availability.next-reset")
                }
            }
        }
    }

    private func toolAvailabilityGrid(_ snapshot: AvailabilityTimelineSnapshot, now: Date, width: CGFloat) -> some View {
        let count = snapshot.tools.count
        let pairs = count > 1 && count.isMultiple(of: 2)
        let columns = width < 670 ? 1 : (width >= 1020 && !pairs ? min(3, count) : min(2, count))
        return VStack(alignment: .leading, spacing: 12) {
            Text("各工具剩余额度")
                .font(.headline).foregroundStyle(BrandPalette.ink)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top),
                                     count: max(1, columns)), spacing: 14) {
                ForEach(snapshot.tools) { tool in
                    toolCard(tool, isRecommended: snapshot.recommendedTool?.id == tool.id, now: now)
                }
            }
        }
    }

    private func toolCard(_ tool: AvailabilityToolSlot, isRecommended: Bool, now: Date) -> some View {
        let tint: Color = switch tool.level {
        case .abundant: BrandPalette.accent
        case .moderate: BrandPalette.accent.opacity(0.82)
        case .low, .exhausted: .orange
        case .untracked: .secondary
        }

        return ContinuumCard(padding: 18, cornerRadius: 18, emphasized: isRecommended) {
            HStack(spacing: 17) {
                SplitQuotaArcRing(
                    topProgress: tool.fiveHourProgress,
                    bottomProgress: tool.weeklyProgress,
                    topTint: tool.level == .exhausted ? Color.secondary.opacity(0.4) : tint,
                    bottomTint: tint,
                    size: 58,
                    lineWidth: 4.5,
                    centerBrand: markID(tool.id)
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(tool.name)
                            .font(.body.weight(.semibold))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(tool.name)
                        Text(LocalizedStringKey(tool.level.label))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.11), in: Capsule())
                        if isRecommended {
                            Text("推荐")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(BrandPalette.accent, in: Capsule())
                        }
                    }

                    HStack(spacing: 6) {
                        Text("5 小时").font(.callout).foregroundStyle(.secondary).frame(minWidth: 42, alignment: .leading)
                        Text(verbatim: AppLocalization.localize(tool.fiveHourLabel)).font(.callout.weight(.semibold)).monospacedDigit()
                        if let r = tool.fiveHourResetAt {
                            Text(verbatim: WorkspaceUsageLabel.time(r, now: now)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 6) {
                        Text("7 天").font(.callout).foregroundStyle(.secondary).frame(minWidth: 42, alignment: .leading)
                        Text(verbatim: AppLocalization.localize(tool.weeklyLabel)).font(.callout.weight(.semibold)).monospacedDigit()
                        if let r = tool.weeklyResetAt {
                            Text(verbatim: WorkspaceUsageLabel.time(r, now: now)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    if tool.id.hasPrefix("antigravity-"),
                       tool.level == .untracked || tool.fiveHourLabel.hasPrefix("上次") || tool.weeklyLabel.hasPrefix("上次") {
                        Text(verbatim: tool.summaryLine)
                            .font(.callout).foregroundStyle(BrandPalette.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("availability.tool.\(tool.id)")
    }

    private func resetTimelineSection(_ snapshot: AvailabilityTimelineSnapshot, now: Date) -> some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("统一重置时间轴")
                        .font(.headline)
                    Text("按时间先后汇总全部工具的 5 小时与周重置节点")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(snapshot.milestones.count) 个节点")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if snapshot.milestones.isEmpty {
                Text("暂无待重置时间点。连接本地 Codex 日志或安装 Antigravity 插件后会自动同步排班。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                let milestones = snapshot.milestones
                let maxHours = max(milestones.map(\.hoursFromNow).max() ?? 24, 5)
                let nowClock = now.formatted(date: .omitted, time: .shortened)

                VStack(alignment: .leading, spacing: 0) {
                    // Top "Now" anchor row on the vertical timeline spine
                    HStack(alignment: .center, spacing: 12) {
                        Text(nowClock)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(BrandPalette.accent)
                            .frame(width: 96, alignment: .trailing)

                        VStack(spacing: 0) {
                            Color.clear.frame(width: 2, height: 8)
                            ContinuumPulseDot(color: BrandPalette.accent, active: true, dotSize: 8)
                            Rectangle()
                                .fill(BrandPalette.accent.opacity(0.35))
                                .frame(width: 2)
                                .frame(minHeight: 14)
                        }
                        .frame(width: 18)

                        HStack(spacing: 6) {
                            Text("此刻")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BrandPalette.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(BrandPalette.accent.opacity(0.12), in: Capsule())
                            Text("当前算力排班起点")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }

                    ForEach(Array(milestones.enumerated()), id: \.element.id) { idx, item in
                        let isFirst = idx == 0
                        let isLast = idx == milestones.count - 1
                        let accent: Color = item.accountTone?.swiftUIColor
                            ?? (item.isRecoveryPoint ? .orange : (isFirst ? BrandPalette.accent : BrandPalette.accent.opacity(0.82)))
                        let ratio = min(max(item.hoursFromNow / maxHours, 0.04), 1.0)

                        HStack(alignment: .center, spacing: 12) {
                            // Left: Exact reset timestamp
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(WorkspaceUsageLabel.time(item.resetsAt, now: now))
                                    .font(.caption.weight(isFirst ? .semibold : .medium).monospacedDigit())
                                    .foregroundStyle(isFirst ? .primary : .secondary)
                                    .lineLimit(1)
                                Text(AppLocalization.localize(Schedule.countdown(item.resetsAt, now: now)))
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(item.isRecoveryPoint ? Color.orange : accent)
                                    .lineLimit(1)
                            }
                            .frame(width: 96, alignment: .trailing)

                            // Center: Vertical continuous spine + milestone node
                            VStack(spacing: 0) {
                                Rectangle()
                                    .fill((isFirst ? BrandPalette.accent : Color.primary).opacity(isFirst ? 0.35 : 0.14))
                                    .frame(width: 2)
                                    .frame(maxHeight: .infinity)

                                ZStack {
                                    if isFirst || item.isRecoveryPoint {
                                        Circle()
                                            .fill(accent.opacity(0.18))
                                            .frame(width: 16, height: 16)
                                    }
                                    Circle()
                                        .fill(accent)
                                        .frame(width: isFirst || item.isRecoveryPoint ? 8.5 : 7, height: isFirst || item.isRecoveryPoint ? 8.5 : 7)
                                }
                                .frame(height: 16)

                                Rectangle()
                                    .fill(isLast ? Color.clear : Color.primary.opacity(0.14))
                                    .frame(width: 2)
                                    .frame(maxHeight: .infinity)
                            }
                            .frame(width: 18)

                            // Right: Timeline event card
                            HStack(spacing: 10) {
                                ToolMark(id: markID(item.toolID), size: 26)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(item.toolName)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(1)
                                        if let alias = item.accountAlias, !alias.isEmpty {
                                            HStack(spacing: 4) {
                                                Circle()
                                                    .fill(accent)
                                                    .frame(width: 6, height: 6)
                                                Text(alias)
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(accent)
                                            }
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(accent.opacity(0.12), in: Capsule())
                                        }
                                        Text(AppLocalization.localize(item.windowLabel))
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Color.primary.opacity(0.05), in: Capsule())
                                        if item.isSwitchPoint {
                                            Text("建议切换")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(BrandPalette.warning)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(BrandPalette.warning.opacity(0.14), in: Capsule())
                                        }
                                        if isFirst {
                                            Text("下一节点")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(BrandPalette.accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(BrandPalette.accent.opacity(0.12), in: Capsule())
                                        }
                                        if item.isRecoveryPoint && !item.isSwitchPoint {
                                            Text("恢复可用")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.orange)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(Color.orange.opacity(0.12), in: Capsule())
                                        }
                                        Spacer(minLength: 0)
                                    }

                                    if let detail = item.detail, !detail.isEmpty {
                                        Text(detail)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    } else {
                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(Color.primary.opacity(0.06))
                                                Capsule().fill(accent.opacity(0.75))
                                                    .frame(width: max(8, geo.size.width * ratio))
                                            }
                                        }
                                        .frame(height: 4)
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                (isFirst ? accent.opacity(0.055) : Color.primary.opacity(0.028)),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(
                                        item.isSwitchPoint ? BrandPalette.warning.opacity(0.45) : (isFirst ? accent.opacity(0.22) : Color.clear),
                                        style: item.isSwitchPoint ? StrokeStyle(lineWidth: 1.1, dash: [4, 3]) : StrokeStyle(lineWidth: 0.8)
                                    )
                            )
                            .padding(.vertical, 4)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
#endif
