import Foundation
import XCTest
@testable import FillCore

final class ProfileCardLayoutTests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func sample(_ records: [GitHubCardDailyRecord], options: GitHubCardRenderOptions) -> GitHubCardSummary {
        GitHubCardAggregator.summarize(
            records: records, settings: AppSettings(usdRate: 7.1, displayCurrency: .usd),
            options: options, now: calendar.date(from: DateComponents(year: 2026, month: 12, day: 21))!,
            calendar: calendar
        )
    }

    func testNonzeroShareIsNeverDisplayedAsZeroAndTopIsNotRoundedTo100() {
        let options = GitHubCardRenderOptions(hideZeroSources: true, showAPIValue: false)
        let summary = sample([.init(date: "2026-12-20", codex: 99_999, antigravity: 1)], options: options)
        let svg = GitHubCardSVGRenderer.renderStatsCard(summary: summary, theme: .light, options: options)
        XCTAssertTrue(svg.contains("&lt;1%"))
        XCTAssertTrue(svg.contains("&gt;99%"))
        XCTAssertFalse(svg.contains(">0%</text>"))
        XCTAssertFalse(svg.contains(">100%</text>"))
        XCTAssertTrue(svg.contains("<desc>"))
    }

    func testLargeToolListKeepsEqualDimensionsAndDoesNotRevealAliases() throws {
        let privateLabel = "private-workspace"
        let agents = (1...6).map { GitHubCardThirdPartyAgent(id: "bridge-\($0)", displayName: privateLabel) }
        let options = GitHubCardRenderOptions(availableThirdPartyAgents: agents, windowDays: 30, showAPIValue: false)
        let summary = sample([.init(date: "2026-12-21", codex: 1_000, thirdParty: ["bridge-3": 7], estimatedCostUSD: 234.56)], options: options)
        for theme in GitHubCardTheme.allCases {
            let stats = GitHubCardSVGRenderer.renderStatsCard(summary: summary, theme: theme, options: options)
            let daily = GitHubCardSVGRenderer.renderDailyCard(summary: summary, theme: theme, options: options)
            let frame = try XCTUnwrap(stats.range(of: #"viewBox="0 0 500 [0-9]+""#, options: .regularExpression))
            XCTAssertTrue(daily.contains(stats[frame]))
            XCTAssertTrue(stats.contains("第三方工具 6"))
            for svg in [stats, daily] {
                for text in [privateLabel, "bridge-3", "234.56", "估值", "href=", "<script", "本地生成"] {
                    XCTAssertFalse(svg.contains(text), text)
                }
            }
        }
    }

    func testAnEmptyPeriodHasNoInventedActivityOrToolRanking() {
        let options = GitHubCardRenderOptions(hideZeroSources: true, windowDays: 7, showAPIValue: true)
        let summary = sample([], options: options)
        for svg in [GitHubCardSVGRenderer.renderStatsCard(summary: summary, theme: .light, options: options),
                    GitHubCardSVGRenderer.renderDailyCard(summary: summary, theme: .dark, options: options)] {
            XCTAssertTrue(svg.contains("暂无用量记录"))
            XCTAssertFalse(svg.contains("Claude Code"))
            XCTAssertFalse(svg.contains("$0.00"))
        }
    }

    func testDaysWithoutUsageHaveZeroHeightInBars() {
        let options = GitHubCardRenderOptions(windowDays: 7, dailyChartStyle: .bars)
        let summary = sample([.init(date: "2026-12-19", codex: 3_001)], options: options)
        let svg = GitHubCardSVGRenderer.renderDailyCard(summary: summary, theme: .dark, options: options)
        XCTAssertEqual(svg.components(separatedBy: "data-day=").count - 1, 7)
        XCTAssertNotNil(svg.range(of: #"data-day="2026-12-21"[^>]+height="0(\.0+)?""#, options: .regularExpression))
        XCTAssertTrue(svg.contains("3,001"))
    }

    func testCrossfadeCanNeverKeepHiddenMoneyToolsOrDatesOnScreen() {
        let previous = GitHubCardRenderOptions(windowDays: 30, showAPIValue: true, dailyChartStyle: .bars)
        var next = previous
        next.theme = .christmas
        next.language = .en
        next.dailyChartStyle = .heatmap
        XCTAssertTrue(next.canCrossfade(from: previous))
        next.showAPIValue = false
        XCTAssertFalse(next.canCrossfade(from: previous))
        next = previous
        next.visibleSources = [.codex]
        XCTAssertFalse(next.canCrossfade(from: previous))
        next = previous
        next.hiddenThirdPartySourceIDs = ["editor"]
        XCTAssertFalse(next.canCrossfade(from: previous))
        next = previous
        next.windowDays = 7
        XCTAssertFalse(next.canCrossfade(from: previous))
        next = previous
        next.allHistory = false
        XCTAssertFalse(next.canCrossfade(from: previous))
    }

    func testProfileMarkupIsResponsiveAndOnlyEmbedsThePreviewedCards() {
        let snippet = GitHubCardReadmeSnippet.self
        let legacy = snippet.markdown(repository: "private-workspace --> <script>")
        XCTAssertFalse(legacy.contains("private-workspace"))
        XCTAssertFalse(legacy.contains("script"))
        let pair = snippet.profileMarkdown()
        XCTAssertEqual(pair.components(separatedBy: "<picture>").count - 1, 2)
        XCTAssertEqual(pair.components(separatedBy: "width=\"400\"").count - 1, 2)
        XCTAssertTrue(pair.contains("单日峰值"))
        for layout in [GitHubCardReadmeSnippet.Layout.totals, .daily] {
            let single = snippet.profileMarkdown(layout: layout, language: .en)
            let file = layout == .totals ? "stats" : "daily"
            XCTAssertTrue(single.contains("fill/\(file)-dark.svg"))
            XCTAssertTrue(single.contains("fill/\(file).svg"))
            XCTAssertTrue(single.contains("width=\"500\""))
            XCTAssertEqual(single.components(separatedBy: "<picture>").count - 1, 1)
            XCTAssertFalse(single.contains(layout == .totals ? "daily" : "stats"))
            XCTAssertFalse(single.contains("单日峰值"))
        }
    }

    func testOneToolKeepsAllTimeTotalSeparateFromRecentEmptyPeriod() {
        let options = GitHubCardRenderOptions(hideZeroSources: true, windowDays: 7, showAPIValue: false, allHistory: true)
        let summary = sample([.init(date: "2026-12-01", codex: 400)], options: options)
        let svg = GitHubCardSVGRenderer.renderStatsCard(summary: summary, theme: .light, options: options)
        XCTAssertTrue(svg.contains(">400</text>"))
        XCTAssertTrue(svg.contains("近 7 天暂无用量记录"))
        XCTAssertFalse(svg.contains(">100%</text>"))
    }
}
