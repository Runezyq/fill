#if os(macOS)
import Foundation
import XCTest
@testable import TokenfieldCore

final class AgentCachePlanTests: XCTestCase {
    private func withCache(_ body: (URL, URL) throws -> Void) throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let dir = base.appendingPathComponent("Cursor/GPUCache", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([1,2,3]).write(to: dir.appendingPathComponent("index"))
        try Data([4,5,6]).write(to: dir.appendingPathComponent("data_0"))
        try body(base, dir)
    }

    func testOnlyConsentedCacheCanMove() throws {
        try withCache { base, dir in
            let plan = try AgentCachePlan(selected: dir, applicationSupport: base)
            XCTAssertEqual(plan.size, 6)
            XCTAssertEqual(plan.count, 2)
            var moved: URL?
            try plan.revalidate(isRunning: { false }, move: { moved = $0 })
            XCTAssertEqual(moved?.path, dir.path)
            XCTAssertThrowsError(try AgentCachePlan(selected: dir.deletingLastPathComponent(), applicationSupport: base))
            XCTAssertThrowsError(try AgentCachePlan(selected: dir, applicationSupport: dir))
            var checks = 0
            XCTAssertThrowsError(try plan.revalidate(isRunning: { checks += 1; return checks == 2 }, move: { _ in XCTFail() }))
        }
    }

    func testNewOrModifiedFileInvalidatesConfirmation() throws {
        try withCache { base, dir in
            let plan = try AgentCachePlan(selected: dir, applicationSupport: base)
            try Data([3]).write(to: dir.appendingPathComponent("index"))
            XCTAssertThrowsError(try plan.revalidate(isRunning: { false }, move: { _ in XCTFail() }))
            let changed = try AgentCachePlan(selected: dir, applicationSupport: base)
            try Data().write(to: dir.appendingPathComponent(".important"))
            XCTAssertThrowsError(try changed.revalidate(isRunning: { false }, move: { _ in XCTFail() }))
            XCTAssertThrowsError(try AgentCachePlan(selected: dir, applicationSupport: base))
        }
    }

    func testLinksAndForeignRootsAreRejected() throws {
        try withCache { base, dir in
            let fm = FileManager.default
            let target = base.appendingPathComponent("private-data")
            try Data([9]).write(to: target)
            try fm.createSymbolicLink(at: dir.appendingPathComponent("data_1"), withDestinationURL: target)
            XCTAssertThrowsError(try AgentCachePlan(selected: dir, applicationSupport: base))
            let other = base.appendingPathComponent("Claude/GPUCache")
            try fm.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: other, withDestinationURL: dir)
            XCTAssertThrowsError(try AgentCachePlan(selected: other, applicationSupport: base))
            let unrelated = base.appendingPathComponent("Other/GPUCache")
            try fm.createDirectory(at: unrelated, withIntermediateDirectories: true)
            try Data([1]).write(to: unrelated.appendingPathComponent("index"))
            XCTAssertThrowsError(try AgentCachePlan(selected: unrelated, applicationSupport: base))
        }
    }
}
#endif
