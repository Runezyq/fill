import Foundation
import XCTest
@testable import Tokenfield

final class OrganizationUsageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1794736800)

    func testOpenAICostsPaginatesAndKeepsCurrenciesSeparate() async throws {
        let client = OrganizationUsageClient { request in
            XCTAssertEqual(request.url?.host, "api.openai.com")
            XCTAssertEqual(request.url?.path, "/v1/organization/costs")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-admin-fixture")
            let next = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value
            let value = next == nil
                ? #"{"data":[{"results":[{"amount":{"currency":"usd","value":1.25}},{"amount":{"currency":"eur","value":2}}]}],"has_more":true,"next_page":"cursor"}"#
                : #"{"data":[{"results":[{"amount":{"currency":"USD","value":0.5}}]}],"has_more":false}"#
            return (Data(value.utf8), 200)
        }
        let summary = try await client.fetch(.openAI, key: "sk-admin-fixture", now: now)
        XCTAssertEqual(summary.costs, ["USD": Decimal(string: "1.75")!, "EUR": 2])
        XCTAssertNil(summary.through)
    }

    func testAnthropicCostsUseCentsAndAnExplicitFreshnessTimestamp() async throws {
        let client = OrganizationUsageClient { request in
            XCTAssertEqual(request.url?.host, "api.anthropic.com")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-ant-admin-fixture")
            XCTAssertNotNil(request.value(forHTTPHeaderField: "anthropic-beta"))
            return (Data(#"{"data":[{"cost":{"amount":"41280.000000","currency":"USD"}}],"has_more":false,"data_refreshed_at":"2026-11-14T00:00:00Z"}"#.utf8), 200)
        }
        let summary = try await client.fetch(.anthropic, key: "sk-ant-admin-fixture", now: now)
        XCTAssertEqual(summary.costs["USD"], Decimal(string: "412.80"))
        XCTAssertNotNil(summary.through)
    }
}
