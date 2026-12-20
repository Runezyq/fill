import XCTest
@testable import TokenfieldCore

final class UsageCloudLayoutTests: XCTestCase {
    private func model(_ n: Int, seed: Int = 3, unknown: Bool = false) -> UsageTrend {
        let now = Date()
        let counts = Dictionary(uniqueKeysWithValues:(1...n).map { ("tool-\($0)", Int64(1+($0 * (17+seed)) % 53)) })
        var estimates: [String: GitHubCardSourceEstimate] = [:]
        if !unknown {
            for (id, count) in counts {
                estimates["bridge:" + id] = .init(usd: Double(54-count)/750, pricedTokens: count)
            }
        }
        return UsageTrend(records:[.init(date:DateCodec.day(now),thirdParty:counts,sourceEstimates:estimates)],through:now)
    }

    func testChangingRankDoesNotExchangeTheTwoAgents() {
        let trend = model(2)
        let size = CGSize(width:475,height:230)
        let initial = UsageCloudLayout.place(trend.sources, by:.tokens, in:size)
        let priced = UsageCloudLayout.place(trend.rankedSources(for:.apiValue), by:.apiValue, in:size, previous:initial)
        XCTAssertEqual(initial.map(\.id), priced.map(\.id))
        XCTAssertGreaterThan(initial[0].radius, initial[1].radius)
        XCTAssertLessThan(priced[0].radius, priced[1].radius)
        XCTAssertGreaterThan((initial[0].center.x-initial[1].center.x)*(priced[0].center.x-priced[1].center.x), 0)
    }

    func testCostSourceMissingDoesNotCreateAnArtificialCircle() {
        let empty = model(4,unknown:true)
        XCTAssertEqual(UsageCloudLayout.place(empty.sources,by:.apiValue,in:CGSize(width:420,height:230)),[])
        XCTAssertEqual(UsageCloudLayout.place(empty.sources,by:.tokens,in:.zero),[])
    }

    func testSettledLayoutFitsInCompactAndWidePanelsAcrossReorders() {
        for size in [CGSize(width:265,height:190), CGSize(width:435,height:246), CGSize(width:735,height:250)] {
            var previous = [UsageCloudLayout.Placement]()
            for n in [1,2,3,4,7,8,11,6,5,2,9,1] {
                let trend = model(n,seed:n)
                for measure in UsageTrend.Measure.allCases {
                    let items = trend.rankedSources(for:measure)
                    let keep = items.last!.id
                    let points = UsageCloudLayout.place(items,by:measure,in:size,previous:previous,selected:keep)
                    XCTAssertEqual(points.count,min(8,n))
                    XCTAssertEqual(Set(points.map(\.id)).count, points.count)
                    XCTAssertTrue(points.contains { $0.id == keep })
                    for (index,item) in points.enumerated() {
                        XCTAssertGreaterThan(item.radius,0)
                        XCTAssertGreaterThanOrEqual(item.center.x-item.radius,0)
                        XCTAssertGreaterThanOrEqual(item.center.y-item.radius,0)
                        XCTAssertLessThanOrEqual(item.center.x+item.radius,size.width)
                        XCTAssertLessThanOrEqual(item.center.y+item.radius,size.height)
                        for other in points.prefix(index) {
                            XCTAssertGreaterThan(hypot(item.center.x-other.center.x,item.center.y-other.center.y),item.radius+other.radius)
                        }
                    }
                    previous=points
                }
            }
        }
    }

    func testWindowResizeAndPinnedSourceInvalidateHistory() {
        let sources = model(10).sources
        var history = UsageCloudLayout.History()
        let large = CGSize(width: 520, height: 248)
        _ = history.layout(sources, by: .tokens, days: 30, in: large)
        let pin = sources.last!.id
        let result = history.layout(sources, by: .tokens, days: 30, in: large, selected: pin)
        XCTAssertTrue(result.contains { $0.id == pin })
        let small = history.layout(sources, by: .tokens, days: 30, in: .init(width: 270, height: 185), selected: pin)
        XCTAssertTrue(small.allSatisfy { $0.center.x + $0.radius <= 270 && $0.center.y + $0.radius <= 185 })
        XCTAssertEqual(history.layout([], by: .tokens, days: 30, in: large), [])
        XCTAssertFalse(history.layout(sources, by: .tokens, days: 30, in: large).contains { $0.id == pin })
    }

    func testReturningToSameTimeSpanRestoresEveryCenterAndSize() {
        let size = CGSize(width: 462, height: 226)
        var history = UsageCloudLayout.History()
        func render(days: Int, trend: UsageTrend, measure: UsageTrend.Measure) -> [UsageCloudLayout.Placement] {
            history.layout(trend.rankedSources(for: measure), by: measure, days: days, in: size)
        }
        let original = model(5)
        let first = render(days: 30, trend: original, measure: .tokens)
        let priced = render(days: 30, trend: original, measure: .apiValue)
        _ = render(days: 7, trend: model(3, seed: 7), measure: .apiValue)
        _ = render(days: 90, trend: model(7, seed: 23), measure: .apiValue)
        XCTAssertEqual(render(days: 30, trend: original, measure: .apiValue), priced)
        XCTAssertEqual(render(days: 30, trend: original, measure: .tokens), first)
        XCTAssertNotEqual(render(days: 30, trend: model(5, seed: 14), measure: .tokens), first)
    }
}
