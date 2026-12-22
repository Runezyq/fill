#if os(macOS)
import Foundation
import FillCore

/// A timeline entry is a snapshot at its own date. One window can expire while the other remains usable.
struct WidgetReadings {
    let date: Date
    let short: CodexStatusSummary.QuotaReading?
    let week: CodexStatusSummary.QuotaReading?
    let budget: SharedUsageSummary.BudgetSummary?

    init(_ data: SharedUsageSummary, at date: Date, calendar: Calendar = .current) {
        self.date = date
        let summary = CodexStatusSummary.make(snapshot: nil, connected: data.codex != nil || data.codexWeekly != nil,
                                              accountUsage: data, now: date)
        short = summary.fiveHour
        week = summary.weekly
        budget = data.budget.flatMap {
            guard $0.observedAt <= date, calendar.isDate($0.observedAt, equalTo: date, toGranularity: .month),
                  $0.monthlyLimitCNY.isFinite, $0.monthlyLimitCNY > 0, $0.monthSpendCNY.isFinite,
                  $0.monthSpendCNY >= 0 else { return nil }
            return $0
        }
    }

    var budgetRemaining: Double? {
        guard let budget else { return nil }
        return 100 * (1 - min(1, budget.monthSpendCNY / budget.monthlyLimitCNY))
    }

    var expirations: [Date] {
        let dates = [short, week].compactMap { value in
            value?.isCurrent == true ? value?.validUntil : nil
        }
        return Set(dates).sorted()
    }

    /// Widgets need only window observations and budget totals. Drop provider names and all other history.
    static func snapshot(codex: SharedUsageSummary.Codex?, weekly: SharedUsageSummary.Codex?,
                         budget: SharedUsageSummary.BudgetSummary?) -> SharedUsageSummary {
        SharedUsageSummary(codex: codex, codexWeekly: weekly, budget: budget.map {
            .init(monthlyLimitCNY: $0.monthlyLimitCNY, monthSpendCNY: $0.monthSpendCNY,
                  todaySpendCNY: $0.todaySpendCNY, dailyBurnRateCNY: $0.dailyBurnRateCNY,
                  projectedMonthEndCNY: $0.projectedMonthEndCNY, directBalanceTotalCNY: $0.directBalanceTotalCNY,
                  observedAt: $0.observedAt)
        })
    }
}
#endif
