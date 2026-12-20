import Foundation
import XCTest
@testable import TokenfieldCore

final class ModuleRepositoryTests: XCTestCase {
    var root: URL!
    var repository: ModuleRepository!

    override func setUpWithError() throws {
        root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        repository = try ModuleRepository(directory: root.appendingPathComponent("modules"))
    }

    override func tearDownWithError() throws {
        if let root, FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    #if os(macOS)
    func testNewPrivateTmpPathRemainsValidAfterCreatingDirectory() throws {
        let path = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let repo = try ModuleRepository(directory: path)
        _ = try repo.customCards()
        XCTAssertTrue(try repo.enable("spending").contains("usage.meter"))
        try repo.disable("spending")
    }
    #endif

    func testLazyExpansionAndUnrelatedData() throws {
        let modules = root.appendingPathComponent("modules")
        XCTAssertFalse(FileManager.default.fileExists(atPath: modules.path))
        XCTAssertTrue(try repository.enable("activity").contains("tasks"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: modules.path), ["activity.json"])
        let ledger = modules.appendingPathComponent("important.json")
        try Data("unrelated".utf8).write(to: ledger)
        for item in repository.entries {
            let result = try repository.enable(item.id)
            XCTAssertFalse(result.isEmpty)
            XCTAssertEqual(try repository.enable(item.id), result)
            let path = modules.appendingPathComponent(item.id + ".json")
            XCTAssertEqual(try Data(contentsOf: path).count, item.size)
            try Data("old".utf8).write(to: path)
            XCTAssertEqual(try repository.enable(item.id), result)
            try repository.disable(item.id)
            XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
        }
        XCTAssertEqual(try Data(contentsOf: ledger), Data("unrelated".utf8))
        XCTAssertThrowsError(try repository.disable("../backup"))
        XCTAssertThrowsError(try repository.enable("missing"))
        XCTAssertTrue(try repository.enable("accounts").contains("handoff"))
    }

    func testCorruptArchiveCannotActivateModule() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let pack = root.appendingPathComponent("fake.zip")
        try Data(repeating: 0x22, count: 1024).write(to: pack)
        let index = root.appendingPathComponent("index.json")
        try Data(#"[{"id":"one","title":"x","detail":"y","symbol":"s","size":42,"offset":35,"length":15,"checksum":"bad"}]"#.utf8).write(to: index)
        let store = try ModuleRepository(directory: root.appendingPathComponent("fake"), index: index, pack: pack)
        XCTAssertThrowsError(try store.enable("one"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("fake/one.json").path))
    }

    func testOnlyDeclarativeExtensionsAndNoOverwrite() throws {
        let raw = #"{"version":1,"id":"local-daily","title":"今日","metrics":["todayTokens","apiCost"]}"#
        let module = try DashboardExtension.parse(Data(raw.utf8))
        XCTAssertTrue(try repository.customCards().isEmpty)
        try repository.install(module)
        XCTAssertThrowsError(try repository.install(module))
        XCTAssertEqual(try repository.customCards(), [module])
        for change in ["../file", "activity", "local-..", "local-a/b", "local-a\n", "local--a"] {
            XCTAssertThrowsError(try DashboardExtension.parse(Data(raw.replacingOccurrences(of: "local-daily", with: change).utf8)))
        }
        for change in ["\"launch\"", "\"apiCost\"", "\"todayTokens\",\"enabled\":true", "\"apiCost\"],\"script\":["] {
            XCTAssertThrowsError(try DashboardExtension.parse(Data(raw.replacingOccurrences(of: "\"todayTokens\"", with: change).utf8)))
        }
        XCTAssertThrowsError(try DashboardExtension.parse(Data(repeating: 0x20, count: 16_385)))
        try repository.remove(module)
        XCTAssertTrue(try repository.customCards().isEmpty)
    }

    func testRefuseLinkedOrReplacedFiles() throws {
        _ = try repository.enable("activity")
        let file = root.appendingPathComponent("modules/activity.json")
        let target = root.appendingPathComponent("untouched")
        try Data("keep".utf8).write(to: target)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        XCTAssertThrowsError(try repository.enable("activity"))
        XCTAssertThrowsError(try repository.disable("activity"))
        XCTAssertEqual(try Data(contentsOf: target), Data("keep".utf8))
        let module = try DashboardExtension.parse(Data(#"{"version":1,"id":"local-a","title":"A","metrics":["activeDays"]}"#.utf8))
        try repository.install(module)
        try Data("changed".utf8).write(to: root.appendingPathComponent("modules/local-a.json"))
        XCTAssertThrowsError(try repository.remove(module))
    }
}
