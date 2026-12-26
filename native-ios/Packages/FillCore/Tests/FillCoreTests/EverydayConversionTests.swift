import XCTest
@testable import FillCore

final class EverydayConversionTests: XCTestCase {
    func testTokensAndAPIUseDifferentReferences() {
        let tokens = EverydayConversionPool.items(for: .tokens(350_000), english: false)
        XCTAssertEqual(tokens.map(\.assetName), ["conversion-book", "conversion-notebook"])
        XCTAssertTrue(tokens.first?.headline.contains("14 本") == true)
        let usd = EverydayConversionPool.items(for: .apiUSD(81), english: true)
        XCTAssertEqual(usd.map(\.id), ["coffee", "ramen", "movie", "tea"])
        XCTAssertTrue(usd.first?.headline.contains("18 lattes") == true)
        XCTAssertFalse(WarReportOptions(period: .year(2026)).showEverydayComparison)
    }

    func testSmallAndMissingValuesNeverBecomeMisleadingZeroes() {
        XCTAssertTrue(EverydayConversionPool.items(for: .tokens(0), english: false).isEmpty)
        for value in [Double.nan, .infinity, -1, 0] {
            XCTAssertTrue(EverydayConversionPool.items(for: .apiUSD(value), english: true).isEmpty)
        }
        let large = EverydayConversionPool.items(for: .tokens(.max), english: true)
        XCTAssertEqual(large.count, 2)
        XCTAssertFalse(large.contains { $0.headline.contains("万") || $0.headline.contains("亿") })
    }
}
