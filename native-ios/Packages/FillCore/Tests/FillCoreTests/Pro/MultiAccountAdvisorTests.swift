import XCTest
@testable import FillCore

final class MultiAccountAdvisorTests: XCTestCase {
    private let baseNow = Date(timeIntervalSince1970: 1_800_000_000)

    func testInactiveAccountInfersPostResetAvailability() {
        let passedReset = baseNow.addingTimeInterval(-600)
        let profile = ManagedAccountProfile(
            id: "a1b2c3d4",
            provider: .codex,
            alias: "备用号",
            tone: .teal,
            usedElsewhere: false,
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "codex",
                    fiveHour: AccountWindowSnapshot(
                        remainingPercent: 8,
                        resetsAt: passedReset,
                        observedAt: baseNow.addingTimeInterval(-7200)
                    ),
                    weekly: AccountWindowSnapshot(
                        remainingPercent: 60,
                        resetsAt: baseNow.addingTimeInterval(3 * 86400),
                        observedAt: baseNow.addingTimeInterval(-7200)
                    )
                )
            ]
        )

        let resolved = MultiAccountAdvisorEngine.resolveAccounts(
            profiles: [profile],
            activeAccountID: "other-id",
            now: baseNow
        )

        XCTAssertEqual(resolved.count, 1)
        XCTAssertEqual(resolved[0].fiveHour?.remainingPercent, 100)
        XCTAssertEqual(resolved[0].fiveHour?.source, .inferred)
        XCTAssertNil(resolved[0].fiveHour?.resetsAt)
        XCTAssertEqual(resolved[0].weekly?.remainingPercent, 60)
        XCTAssertTrue(resolved[0].isUsableNow)
    }

    func testUsedElsewhereLowersConfidence() {
        let profile = ManagedAccountProfile(
            id: "a1b2c3d4",
            provider: .antigravity,
            alias: "多端号",
            usedElsewhere: true,
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "gemini",
                    fiveHour: AccountWindowSnapshot(
                        remainingPercent: 80,
                        resetsAt: baseNow.addingTimeInterval(3600),
                        observedAt: baseNow.addingTimeInterval(-1200)
                    )
                )
            ]
        )

        let resolved = MultiAccountAdvisorEngine.resolveAccounts(
            profiles: [profile],
            activeAccountID: "other",
            now: baseNow
        )
        XCTAssertEqual(resolved[0].fiveHour?.lowConfidence, true)
        XCTAssertTrue(resolved[0].fiveHour?.freshnessLabel?.contains("也在别处使用") == true)
    }

    func testPreventWasteEDFRecommendsSoonExpiringWeeklyAccount() {
        let primary = ManagedAccountProfile(
            id: "acct-primary",
            provider: .codex,
            alias: "主力号",
            tone: .blue,
            isPrimary: true,
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "codex",
                    fiveHour: AccountWindowSnapshot(remainingPercent: 80, resetsAt: baseNow.addingTimeInterval(4 * 3600), observedAt: baseNow),
                    weekly: AccountWindowSnapshot(remainingPercent: 90, resetsAt: baseNow.addingTimeInterval(5 * 86400), observedAt: baseNow)
                )
            ]
        )
        let secondary = ManagedAccountProfile(
            id: "acct-backup",
            provider: .codex,
            alias: "备用号",
            tone: .teal,
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "codex",
                    fiveHour: AccountWindowSnapshot(remainingPercent: 95, resetsAt: baseNow.addingTimeInterval(4 * 3600), observedAt: baseNow),
                    weekly: AccountWindowSnapshot(remainingPercent: 62, resetsAt: baseNow.addingTimeInterval(12 * 3600), observedAt: baseNow)
                )
            ]
        )

        let resolved = MultiAccountAdvisorEngine.resolveAccounts(
            profiles: [primary, secondary],
            activeAccountID: "acct-primary",
            now: baseNow
        )
        let rec = MultiAccountAdvisorEngine.recommend(
            provider: .codex,
            accounts: resolved,
            recentSwitches: [],
            preferences: MultiAccountPreferences(strategy: .preventWaste),
            now: baseNow
        )

        XCTAssertEqual(rec?.kind, .preventWaste)
        XCTAssertEqual(rec?.targetAccountID, "acct-backup")
        XCTAssertEqual(rec?.urgentWithinOneHour, true)
        XCTAssertTrue(rec?.headline.contains("备用号") == true)
    }

    func testAntiFlapCooldownSuppressesWasteRecommendation() {
        let primary = ManagedAccountProfile(
            id: "acct-primary",
            provider: .codex,
            alias: "主力号",
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "codex",
                    fiveHour: AccountWindowSnapshot(remainingPercent: 80, resetsAt: baseNow.addingTimeInterval(4 * 3600), observedAt: baseNow),
                    weekly: AccountWindowSnapshot(remainingPercent: 90, resetsAt: baseNow.addingTimeInterval(5 * 86400), observedAt: baseNow)
                )
            ]
        )
        let secondary = ManagedAccountProfile(
            id: "acct-backup",
            provider: .codex,
            alias: "备用号",
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "codex",
                    fiveHour: AccountWindowSnapshot(remainingPercent: 95, resetsAt: baseNow.addingTimeInterval(4 * 3600), observedAt: baseNow),
                    weekly: AccountWindowSnapshot(remainingPercent: 62, resetsAt: baseNow.addingTimeInterval(12 * 3600), observedAt: baseNow)
                )
            ]
        )

        let resolved = MultiAccountAdvisorEngine.resolveAccounts(
            profiles: [primary, secondary],
            activeAccountID: "acct-primary",
            now: baseNow
        )
        let recent = [
            AccountSwitchEvent(
                provider: .codex,
                fromAccountID: "acct-backup",
                toAccountID: "acct-primary",
                at: baseNow.addingTimeInterval(-300),
                origin: .fill
            )
        ]
        let rec = MultiAccountAdvisorEngine.recommend(
            provider: .codex,
            accounts: resolved,
            recentSwitches: recent,
            preferences: MultiAccountPreferences(strategy: .preventWaste, antiFlapCooldownMinutes: 15),
            now: baseNow
        )
        XCTAssertEqual(rec?.kind, .stayCurrent)
    }

    func testPrimaryFirstReturnsToPrimaryAndPassiveOnlyDoesNotUrge() {
        let primary = ManagedAccountProfile(
            id: "acct-primary",
            provider: .antigravity,
            alias: "主力号",
            isPrimary: true,
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "gemini",
                    fiveHour: AccountWindowSnapshot(remainingPercent: 85, resetsAt: baseNow.addingTimeInterval(4 * 3600), observedAt: baseNow),
                    weekly: AccountWindowSnapshot(remainingPercent: 80, resetsAt: baseNow.addingTimeInterval(5 * 86400), observedAt: baseNow)
                )
            ]
        )
        let backup = ManagedAccountProfile(
            id: "acct-backup",
            provider: .antigravity,
            alias: "备用号",
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "gemini",
                    fiveHour: AccountWindowSnapshot(remainingPercent: 70, resetsAt: baseNow.addingTimeInterval(3 * 3600), observedAt: baseNow),
                    weekly: AccountWindowSnapshot(remainingPercent: 60, resetsAt: baseNow.addingTimeInterval(10 * 3600), observedAt: baseNow)
                )
            ]
        )
        let resolved = MultiAccountAdvisorEngine.resolveAccounts(
            profiles: [primary, backup],
            activeAccountID: "acct-backup",
            now: baseNow
        )

        let primaryRec = MultiAccountAdvisorEngine.recommend(
            provider: .antigravity,
            accounts: resolved,
            recentSwitches: [],
            preferences: MultiAccountPreferences(strategy: .primaryFirst),
            now: baseNow
        )
        XCTAssertEqual(primaryRec?.kind, .returnToPrimary)
        XCTAssertEqual(primaryRec?.targetAccountID, "acct-primary")

        let passiveRec = MultiAccountAdvisorEngine.recommend(
            provider: .antigravity,
            accounts: resolved,
            recentSwitches: [],
            preferences: MultiAccountPreferences(strategy: .passiveOnly),
            now: baseNow
        )
        XCTAssertEqual(passiveRec?.kind, .passiveReference)
        XCTAssertNil(passiveRec?.targetAccountID)
    }

    func testPreventExhaustionUsesBurnRateForecast() {
        let active = ManagedAccountProfile(
            id: "acct-a",
            provider: .codex,
            alias: "主力号",
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "codex",
                    fiveHour: AccountWindowSnapshot(remainingPercent: 18, resetsAt: baseNow.addingTimeInterval(3 * 3600), observedAt: baseNow),
                    weekly: AccountWindowSnapshot(remainingPercent: 70, resetsAt: baseNow.addingTimeInterval(4 * 86400), observedAt: baseNow)
                )
            ],
            recentBurnRatePerHour: 60 // ~18 minutes left
        )
        let backup = ManagedAccountProfile(
            id: "acct-b",
            provider: .codex,
            alias: "备用号",
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "codex",
                    fiveHour: AccountWindowSnapshot(remainingPercent: 90, resetsAt: baseNow.addingTimeInterval(4 * 3600), observedAt: baseNow),
                    weekly: AccountWindowSnapshot(remainingPercent: 80, resetsAt: baseNow.addingTimeInterval(4 * 86400), observedAt: baseNow)
                )
            ]
        )
        let resolved = MultiAccountAdvisorEngine.resolveAccounts(
            profiles: [active, backup],
            activeAccountID: "acct-a",
            now: baseNow
        )
        let rec = MultiAccountAdvisorEngine.recommend(
            provider: .codex,
            accounts: resolved,
            recentSwitches: [],
            preferences: MultiAccountPreferences(strategy: .primaryFirst, exhaustionLeadMinutes: 20),
            now: baseNow
        )
        XCTAssertEqual(rec?.kind, .preventExhaustion)
        XCTAssertEqual(rec?.targetAccountID, "acct-b")
        XCTAssertEqual(rec?.urgentWithinOneHour, true)
    }

    func testDynamicDataTransparencyAuditHonorsHelperSwitches() {
        let defaultCodex = AgentSourceReadContract.contract(for: .codex)
        XCTAssertNil(defaultCodex.helperDisclosure)
        XCTAssertTrue(defaultCodex.neverReadFields.contains("auth.json / API Key"))

        let helperEnabled = AccountHelperAuditContext(
            helperEnabled: true,
            allowCodexQuickSwitch: true,
            allowAntigravityGuidedSwitch: true
        )
        let codexWithHelper = AgentSourceReadContract.contract(for: .codex, helperContext: helperEnabled)
        XCTAssertTrue(codexWithHelper.helperDisclosure?.contains("auth.json") == true)
        XCTAssertTrue(codexWithHelper.neverReadFields.contains { $0.contains("App 进程永不读取") })

        let agyWithHelper = AgentSourceReadContract.contract(for: .antigravity, helperContext: helperEnabled)
        XCTAssertTrue(agyWithHelper.helperDisclosure?.contains("agy logout") == true)
        XCTAssertTrue(agyWithHelper.neverReadFields.contains { $0.contains("Keychain") })
    }

    func testCalendarCountdownSkipsSwitchSuggestionsAndPastResets() {
        func event(_ seconds: Double, suggestion: Bool = false) -> AvailabilityResetMilestone {
            .init(id: "\(seconds)-\(suggestion)", toolID: "codex", toolName: "Codex",
                  symbol: "clock", windowLabel: suggestion ? "Switch" : "5h",
                  resetsAt: baseNow.addingTimeInterval(seconds), hoursFromNow: seconds / 3600,
                  isRecoveryPoint: true, isSwitchPoint: suggestion)
        }
        let suggestion = event(0, suggestion: true)
        let reset = event(900)
        var calendar = AvailabilityTimelineSnapshot(generatedAt: baseNow, tools: [], recommendedTool: nil,
                                                    milestones: [suggestion, reset, event(1800)])
        XCTAssertEqual(calendar.nextReset?.id, reset.id)
        XCTAssertEqual(calendar.milestones.first?.id, suggestion.id)
        calendar.milestones = [event(-1), event(0), event(30, suggestion: true)]
        XCTAssertNil(calendar.nextReset)
        calendar.milestones = [event(900, suggestion: true), reset]
        XCTAssertEqual(calendar.nextReset?.id, reset.id)
        calendar.milestones = []
        XCTAssertNil(calendar.nextReset)
    }

    func testAvailabilityTimelineOverlaysMultiAccountResetsAndSwitchPoint() {
        let primary = ManagedAccountProfile(
            id: "acct-1",
            provider: .codex,
            alias: "主力号",
            tone: .blue,
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "codex",
                    fiveHour: AccountWindowSnapshot(remainingPercent: 40, resetsAt: baseNow.addingTimeInterval(2 * 3600), observedAt: baseNow),
                    weekly: AccountWindowSnapshot(remainingPercent: 80, resetsAt: baseNow.addingTimeInterval(4 * 86400), observedAt: baseNow)
                )
            ]
        )
        let backup = ManagedAccountProfile(
            id: "acct-2",
            provider: .codex,
            alias: "备用号",
            tone: .teal,
            pools: [
                AccountQuotaPoolSnapshot(
                    id: "codex",
                    fiveHour: AccountWindowSnapshot(remainingPercent: 90, resetsAt: baseNow.addingTimeInterval(3 * 3600), observedAt: baseNow),
                    weekly: AccountWindowSnapshot(remainingPercent: 60, resetsAt: baseNow.addingTimeInterval(10 * 3600), observedAt: baseNow)
                )
            ]
        )
        let resolved = MultiAccountAdvisorEngine.resolveAccounts(profiles: [primary, backup], activeAccountID: "acct-1", now: baseNow)
        let rec = MultiAccountAdvisorEngine.recommend(
            provider: .codex,
            accounts: resolved,
            recentSwitches: [],
            preferences: MultiAccountPreferences(strategy: .preventWaste),
            now: baseNow
        )!

        let timeline = AvailabilityTimelineEngine.build(
            codexQuota: CodexWorkspaceQuota(now: baseNow),
            codexConnected: true,
            antigravityConnected: false,
            claudeCodeConnected: false,
            accounts: [],
            visibleSources: [.codex],
            multiAccounts: resolved,
            switchRecommendations: [rec],
            now: baseNow
        )

        XCTAssertTrue(timeline.milestones.contains { $0.isSwitchPoint && $0.accountAlias == "备用号" })
        XCTAssertTrue(timeline.milestones.contains { !$0.isSwitchPoint && $0.accountAlias == "备用号" && $0.windowLabel == "7d 周重置" })
    }
}
