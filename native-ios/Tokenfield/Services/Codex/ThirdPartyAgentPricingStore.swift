#if os(macOS)
import Foundation
import Observation
import TokenfieldCore

@MainActor
@Observable
final class ThirdPartyAgentPricingStore {
    private static let storageKey = "third-party-agent.pricing.v1"

    private(set) var configs: [String: ThirdPartyAgentPricingConfig]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String: ThirdPartyAgentPricingConfig].self, from: data) {
            self.configs = decoded
        } else {
            self.configs = [:]
        }
    }

    func config(for agentID: String) -> ThirdPartyAgentPricingConfig {
        configs[agentID] ?? .auto
    }

    func setConfig(_ config: ThirdPartyAgentPricingConfig, for agentID: String) {
        if config.mode == .auto {
            configs.removeValue(forKey: agentID)
        } else {
            configs[agentID] = config
        }
        persist()
        onChange?()
    }

    func clearConfig(for agentID: String) {
        guard configs.removeValue(forKey: agentID) != nil else { return }
        persist()
        onChange?()
    }

    func resolveDayCost(
        usage: AgentBridgeReport.DailyUsage,
        report: AgentBridgeReport,
        catalog: Catalog,
        settings: AppSettings
    ) -> ResolvedAgentDayCost? {
        AgentCostResolver.resolve(
            usage: usage,
            report: report,
            userConfig: configs[report.id],
            catalog: catalog,
            settings: settings
        )
    }

    func pricingSummaryLabel(
        for agentID: String,
        report: AgentBridgeReport?,
        catalog: Catalog
    ) -> String {
        let cfg = config(for: agentID)
        switch cfg.mode {
        case .preset:
            if let id = cfg.presetModelID, let preset = BuiltInAgentModelCatalog.preset(id: id, catalog: catalog) {
                return preset.displayName
            }
            return "内置模型"
        case .custom:
            if let name = cfg.customModelName, !name.isEmpty {
                return name
            }
            return "自定义单价"
        case .auto:
            if let hint = report?.pricing {
                return hint.model ?? "桥接内置单价"
            }
            if let latestModel = report?.dailyUsage.first?.model,
               let matched = BuiltInAgentModelCatalog.match(modelName: latestModel, agentID: agentID, catalog: catalog) {
                return "自动 · \(matched.displayName)"
            }
            if let fallback = BuiltInAgentModelCatalog.match(modelName: nil, agentID: agentID, catalog: catalog) {
                return "自动 · \(fallback.displayName)"
            }
            return "未设单价"
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(configs) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
#endif
