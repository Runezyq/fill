import Foundation

/// 2.1 Distribution & Auto-Update Readiness Descriptor.
/// Centralizes signing / notarization / Sparkle update channel readiness checks for macOS releases.
public struct AppDistributionReadiness: Equatable, Sendable {
    public let version: String
    public let build: String
    public let architecture: String
    public let isDeveloperIDSigned: Bool
    public let sparkleFeedConfigured: Bool

    public init(
        version: String,
        build: String,
        architecture: String = "arm64",
        isDeveloperIDSigned: Bool,
        sparkleFeedConfigured: Bool
    ) {
        self.version = version
        self.build = build
        self.architecture = architecture
        self.isDeveloperIDSigned = isDeveloperIDSigned
        self.sparkleFeedConfigured = sparkleFeedConfigured
    }

    public var channelSummary: String {
        if isDeveloperIDSigned && sparkleFeedConfigured {
            return "正式签名公证版 · 自动更新已就绪"
        } else if isDeveloperIDSigned {
            return "Developer ID 签名版 · 待配置 Sparkle 更新源"
        } else {
            return "本机签名直装版（纯 Apple 芯片 \(architecture)）· 已预留公证与自动更新接口"
        }
    }
}
