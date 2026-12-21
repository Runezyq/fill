import Foundation
import XCTest
@testable import FillCore

final class CodexSpeedTests: XCTestCase {
    private let model = "gpt-6.3-astra"
    private let id = UUID().uuidString.lowercased()
    private let stamp = "2026-12-20T08:30:00Z"
    private var modelFile: Data {
        Data(#"{"models":[{"slug":"gpt-6.3-astra","service_tiers":[{"id":"priority","description":"2x speed, increased usage"},{"id":"ultrafast","description":"Up to 5x speed"}]},{"slug":"gpt-6.1-terra","service_tiers":[{"id":"priority","description":"1.5x speed"}]}]}"#.utf8)
    }
    private func fixture(_ type: String, _ fields: String) -> String {
        #"{"timestamp":"\#(stamp)","type":"\#(type)","payload":{\#(fields)}}"# + "\n"
    }
    private func turn(_ tier: String) -> String {
        fixture("turn_context", #""model":"\#(model)","service_tier":"\#(tier)""#)
    }
    private func read(_ log: String, preference: String? = nil, model: String? = nil,
                      provider: String = "openai") -> CodexSpeed? {
        let slug = model ?? self.model
        return CodexSpeedCatalog(modelFile).resolve(model: slug, provider: provider,
            observed: CodexSpeedCatalog.evidence(in: Data(log.utf8), thread: id, model: slug), preference: preference)
    }
    func testResponseBeatsContextAndPreference() {
        let log = turn("ultrafast") + fixture("token_usage_record", #""service_tier":"priority""#)
        let value = read(log, preference: "standard")
        XCTAssertEqual(value?.origin, .response)
        XCTAssertEqual(value?.label, "Fast 2×")
        XCTAssertEqual(read(turn("standard"), preference: "priority")?.label, "标准 1×")
        XCTAssertEqual(read(turn("ultrafast"))?.label, "Ultrafast 最高 5×")
        XCTAssertEqual(read(turn("ultrafast"))?.origin, .turn)
    }
    func testDefaultsNeverMasqueradeAsDeliveredSpeed() {
        XCTAssertEqual(read("", preference: "fast", model: "gpt-6.1-terra")?.label, "默认 Fast 1.5×")
        XCTAssertEqual(read("", preference: "priority")?.label, "默认 Fast 2×")
        XCTAssertEqual(read("", preference: "priority", model: "new-model")?.label, "默认 Fast")
        XCTAssertNil(read("", preference: "priority", provider: "custom"))
        XCTAssertEqual(read(turn("priority"), provider: "custom")?.label, "Fast")
        XCTAssertNil(read(turn("auto"), preference: "fast"))
        XCTAssertNil(read(fixture("event_msg", #""type":"token_count","rate_limits":{"plan_type":"Pro 500"}"#)))
    }
    func testNoSpeedFromOtherThreadsTextOrPriorTurn() {
        XCTAssertNil(read(turn("priority") + fixture("turn_context", #""model":"gpt-6.3-astra""#)))
        XCTAssertNil(read(turn("priority") + fixture("event_msg", #""type":"task_started""#)))
        XCTAssertNil(read(turn("fast") + fixture("event_msg", #""type":"model_reroute""#)))
        XCTAssertNil(read(turn("fast"), model: "gpt-6.2-sol"))
        XCTAssertNil(read(fixture("turn_context", #""thread_id":"other","service_tier":"fast""#)))
        XCTAssertNil(read(fixture("response_item", #""type":"message","service_tier":"fast""#)))
        XCTAssertNil(read(fixture("event_msg", #""type":"user_message","service_tier":"ultrafast","text":"turn_context""#)))
        XCTAssertNil(read("not-json"))
    }
    func testOnlyUnambiguousSpeedPhrases() {
        XCTAssertEqual(CodexSpeed.speedText("1.5× speed, 2x usage"), "1.5×")
        XCTAssertEqual(CodexSpeed.speedText("最高 4.5 倍速"), "最高 4.5×")
        XCTAssertEqual(CodexSpeed.speedText("5x speed"), "5×")
        for text in ["Pro 500", "5x usage", "2x cost, increased speed", "5", "100x speed", "1.5x faster-billing credits", "5x more usage"] {
            XCTAssertNil(CodexSpeed.speedText(text))
        }
    }
    func testPreferenceIsScoped() {
        func parse(_ text: String) -> String? { CodexSpeedCatalog.preference(Data(text.utf8)) }
        XCTAssertEqual(parse("# top\nservice_tier = 'priority' # hint\n[mcp]"), "priority")
        XCTAssertEqual(parse("service_tier=\"standard\""), "standard")
        XCTAssertNil(parse("[profiles.fast]\nservice_tier='priority'"))
        XCTAssertNil(parse("instructions = '''\nservice_tier = \"fast\"\n'''"))
        XCTAssertNil(parse("service_tier='auto'"))
        XCTAssertNil(parse("service_tier = 'unknown'"))
    }
    private func active() throws -> CodexMonitorSnapshot {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: stamp))
        var acc = CodexTelemetryAccumulator(fileID: id)
        let log = fixture("session_meta", #""id":"\#(id)","model_provider":"openai""#)
                + fixture("event_msg", #""type":"task_started","turn_id":"sample""#)
                + fixture("turn_context", #""model":"\#(model)""#)
        log.split(separator: "\n").forEach { acc.consume(line: Data($0.utf8)) }
        return .init(sessions: [acc.snapshot()], quota: nil, scannedAt: now, warnings: 0, bytesRead: 0)
    }
    func testScopedFilesCacheInvalidationAndDisconnectedState() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("sessions/2026/12/20")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = folder.appendingPathComponent("rollout-timestamp-\(id).jsonl")
        let pref = root.appendingPathComponent("config.toml")
        let menu = root.appendingPathComponent("models_cache.json")
        try Data("service_tier = 'priority'".utf8).write(to: pref)
        try modelFile.write(to: menu)
        let monitor = CodexSpeedMonitor(root: root)
        let snapshot = try active()
        var r = await monitor.readings(for: snapshot, targets: [path])
        XCTAssertEqual(r[id]?.label, "默认 Fast 2×")
        let limited = CodexSpeedMonitor(root: root.appendingPathComponent("sessions"))
        let none = await limited.readings(for: snapshot, targets: [path])
        XCTAssertTrue(none.isEmpty)
        try Data(turn("ultrafast").utf8).write(to: path)
        r = await monitor.readings(for: snapshot, targets: [path])
        XCTAssertEqual(r[id]?.label, "Ultrafast 最高 5×")
        try Data(turn("default").utf8).write(to: path, options: .atomic)
        r = await monitor.readings(for: snapshot, targets: [path])
        XCTAssertEqual(r[id]?.label, "标准 1×")
        try FileManager.default.removeItem(at: menu)
        r = await monitor.readings(for: snapshot, targets: [])
        XCTAssertEqual(r[id]?.label, "默认 Fast")
        let other = root.appendingPathComponent("fake")
        try Data(turn("ultrafast").utf8).write(to: other)
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: other)
        r = await monitor.readings(for: snapshot, targets: [path])
        XCTAssertEqual(r[id]?.origin, .preference)
        try FileManager.default.removeItem(at: pref)
        r = await monitor.readings(for: snapshot, targets: [path])
        XCTAssertTrue(r.isEmpty)
    }
}
