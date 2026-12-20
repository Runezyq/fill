import AppKit
import XCTest
@testable import MacQuotaAlertsHarness

@MainActor
final class FillDrawingTests: XCTestCase {
    private func pixels(_ remaining: Double?) throws -> [Int] {
        let mark = FillDrawing.template(remaining)
        XCTAssertTrue(mark.isTemplate)
        XCTAssertEqual(mark.size, NSSize(width: 17, height: 17))
        let image = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(mark.tiffRepresentation)))
        return (0..<image.pixelsHigh).flatMap { y in
            (0..<image.pixelsWide).map { x in
                Int(((image.colorAt(x: x, y: y)?.alphaComponent ?? 0) * 255).rounded())
            }
        }
    }

    func testRisingWaterAddsCoverageAtEveryLevelWithoutMovingTheCup() throws {
        let frames = try [0, 20, 50, 80, 100].map { try pixels(Double($0)) }
        for (a, b) in zip(frames, frames.dropFirst()) {
            XCTAssertLessThan(a.reduce(0, +), b.reduce(0, +))
            XCTAssertEqual(a.count, b.count)
            XCTAssertTrue(zip(a, b).allSatisfy { $0 <= $1 + 2 })
        }
        XCTAssertEqual(frames.first?.first, 0)
    }

    func testUnavailableHasItsOwnSymbolAndInvalidValuesCannotDrawAReading() throws {
        let unavailable = try pixels(nil)
        XCTAssertNotEqual(unavailable, try pixels(0))
        XCTAssertNotEqual(unavailable, try pixels(100))
        for amount in [Double.nan, .infinity, -1, 101] {
            XCTAssertEqual(unavailable, try pixels(amount))
        }
    }
}
