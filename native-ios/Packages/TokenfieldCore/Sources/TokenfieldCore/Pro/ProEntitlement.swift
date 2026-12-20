import Foundation

/// Subscription / license tier for Fill 2.5+ commercialization.
/// All 2.0 single-machine features remain permanently free and never gate on this type.
public enum ProPlanTier: String, Codable, Equatable, Sendable, CaseIterable {
    case free
    case proMonthly
    case proYearly
    case proLifetime2x

    public var isPro: Bool {
        self != .free
    }

    public var displayName: String {
        switch self {
        case .free: return "免费版"
        case .proMonthly: return "Pro 月付"
        case .proYearly: return "Pro 年付"
        case .proLifetime2x: return "Pro 2.x 买断"
        }
    }

    public var priceTagRMB: String {
        switch self {
        case .free: return "¥0"
        case .proMonthly: return "¥15 / 月"
        case .proYearly: return "¥88 / 年"
        case .proLifetime2x: return "¥198 买断"
        }
    }

    public var subtitle: String {
        switch self {
        case .free: return "单机监控、双弧额度、防浪费提醒与基础账本永久免费"
        case .proMonthly: return "零门槛按月体验全部 Pro 能力"
        case .proYearly: return "折合 ¥7.3/月，含跨大版本升级（主推）"
        case .proLifetime2x: return "一次买断，永久解锁 2.x 全部 Pro 功能"
        }
    }
}

/// Strictly non-overlapping Pro features introduced in 2.5+.
public enum ProFeature: String, Codable, Equatable, Sendable, CaseIterable {
    case remoteSentinelPush
    case availabilityCalendar
    case subscriptionROIAudit
    case globalQuickSwitcher
    case workDigestExport

    public var title: String {
        switch self {
        case .remoteSentinelPush: return "手机推送哨兵"
        case .availabilityCalendar: return "多工具算力日历"
        case .subscriptionROIAudit: return "订阅 ROI 省钱体检"
        case .globalQuickSwitcher: return "全局速切面板"
        case .workDigestExport: return "每日/每周脱敏复盘导出"
        }
    }

    public var summary: String {
        switch self {
        case .remoteSentinelPush: return "卡在审批、长任务完成或额度恢复时秒推手机（Bark / 飞书 / 钉钉 / 企微）"
        case .availabilityCalendar: return "统一时间轴对比所有 AI 工具余量与重置点，自动推荐此刻主力工具"
        case .subscriptionROIAudit: return "结合真实活跃时长计算单小时成本，标出吃灰订阅帮你省钱"
        case .globalQuickSwitcher: return "快捷键一键列出运行中的 Agent 并秒切对应窗口"
        case .workDigestExport: return "一键导出不含聊天正文的每日/每周 AI 开发工作摘要"
        }
    }
}

public struct ProEntitlementState: Codable, Equatable, Sendable {
    public var tier: ProPlanTier
    public var localPreviewUnlocked: Bool
    public var expiresAt: Date?
    public var licenseKeyHint: String?

    public init(tier: ProPlanTier = .free, localPreviewUnlocked: Bool = true, expiresAt: Date? = nil, licenseKeyHint: String? = nil) {
        self.tier = tier
        self.localPreviewUnlocked = localPreviewUnlocked
        self.expiresAt = expiresAt
        self.licenseKeyHint = licenseKeyHint
    }

    public func isProActive(at now: Date = Date()) -> Bool {
        if localPreviewUnlocked { return true }
        guard tier.isPro else { return false }
        if let expiresAt { return expiresAt > now }
        return true
    }

    public func canUse(_ feature: ProFeature, at now: Date = Date()) -> Bool {
        isProActive(at: now)
    }

    public func statusBadge(at now: Date = Date()) -> String {
        if tier.isPro, isProActive(at: now) { return tier.displayName }
        if localPreviewUnlocked { return "Pro 体验中" }
        return "免费版"
    }
}

public enum ProLicenseValidationError: Error, Equatable, Sendable {
    case invalidFormat
    case unknownTier
    case checksumMismatch

    public var message: String {
        switch self {
        case .invalidFormat: return "激活码格式应为 TFPRO-X-XXXX-XXXX"
        case .unknownTier: return "激活码方案标识无效"
        case .checksumMismatch: return "激活码校验未通过，请检查是否输入有误"
        }
    }
}

/// Offline structural + checksum validator for standalone-store Pro activation keys (`TFPRO-<M|Y|L>-<PAYLOAD>-<CHK>`).
public enum ProLicenseKeyValidator {
    public static func generate(tier: ProPlanTier, payload: String) -> String? {
        let code: String
        switch tier {
        case .free: return nil
        case .proMonthly: code = "M"
        case .proYearly: code = "Y"
        case .proLifetime2x: code = "L"
        }
        let clean = payload.uppercased().filter { $0.isLetter || $0.isNumber }
        guard clean.count == 4 else { return nil }
        let check = checksum(for: "TFPRO-\(code)-\(clean)")
        return "TFPRO-\(code)-\(clean)-\(check)"
    }

    public static func validate(_ raw: String) -> Result<ProPlanTier, ProLicenseValidationError> {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let parts = normalized.split(separator: "-")
        guard parts.count == 4, parts[0] == "TFPRO", parts[1].count == 1, parts[2].count == 4, parts[3].count == 4 else {
            return .failure(.invalidFormat)
        }
        let tier: ProPlanTier
        switch parts[1] {
        case "M": tier = .proMonthly
        case "Y": tier = .proYearly
        case "L": tier = .proLifetime2x
        default: return .failure(.unknownTier)
        }
        let expected = checksum(for: "TFPRO-\(parts[1])-\(parts[2])")
        guard String(parts[3]) == expected else {
            return .failure(.checksumMismatch)
        }
        return .success(tier)
    }

    public static func maskedHint(for raw: String) -> String {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let parts = normalized.split(separator: "-")
        guard parts.count == 4 else { return "TFPRO-****" }
        return "TFPRO-\(parts[1])-****-\(parts[3])"
    }

    private static func checksum(for seed: String) -> String {
        var hash: UInt32 = 2_166_136_261
        for byte in (seed + "|TOKENFIELD28").utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var chars: [Character] = []
        var value = hash
        for _ in 0..<4 {
            chars.append(alphabet[Int(value % UInt32(alphabet.count))])
            value /= UInt32(alphabet.count)
        }
        return String(chars)
    }
}
