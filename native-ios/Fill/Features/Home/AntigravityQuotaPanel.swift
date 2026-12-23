#if os(macOS)
import SwiftUI
import FillCore

/// The same measurements drive the overview, activity panel and menu. Only
/// visible clocks tick. A tick never starts a new CLI query or a log scan.
struct AntigravityQuotaPanel: View {
    enum Mode { case expanded, embedded, row, popover }
    let report: AntigravityQuotaReport
    var mode: Mode = .expanded

    var body: some View {
        PageTimeline(interval: 1) { _ in
            AntigravityQuotaTable(report: report, now: Date(), mode: mode)
        }
    }
}

struct AntigravityQuotaTable: View {
    typealias Report = AntigravityQuotaReport
    typealias Window = Report.Window
    typealias Mode = AntigravityQuotaPanel.Mode

    let report: Report
    let now: Date
    var mode: Mode = .expanded
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast

    private var narrow: Bool { mode == .row || mode == .popover }
    private var popover: Bool { mode == .popover }
    private var small: Bool { typeSize.isAccessibilitySize }
    private var key: String { "antigravity.quota" }

    var body: some View {
        let state = report.at(now)
        let problems = state.problems
        let noData = state.samples.isEmpty
        let sameIssue = problems.count == 1 && state.pools.allSatisfy {
            $0.fiveHour.issue == problems.first && $0.weekly.issue == problems.first
        }

        VStack(alignment: .leading, spacing: narrow ? 5 : 12) {
            if mode != .row {
                HStack(spacing: 6) {
                    Text(mode == .embedded ? "模型额度" : (popover ? "Antigravity 剩余" : "Antigravity")).font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    if let time = state.lastObserved {
                        Spacer(minLength: 6)
                        let label = problems.isEmpty ? "更新" : "最近读数"
                        Text(verbatim: "\(label) \(stamp(time))")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if noData, let first = problems.first {
                notice(first.message)
            } else {
                if sameIssue, let first = problems.first {
                    notice(first.message)
                }
                if narrow {
                    ForEach(state.pools) { pool in
                        compact(pool)
                    }
                    if !sameIssue, !problems.isEmpty {
                        notice(problems.map(\.message).joined(separator: " · "))
                    }
                } else {
                    ForEach(state.pools) { pool in
                        if pool.family != .gemini {
                            Rectangle()
                                .fill(BrandPalette.hairline(increasedContrast: contrast == .increased))
                                .frame(height: 1)
                        }
                        row(pool, sameIssue: sameIssue)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(key)
    }

    private func notice(_ text: String) -> some View {
        Label {
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        } icon: { Image(systemName: "info.circle") }
        .font(narrow ? .caption : .callout.weight(.medium))
        .foregroundStyle(BrandPalette.warning)
        .accessibilityIdentifier(key + ".status")
    }

    private func stamp(_ date: Date) -> String {
        let day = Calendar.current.isDate(date, inSameDayAs: now)
        return date.formatted(Date.FormatStyle(date: day ? .omitted : .abbreviated, time: .standard)
            .locale(Locale(identifier: "zh_CN")))
    }

    private func value(_ cell: Report.Cell) -> String {
        guard let sample = cell.sample else { return "未上报" }
        return (cell.lastKnown ? "上次 " : "") + Report.percent(sample.remaining)
    }

    private func tone(_ cell: Report.Cell) -> Color {
        guard let current = cell.current else { return .secondary }
        return current.remaining <= 20 ? BrandPalette.warning : .primary
    }

    private func compact(_ pool: Report.Pool) -> some View {
        HStack(spacing: popover ? 6 : 10) {
            Text(verbatim: pool.title).fontWeight(.medium)
                .frame(width: popover ? 83 : 94, alignment: .leading)
            ForEach(Window.allCases, id: \.self) { kind in
                let cell = pool[kind]
                let label = kind == .fiveHour ? "5 小时" : "7 天"
                VStack(alignment: .trailing, spacing: 2) {
                    let reading = HStack(spacing: 4) {
                        Text(verbatim: label).foregroundStyle(.secondary)
                        Text(verbatim: value(cell)).foregroundStyle(tone(cell))
                    }
                    if !popover, let remaining = cell.current?.remaining {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 5) {
                                FillMark(remaining: remaining).frame(width: 16, height: 16)
                                    .accessibilityHidden(true)
                                reading
                            }
                            reading
                        }
                    } else {
                        reading
                    }
                    if popover, let sample = cell.sample {
                        if cell.lastKnown {
                            Text(verbatim: stamp(sample.observedAt)).foregroundStyle(.secondary)
                        } else if let reset = sample.resetsAt, let clock = Report.countdown(until: reset, at: now) {
                            Text(verbatim: clock + " 后重置").foregroundStyle(.secondary)
                        } else {
                            Text("暂无重置时间").foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .help(description(pool, kind: kind))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: description(pool, kind: kind)))
                .accessibilityIdentifier("\(key).\(pool.id).\(kind.rawValue)")
            }
        }
        .font(popover ? .caption : .callout)
        .lineLimit(1).minimumScaleFactor(0.78)
        .monospacedDigit()
    }

    private func row(_ pool: Report.Pool, sameIssue: Bool) -> some View {
        let layout = small ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                           : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
        return layout {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: pool.title).font(.body.weight(.semibold)).fixedSize()
                    .accessibilityAddTraits(.isHeader)
                if pool.weekly.current?.remaining == 0 {
                    Text("周额度用尽").foregroundStyle(BrandPalette.warning).font(.caption)
                } else if pool.fiveHour.current?.remaining == 0 {
                    Text("短周期用尽").foregroundStyle(BrandPalette.warning).font(.caption)
                }
            }
            .frame(width: small ? nil : 106, alignment: .leading)
            .padding(.top, small ? 0 : 4)
            window(pool, kind: .fiveHour, sameIssue: sameIssue)
            window(pool, kind: .weekly, sameIssue: sameIssue)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.agent.antigravity.quota.\(pool.id)")
    }

    private func description(_ pool: Report.Pool, kind: Window) -> String {
        let cell = pool[kind]
        let time = cell.sample.map { "读数时间 " + stamp($0.observedAt) }
        let reset = cell.sample?.resetsAt.map { "预计重置 " + stamp($0) }
        return [pool.title, kind == .fiveHour ? "5 小时剩余" : "7 天剩余", value(cell), time, reset, cell.issue?.message]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func window(_ pool: Report.Pool, kind: Window, sameIssue: Bool) -> some View {
        let cell = pool[kind]
        let label = kind == .fiveHour ? "5 小时剩余" : "7 天剩余"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: label).font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                FillMark(remaining: cell.current?.remaining)
                    .frame(width: 22, height: 22)
                    .foregroundStyle(tone(cell))
                    .alignmentGuide(.firstTextBaseline) { $0.height * 0.77 }
                Text(verbatim: value(cell))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tone(cell))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.82)
            }
            CapsuleQuotaMeter(remaining: cell.current?.remaining)
            if let current = cell.current {
                if let target = current.resetsAt, let clock = Report.countdown(until: target, at: now) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            Text(verbatim: clock + " 后重置").fixedSize()
                            Spacer(minLength: 0)
                            Text(verbatim: stamp(target)).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: clock + " 后重置")
                            Text(verbatim: stamp(target))
                        }
                    }
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                } else {
                    Text("未提供重置时间").font(.callout).foregroundStyle(.secondary)
                }
            } else {
                if !sameIssue, let problem = cell.issue { notice(problem.message) }
                if let sample = cell.sample {
                    Text(verbatim: stamp(sample.observedAt) + " 读取")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(description(pool, kind: kind))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: description(pool, kind: kind)))
        .accessibilityIdentifier("\(key).\(pool.id).\(kind.rawValue)")
    }
}
#endif
