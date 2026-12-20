import Foundation
import XCTest
@testable import TokenfieldCore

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
        XCTAssertFalse(request.id.hasPrefix("tokenfield."))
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
}
