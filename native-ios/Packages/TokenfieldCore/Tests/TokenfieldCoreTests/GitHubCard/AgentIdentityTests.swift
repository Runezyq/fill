import XCTest
import TokenfieldCore

final class AgentIdentityTests: XCTestCase {
    func testLedgerAndLiveIdentifiersPointToTheSameArtwork() {
        for value in ["deepseek-harness", "bridge:deepseek-harness", "external/deepseek_harness", "DeepSeek Harness", "dsh"] {
            XCTAssertEqual(AgentIdentity(source: value)?.asset, "agent-deepseek-harness")
            XCTAssertEqual(AgentIdentity(source: value)?.displayName, "DeepSeek Harness")
        }
        XCTAssertEqual(AgentIdentity(source: "bridge:opencode")?.displayName, "OpenCode")
        XCTAssertEqual(AgentIdentity(source: "external/opencode")?.asset, "agent-opencode")
        XCTAssertEqual(AgentIdentity(source: "antigravity")?.asset, "agent-antigravity")
        XCTAssertEqual(AgentIdentity(source: "claude_code"), AgentIdentity(source: "claudeCode"))
        XCTAssertEqual(AgentIdentity(source: "gemini_cli"), AgentIdentity(source: "geminiCLI"))
        XCTAssertNotEqual(AgentIdentity(source: "deepseek"), AgentIdentity(source: "deepseek-harness"))
        XCTAssertNil(AgentIdentity(source: "bridge:my-codex-proxy"))
    }

    func testEveryKnownBrandHasALocalAsset() throws {
        var base = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { base.deleteLastPathComponent() }
        let assets = base.appendingPathComponent("Tokenfield/Assets.xcassets")
        for agent in AgentIdentity.allCases {
            let resource = assets.appendingPathComponent(agent.asset + ".imageset")
            let data = try Data(contentsOf: resource.appendingPathComponent("Contents.json"))
            let info = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let images = try XCTUnwrap(info["images"] as? [[String: Any]])
            let files = images.compactMap { $0["filename"] as? String }
            XCTAssertFalse(files.isEmpty, agent.displayName)
            for file in files { XCTAssertGreaterThan(try Data(contentsOf: resource.appendingPathComponent(file)).count, 100) }
        }
    }
}
