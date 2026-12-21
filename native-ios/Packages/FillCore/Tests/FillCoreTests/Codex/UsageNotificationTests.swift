import Foundation
import XCTest
@testable import FillCore

final class UsageNotificationTests: XCTestCase {
    private func notice(_ id: String = "api/private/A", _ amount: String = "$10") -> SharedUsageNotice {
        SharedUsageNotice(id: id, text: "private title", shortText: "API \(amount)")
    }

    func testAdmissionPrivacyRetryAndRestart() throws {
        var queue = UsageNotificationOutbox()
        queue.replace(with: [notice(), notice()])
        XCTAssertNil(queue.begin(authorized: false, awake: true))
        XCTAssertNil(queue.begin(authorized: true, awake: false))
        let request = try XCTUnwrap(queue.begin(authorized: true, awake: true))
        XCTAssertFalse((request.id + request.title + request.body).contains("private"))
        XCTAssertFalse(request.id.hasPrefix("fill."))
        XCTAssertNil(queue.begin(authorized: true, awake: true))
        queue.replace(with: [notice("api/private/A", "$20")])
        queue.finish(request, accepted: false)
        let updated = try XCTUnwrap(queue.begin(authorized: true, awake: true))
        XCTAssertEqual(request.id, updated.id)
        XCTAssertTrue(updated.body.contains("$20"))
        queue.finish(updated, accepted: true)
        queue = UsageNotificationOutbox(accepted: queue.accepted)
        queue.replace(with: [notice()])
        XCTAssertFalse(queue.hasWork)
        queue.replace(with: [notice("api/private/B"), notice("agy/scope/week")])
        let other = try XCTUnwrap(queue.begin(authorized: true, awake: true))
        XCTAssertNotEqual(other.id, request.id)
        queue.finish(other, accepted: true)
        let weekly = try XCTUnwrap(queue.begin(authorized: true, awake: true))
        XCTAssertTrue(weekly.title.contains("Antigravity"))
    }

    func testDismissWhileWaitingOrDelivering() throws {
        var queue = UsageNotificationOutbox()
        queue.replace(with: [notice()])
        queue.replace(with: [])
        XCTAssertNil(queue.begin(authorized: true, awake: true))
        queue.replace(with: [notice()])
        let first = try XCTUnwrap(queue.begin(authorized: true, awake: true))
        queue.replace(with: [notice("api/other")])
        queue.finish(first, accepted: true)
        XCTAssertTrue(queue.hasWork)
        let second = try XCTUnwrap(queue.begin(authorized: true, awake: true))
        queue.finish(first, accepted: false)
        XCTAssertNil(queue.begin(authorized: true, awake: true))
        queue.finish(second, accepted: true)
        XCTAssertEqual(queue.accepted.count, 2)
    }

    func testFailedDeliveryDoesNotBlockAnotherThreshold() throws {
        let start = Date(timeIntervalSince1970: 1_000)
        var queue = UsageNotificationOutbox()
        queue.replace(with: [notice("api/a")])
        let failed = try XCTUnwrap(queue.begin(authorized: true, awake: true, at: start))
        queue.retry(failed, at: start)
        XCTAssertEqual(queue.delay(at: start), 1)
        XCTAssertNil(queue.begin(authorized: true, awake: true, at: start))
        queue.replace(with: [notice("api/a", "$21"), notice("agy/other")])
        XCTAssertEqual(queue.delay(at: start), 0)
        let other = try XCTUnwrap(queue.begin(authorized: true, awake: true, at: start))
        XCTAssertNotEqual(failed.id, other.id)
        queue.finish(other, accepted: true)
        let wake = start.addingTimeInterval(1)
        XCTAssertNil(queue.begin(authorized: true, awake: false, at: wake))
        let next = try XCTUnwrap(queue.begin(authorized: true, awake: true, at: wake))
        XCTAssertTrue(next.body.contains("$21"))
        queue.retry(next, at: wake)
        XCTAssertEqual(queue.delay(at: wake), 2)
        queue.replace(with: [])
        XCTAssertNil(queue.delay(at: wake))
        queue.replace(with: [notice("api/a")])
        XCTAssertEqual(queue.delay(at: wake), 0)
    }

    func testRemovedInFlightNoticeIsNotResurrectedByRetry() throws {
        var queue = UsageNotificationOutbox()
        queue.replace(with: [notice("api/a")])
        let item = try XCTUnwrap(queue.begin(authorized: true, awake: true))
        queue.replace(with: [])
        queue.retry(item, at: Date())
        XCTAssertFalse(queue.hasWork)
    }
}
