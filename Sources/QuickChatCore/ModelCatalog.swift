import Foundation

public struct ModelCatalog: Sendable {
    public let primary: [AvailableModel]
    public let more: [AvailableModel]
    public let experimental: [AvailableModel]
    private let bySlug: [String: AvailableModel]
    private let searchEntries: [SearchEntry]

    public var isEmpty: Bool { bySlug.isEmpty }
    public subscript(slug: String?) -> AvailableModel? { slug.flatMap { bySlug[$0] } }
    public let initialChoice: AvailableModel?

    // ChatGPT provides its own visible models in preference order.
    public init(models: [AvailableModel] = []) {
        primary = models
        more = []
        experimental = []
        bySlug = Dictionary(models.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        searchEntries = models.map(SearchEntry.init)
        initialChoice = models.first
    }

    init(apiModels: [APIModel]) {
        var models: [String: AvailableModel] = [:]
        for model in apiModels where Self.isChatCandidate(model.id) {
            models[model.id] = AvailableModel(apiModel: model)
        }
        bySlug = models
        initialChoice = models.count == 1 ? models.values.first : nil

        var published = Self.publishedAliases.compactMap { models[$0] }
        var other: [AvailableModel] = []
        for id in Set(models.keys).subtracting(Self.publishedAliases).sorted() {
            guard let model = models[id] else { continue }
            if let alias = Self.snapshotAlias(id), Self.publishedAliases.contains(alias) {
                published.append(model)
            } else {
                other.append(model)
            }
        }
        // Keep the main menu within the height of the chat panel.
        let visibleCount = 10
        primary = Array(published.prefix(visibleCount))
        more = Array(published.dropFirst(visibleCount))
        experimental = other
        searchEntries = (published + other).map(SearchEntry.init)
    }

    // Build the index with the catalog, off the UI thread. Ties retain menu order.
    private struct SearchEntry: Sendable {
        let model: AvailableModel
        let terms: [String]

        init(_ model: AvailableModel) {
            self.model = model
            let names = model.slug == model.display_name ? [model.slug] : [model.slug, model.display_name]
            terms = names.map { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        }
    }

    public func search(_ text: String) -> [AvailableModel] {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !words.isEmpty else { return [] }
        let phrase = words.joined()
        var exact: [AvailableModel] = []
        var prefixes: [AvailableModel] = []
        var matches: [AvailableModel] = []
        for entry in searchEntries {
            if entry.terms.contains(phrase) {
                exact.append(entry.model)
            } else if entry.terms.contains(where: { $0.hasPrefix(phrase) }) {
                prefixes.append(entry.model)
            } else if words.allSatisfy({ word in entry.terms.contains { $0.contains(word) } }) {
                matches.append(entry.model)
            }
        }
        return exact + prefixes + matches
    }

    // /v1/models has no release-status field. Match published IDs exactly so
    // project-specific variants sharing a public prefix stay in Experimental.
    // Update from https://developers.openai.com/api/docs/models/all
    private static let publishedAliases = [
        "gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-terra", "gpt-6-luna",
        "gpt-6-astra", "gpt-6.1-sol", "gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna",
        "gpt-5.5", "gpt-5.5-pro", "gpt-5.4", "gpt-5.4-pro", "gpt-5.4-mini", "gpt-5.2", "gpt-5.2-pro",
        "chat-latest", "gpt-6-cyber", "gpt-5.6-cyber", "gpt-rosalind-research", "gpt-oss-120b", "gpt-oss-20b",
        "gpt-5.4-nano", "gpt-5.3-codex", "gpt-5.2-codex", "gpt-5.1", "gpt-5.1-codex",
        "gpt-5.1-codex-max", "gpt-5.1-codex-mini", "gpt-5", "gpt-5-mini", "gpt-5-nano",
        "gpt-5-pro", "gpt-5-codex", "codex-mini-latest", "gpt-5.3-chat-latest", "gpt-5.2-chat-latest",
        "gpt-5.1-chat-latest", "gpt-5-chat-latest", "o4-mini", "o3", "o3-pro", "o3-mini",
        "o3-deep-research", "o4-mini-deep-research", "o1", "o1-pro", "o1-mini", "o1-preview",
        "gpt-4.5-preview", "gpt-4.1", "gpt-4.1-mini", "gpt-4.1-nano", "gpt-4o", "gpt-4o-mini",
        "chatgpt-4o-latest", "gpt-4-turbo", "gpt-4-turbo-preview", "gpt-4", "gpt-3.5-turbo",
        "gpt-daybreak-red-latest", "gpt-daybreak-blue-latest",
    ]

    static func snapshotAlias(_ id: String) -> String? {
        guard let date = id.range(of: #"-\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) else { return nil }
        return String(id[..<date.lowerBound])
    }

    // Filter specialized endpoints using the base ID of a fine-tune.
    private static let specializedModels: Set<Substring> = [
        "audio", "realtime", "transcribe", "transcription", "tts", "whisper", "embedding", "moderation",
        "image", "dall", "sora", "search", "computer", "babbage", "davinci", "instruct",
    ]
    private static func isChatCandidate(_ id: String) -> Bool {
        let base = id.hasPrefix("ft:") ? id.dropFirst(3).prefix { $0 != ":" } : id[...]
        return !base.isEmpty && !base.hasPrefix("gpt-live-") && specializedModels.isDisjoint(with: base.split(separator: "-"))
    }
}
