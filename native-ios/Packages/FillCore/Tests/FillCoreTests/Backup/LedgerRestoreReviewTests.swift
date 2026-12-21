import Foundation
import XCTest
@testable import FillCore

final class LedgerRestoreReviewTests: XCTestCase {
    func testReviewUsesRecordIDsAndKeepsCurrenciesAndBillingSeparate() throws {
        let name = "工作"
        let first = Account(id: 1, name: name, monthlyCost: 12.30, currency: .cny,
                            renewAt: "2027-01-01T20:01:00Z")
        let second = Account(id: 2, name: name, monthlyCost: 6.20, currency: .cny)
        let other = Account(id: 3, name: "另一个", provider: "gemini", monthlyCost: 20, currency: .usd)
        let pay = Account(id: 4, name: "用量", billing: .payg, monthlyCost: 90, currency: .cny)
        let credit = Account(id: 5, name: "充值", billing: .balance, monthlyCost: 185, currency: .jpy, balance: 15)
        var changed = first
        changed.monthlyCost = 13
        changed.renewAt = "2027-01-02T20:01:00Z"
        var before = Backup(accounts: [other, changed, second, Account(id: 6, name: name)])
        before.settings.remindHours = 91
        let target = Backup(accounts: [first, second, pay, credit, other])
        let result = LedgerRestoreReview(current: before, candidate: target)
        XCTAssertEqual(result.subscriptionCount, 3)
        XCTAssertEqual(result.fees.map(\.currency), [.cny, .usd])
        XCTAssertEqual(result.fees.map(\.monthlyAmount), [18.5, 20])
        XCTAssertEqual(result.rows.map(\.id), [6, 1, 4, 5, 2, 3])
        XCTAssertEqual(result.rows.map(\.change), [.remove, .modify, .add, .add, .keep, .keep])
        let row = try XCTUnwrap(result.rows.first { $0.id == 1 })
        XCTAssertEqual(row.before?.renewal, DateCodec.date(changed.renewAt))
        XCTAssertEqual(row.after?.renewal, DateCodec.date(first.renewAt))
        XCTAssertEqual(result.rows.first { $0.id == 5 }?.after?.balance, 15)
        XCTAssertEqual(result.providers, ["chatgpt", "gemini"])
        XCTAssertEqual(result.settings, [.reminders])
    }

    func testUnreadableBaselineIsNotAnEmptyAccountAndNotesNeverEnterDisplayData() throws {
        let a = Account(id: 7, name: "家用", note: "not-for-display")
        var b = a
        b.note = "other-private-text"
        let imported = Backup(accounts: [a])
        let review = LedgerRestoreReview(current: nil, candidate: imported)
        XCTAssertEqual(review.rows.map(\.change), [.uncompared])
        XCTAssertNil(review.rows.first?.before)
        XCTAssertTrue(review.settings.isEmpty)
        XCTAssertFalse(String(reflecting: review).contains(a.note))
        let compared = LedgerRestoreReview(current: Backup(accounts: [b]), candidate: imported)
        XCTAssertEqual(compared.rows.first?.change, .modify)
        XCTAssertTrue(compared.rows.first?.otherDetailsChanged == true)
        XCTAssertFalse(String(reflecting: compared).contains(b.note))
        XCTAssertEqual(LedgerRestoreReview(current: imported, candidate: Backup()).providers, [])
    }

    func testSubscriptionTotalsAreExactAndOutOfRangeAmountsAreNotZero() {
        var a = Account(id: 1, name: "A", monthlyCost: 0.1)
        let b = Account(id: 2, name: "B", monthlyCost: 0.2)
        XCTAssertEqual(LedgerRestoreReview(current: nil, candidate: .init(accounts: [a, b])).fees.first?.monthlyAmount, 0.3)
        a.monthlyCost = .greatestFiniteMagnitude
        let large = LedgerRestoreReview(current: nil, candidate: .init(accounts: [a, b]))
        XCTAssertEqual(large.fees.count, 1)
        XCTAssertNil(large.fees.first?.monthlyAmount)
    }
}
