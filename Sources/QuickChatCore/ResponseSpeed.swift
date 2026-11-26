import Foundation

public struct ResponseSpeed: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case projectDefault, standard, fast, ultrafast
    }

    public let id: Kind
    let serviceTier: String?
}

struct ServiceTier: Decodable, Sendable {
    let id: String
    let name: String?

    init(id: String) {
        self.id = id
        name = nil
    }

    private enum CodingKeys: String, CodingKey { case id, name }

    init(from decoder: Decoder) throws {
        if let value = try? decoder.singleValueContainer().decode(String.self) {
            id = value
            name = nil
        } else {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            id = try fields.decode(String.self, forKey: .id)
            name = try fields.decodeIfPresent(String.self, forKey: .name)
        }
    }

    var speed: ResponseSpeed.Kind? {
        for value in [id, name] {
            switch value?.lowercased() {
            case "priority", "fast": return .fast
            case "ultrafast": return .ultrafast
            default: continue
            }
        }
        return nil
    }
}

extension AvailableModel {
    public func speeds(usingAPIKey: Bool) -> [ResponseSpeed] {
        let tiers: [ServiceTier]
        if let service_tiers {
            tiers = service_tiers
        } else if let additional_speed_tiers {
            tiers = additional_speed_tiers.map { id in
                ServiceTier(id: !usingAPIKey && id == "fast" ? "priority" : id)
            }
        } else {
            tiers = usingAPIKey ? publishedAPITiers : []
        }

        let accelerated = [ResponseSpeed.Kind.fast, .ultrafast].compactMap { kind in
            tiers.first { $0.speed == kind }.map { ResponseSpeed(id: kind, serviceTier: $0.id) }
        }
        guard !accelerated.isEmpty else { return [] }
        if usingAPIKey {
            return [ResponseSpeed(id: .projectDefault, serviceTier: nil),
                    ResponseSpeed(id: .standard, serviceTier: "default")] + accelerated
        }
        return [ResponseSpeed(id: .standard, serviceTier: nil)] + accelerated
    }

    // Plain API catalogs contain IDs without tier metadata. Project access is checked at send time.
    // https://developers.openai.com/api/docs/pricing?latest-pricing=fast
    // https://developers.openai.com/api/docs/guides/ultrafast-mode
    private var publishedAPITiers: [ServiceTier] {
        switch ModelCatalog.snapshotAlias(slug) ?? slug {
        case "gpt-6.2-astra", "gpt-6.2-sol", "gpt-6-astra", "gpt-6.1-sol":
            return [ServiceTier(id: "fast"), ServiceTier(id: "ultrafast")]
        case "gpt-6.1-terra", "gpt-6-luna", "gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna",
             "gpt-5.5", "gpt-5.4", "gpt-5.4-mini", "gpt-5.3-codex", "gpt-5.2", "gpt-5.1", "gpt-5", "gpt-5-mini",
             "gpt-4.1", "gpt-4.1-mini", "gpt-4o", "gpt-4o-mini", "o3", "gpt-6.2-astra-healthcare",
             "gpt-6.2-sol-healthcare", "gpt-6-astra-healthcare", "gpt-6.1-sol-healthcare":
            return [ServiceTier(id: "fast")]
        default: return []
        }
    }
}
