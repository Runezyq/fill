#if os(macOS)
import Foundation
import FillCore

/// Existing team ledgers can still feed the opted-in mobile summary.
/// Reading an older installation should never create or rewrite a seats file.
enum ArchivedTeamSummary {
    static func read(
        defaults: UserDefaults,
        settings: AppSettings,
        now: Date,
        directory: URL = FillStorage.current.directory
    ) -> SharedUsageSummary.TeamSummary? {
        guard defaults.bool(forKey: "features.team-studio.enabled.v1"),
              let data = try? Data(contentsOf: directory.appendingPathComponent("team-seats-v1.json")),
              let seats = try? JSONDecoder().decode([TeamMemberSeat].self, from: data),
              !seats.isEmpty else { return nil }
        let threshold = defaults.object(forKey: "team-studio.idle-threshold-days.v1") as? Int ?? 21
        let teamBudget = defaults.object(forKey: "team-studio.monthly-budget-cny.v1") as? Double ?? 2000
        let report = TeamCostLedgerEngine.analyze(seats: seats, settings: settings, idleThresholdDays: threshold, now: now)
        return SharedUsageSummary.TeamSummary(
            memberCount: report.memberCount,
            seatCount: report.seatCount,
            totalMonthlyCNY: report.totalMonthlyCNY,
            monthlyBudgetCNY: teamBudget,
            idleSeatCount: report.idleSeats.count,
            potentialYearlySavingCNY: report.potentialYearlySavingCNY,
            topProjectName: report.projectAllocations.first?.projectName,
            observedAt: now
        )
    }
}
#endif
