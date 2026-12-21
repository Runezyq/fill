import Foundation

/// Published speed hints belong to a model and service tier. A billing multiplier,
/// plan name, reasoning effort or observed token throughput is never a speed hint.
public struct CodexSpeed: Equatable, Sendable {
    public enum Origin: Equatable, Sendable { case response, turn, preference }
    public enum Mode: String, Equatable, Sendable {
        case standard = "标准"
        case fast = "Fast"
        case ultrafast = "Ultrafast"

        init?(_ value: String) {
            switch value.lowercased() {
            case "default", "standard": self = .standard
            case "priority", "fast": self = .fast
            case "ultrafast": self = .ultrafast
            default: return nil
            }
        }
    }

    public let mode: Mode
    public let origin: Origin
    public let multiplier: String?

    public var label: String {
        let name = origin == .preference ? "默认 " + mode.rawValue : mode.rawValue
        return name + (multiplier.map { " " + $0 } ?? "")
    }

    public var detail: String {
        let evidence: String
        switch origin {
        case .response: evidence = "最近一笔用量记录注明了服务档位。"
        case .turn: evidence = "本轮会话指定了服务档位，实际执行档位可能变化。"
        case .preference: evidence = "本轮未报告档位，显示本机默认设置，单个会话可能不同。"
        }
        if mode == .standard { return evidence + "标准速度记作 1×。" }
        return evidence + (multiplier == nil
            ? "本机模型目录没有明确倍速。"
            : "倍速来自本机模型目录，实际生成速度和计费另算。")
    }

    static func speedText(_ description: String?) -> String? {
        guard let description, description.utf8.count <= 256 else { return nil }
        let text = description.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        // Match a speed phrase only. Never interpret e.g. "5x usage" as "5x speed".
        let pattern = #"^(?:(up to|最高可达|最高|快至)\s*)?([1-9][0-9]?(?:\.[0-9]{1,2})?)\s*(?:x|×|倍)\s*(?:speed|faster|as fast|速度|速)(?=[,.;，。、]|$)"#
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        let speed = String(text[range])
        guard let number = speed.range(of: #"[0-9]+(?:\.[0-9]+)?"#, options: .regularExpression) else { return nil }
        return (number.lowerBound == speed.startIndex ? "" : "最高 ") + speed[number] + "×"
    }
}

struct CodexSpeedCatalog: Sendable {
    private struct Payload: Decodable {
        struct Model: Decodable {
            struct Tier: Decodable { let id: String?; let description: String? }
            let slug: String?
            let service_tiers: [Tier]?
        }
        let models: [Model]
    }
    private var speed = [String: String]()
    init(_ data: Data?) {
        guard let data, let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return }
        var ambiguous = Set<String>()
        for item in payload.models {
            guard let slug = item.slug?.lowercased(), !slug.isEmpty else { continue }
            for tier in item.service_tiers ?? [] {
                guard let id = tier.id, let mode = CodexSpeed.Mode(id),
                      let text = CodexSpeed.speedText(tier.description) else { continue }
                let key = slug + "/" + mode.rawValue
                if let old = speed[key], old != text { ambiguous.insert(key) }
                speed[key] = text
            }
        }
        for key in ambiguous { speed[key] = nil }
    }

    func resolve(model: String?, provider: String?, observed: Evidence?, preference: String?) -> CodexSpeed? {
        let official = provider?.lowercased() == "openai"
        let value = observed?.tier ?? (official ? preference : nil)
        guard let value, let mode = CodexSpeed.Mode(value) else { return nil }
        let hint = official ? model.flatMap { speed[$0.lowercased() + "/" + mode.rawValue] } : nil
        return .init(mode: mode, origin: observed?.origin ?? .preference,
                     multiplier: mode == .standard ? "1×" : hint)
    }

    /// Only a plain top-level TOML option is a machine preference. A profile,
    /// nested provider block or multiline instruction cannot define it here.
    static func preference(_ data: Data?) -> String? {
        guard let data, let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(whereSeparator: \.isNewline) {
            let row = line.trimmingCharacters(in: .whitespaces)
            if row.isEmpty || row.hasPrefix("#") { continue }
            if row.hasPrefix("[") || row.contains("\"\"\"") || row.contains("'''") { break }
            guard row.hasPrefix("service_tier") else { continue }
            let field = row.split(separator: "#", maxSplits: 1).first?.split(separator: "=", maxSplits: 1)
            guard let field, field.count == 2, field[0].trimmingCharacters(in: .whitespaces) == "service_tier" else { continue }
            let value = field[1].trimmingCharacters(in: .whitespaces)
            guard value.count > 2, let first = value.first, first == value.last, first == "\"" || first == "'" else { return nil }
            let tier = String(value.dropFirst().dropLast())
            return CodexSpeed.Mode(tier) == nil ? nil : tier
        }
        return nil
    }

    struct Evidence: Equatable, Sendable {
        let tier: String
        let origin: CodexSpeed.Origin
    }

    /// Decode just the envelope and service fields. Older turns, tool output,
    /// prompts and quota plan labels must never supply the current tier.
    static func evidence(in data: Data, thread: String, model: String?) -> Evidence? {
        struct Record: Decodable {
            struct Meta: Decodable {
                let type, thread_id, model, service_tier: String?
                struct Info: Decodable { let service_tier: String? }
                let info: Info?
            }
            let type: String
            let thread_id: String?
            let payload: Meta
        }
        let decoder = JSONDecoder()
        var sawResponse = false
        for row in data.split(separator: 10).reversed() {
            let header = String(decoding: row.prefix(168), as: UTF8.self)
            if !["turn_context", "task_started", "turn_started", "token_usage_record", "token_count", "model_reroute"].contains(where: header.contains) { continue }
            // If a new context is truncated or too large to verify, stop here.
            guard row.count <= 65_536, let record = try? decoder.decode(Record.self, from: row) else {
                if header.contains("turn_context") || header.contains("task_started") || header.contains("turn_started") { return nil }
                continue
            }
            let item = record.payload
            guard record.thread_id.map({ $0 == thread }) ?? true, item.thread_id.map({ $0 == thread }) ?? true else { continue }
            let matches = item.model == nil || item.model == model
            switch (record.type, item.type) {
            case ("turn_context", _), ("event_msg", "task_started"), ("event_msg", "turn_started"):
                guard matches else { return nil }
                return item.service_tier.map { Evidence(tier: $0, origin: .turn) }
            case ("event_msg", "model_reroute"):
                return nil
            case ("token_usage_record", _), ("event_msg", "token_count"):
                if sawResponse { continue }
                sawResponse = true
                if let tier = item.service_tier ?? item.info?.service_tier {
                    return matches ? Evidence(tier: tier, origin: .response) : nil
                }
            default: continue
            }
        }
        return nil
    }
}
