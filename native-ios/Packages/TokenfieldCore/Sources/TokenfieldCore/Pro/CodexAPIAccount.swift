import Foundation

/// Metadata only. Login material is owned by the opt-in account helper.
public struct CodexAPIAccount: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let providerID: String
    public let name: String
    public let source: String
    public let endpointHost: String?

    public var billingRoute: CodexBillingRoute? {
        CodexBillingRoute(id: id, provider: providerID, name: name, scope: source == "external" ? .provider : .managedAccount)
    }
}

public struct CCSwitchCodexCandidate: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let endpointHost: String
    public let isCurrent: Bool
    /// Missing in older helper snapshots, which included only API candidates.
    public let kind: String?
    public var requiresLogin: Bool { kind == "openai" }
    public var importsKey: Bool { kind == nil || kind == "api" }
}

public enum CodexAPIForm {
    public static func validEndpoint(_ text: String) -> Bool {
        guard text.utf8.count <= 512, !text.contains(where: \.isWhitespace),
              !text.contains("\\"), !text.contains("%"), !text.lowercased().contains("sk-"),
              let parts = URLComponents(string: text), let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.url != nil, parts.port.map({ (1...65535).contains($0) }) != false else { return false }
        return parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host))
    }

    public static func validModel(_ text: String) -> Bool {
        validLabel(text, maximum: 120)
            && text.range(of: #"^[A-Za-z0-9][A-Za-z0-9_./:+\-]{0,119}$"#, options: .regularExpression) != nil
    }

    public static func validLabel(_ text: String, maximum: Int = 60) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= maximum
            && !text.lowercased().contains("sk-") && !text.contains("@")
            && !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }
}
