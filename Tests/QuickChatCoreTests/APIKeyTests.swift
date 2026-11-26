import Foundation
@testable import QuickChatCore
import Security
import XCTest
@testable import QuickChat

final class APIKeyTests: XCTestCase {
    private let suite = "QuickChat-APIKeyTests-\(UUID())"
    private var keychain: Keychain { Keychain(service: suite) }
    private var root: URL { FileManager.default.temporaryDirectory.appendingPathComponent(suite) }

    override func tearDownWithError() throws {
        SecItemDelete(keychain.query as CFDictionary)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    @MainActor private func open() async throws -> (AuthService, ChatStore) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureAPI.self]
        let auth = AuthService(keychain: keychain)
        let store = ChatStore(demo: false, history: HistoryStore(root: root),
            client: ResponsesClient(session: URLSession(configuration: config)),
            defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        await store.load()
        await store.refreshModels(auth: auth)
        XCTAssertNil(auth.error)
        XCTAssertNil(store.modelError)
        return (auth, store)
    }

    @MainActor private func reply(in store: ChatStore) async throws -> Message {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while store.busy, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(store.busy)
        let reply = try XCTUnwrap(store.current?.messages.last)
        XCTAssertEqual(reply.role, "assistant")
        return reply
    }

    @MainActor func testKeyOnlySetupReplacementAndRetry() async throws {
        let (auth, store) = try await open()
        for input in [" \n", "two keys", "two\nlines"] { XCTAssertThrowsError(try SavedAPIKey(input)) }
        let connected = await store.connectAPIKey(" fixture-limited \n", auth: auth)
        XCTAssertTrue(connected, auth.error ?? "")
        XCTAssertTrue(auth.vault.accounts.isEmpty)
        XCTAssertEqual(store.selectedModel?.slug, "gpt-limited")
        store.setDraft("Hello")
        store.send(auth: auth)
        let failure = try await reply(in: store)
        XCTAssertEqual(failure.status, .failed)
        XCTAssertEqual(failure.error, "Missing permission for [redacted]\nHTTP 403")
        await store.flush()
        let oldConnection = auth.connection
        let rejected = await store.connectAPIKey("fixture-invalid", auth: auth)
        XCTAssertFalse(rejected)
        XCTAssertEqual(auth.error, "Incorrect API key provided: [redacted].\nHTTP 401 · invalid_api_key")
        XCTAssertEqual(AuthService(keychain: keychain).connection, oldConnection)
        XCTAssertEqual(store.selectedModel?.slug, "gpt-limited")

        let replaced = await store.connectAPIKey("fixture-project", auth: auth)
        XCTAssertTrue(replaced)
        XCTAssertNotEqual(auth.connection, oldConnection)
        XCTAssertEqual(store.models.experimental.map(\.slug), ["ft:gpt-4.1:org:audio:123", "gpt-project"])
        XCTAssertEqual(store.models.primary.map(\.slug), ["gpt-6.2-sol"])
        XCTAssertNil(store.selectedModel)
        store.retry(auth: auth)
        XCTAssertEqual(store.current?.messages.last?.id, failure.id, "Keep the failed answer until a new model is chosen.")
        store.setModel("gpt-project")
        store.retry(auth: auth)
        let success = try await reply(in: store)
        XCTAssertEqual(success.status, .complete, success.error ?? "")
        XCTAssertEqual(success.text, "API reply")
        await store.flush()
    }

    func testLargeCatalogKeepsPublishedModelsVisibleAndGroupsPrivateVariants() {
        let ids = ["gpt-6.2-sol", "gpt-6.2-astra", "gpt-5.4", "gpt-5.5", "gpt-6-luna",
                   "gpt-5.6-terra", "gpt-6.1-terra", "gpt-6-sol", "gpt-6-astra", "gpt-4o", "o3",
                   "gpt-4.1-2025-04-14"]
        let experiments = (1...1_000).map { "variant-\($0)" } + ["gpt-6.2-sol-experiment", "custom-2026-01-01"]
        let catalog = ModelCatalog(apiModelIDs: experiments + ids + ["gpt-6.2-sol"])
        XCTAssertEqual(catalog.primary.count, 10)
        XCTAssertEqual(catalog.primary.prefix(4).map(\.slug), ["gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-terra", "gpt-6-luna"])
        XCTAssertEqual((catalog.primary + catalog.more).map(\.slug).sorted(), ids.sorted())
        XCTAssertEqual(catalog.experimental.map(\.slug), experiments.sorted())
        XCTAssertTrue(ModelCatalog(apiModelIDs: ids).experimental.isEmpty)
    }

    func testModelSearchIncludesEveryGroupAndRanksExactMatchesFirst() {
        let project = ModelCatalog(apiModelIDs: [
            "gpt-6.2-sol", "gpt-6.2-astra", "gpt-5.4", "gpt-5.5", "gpt-6-luna", "gpt-5.6-terra",
            "gpt-6.1-terra", "gpt-6-sol", "gpt-6-astra", "gpt-4o", "o3",
            "acme-gpt-next", "gpt-next-preview", "gpt-next", "gpt-test-next"
        ])
        for input in ["GPT Next", " gPt    NeXT ", "gpt_next", "gpt-next"] {
            XCTAssertEqual(project.search(input).map(\.slug),
                           ["gpt-next", "gpt-next-preview", "acme-gpt-next", "gpt-test-next"])
        }
        XCTAssertEqual(project.search("gptnext").first?.slug, "gpt-next")
        XCTAssertEqual(project.search("GPT 6.2 Sol").first?.slug, "gpt-6.2-sol")
        XCTAssertEqual(project.search("4o").first?.slug, project.more.first?.slug)
        XCTAssertTrue(project.search("missing").isEmpty)
        XCTAssertTrue(project.search(" -- ").isEmpty)
        let plan = ModelCatalog(models: [AvailableModel(slug: "hidden-id", displayName: "Friendly Name")])
        XCTAssertEqual(plan.search("friendly name").first?.slug, "hidden-id")
        XCTAssertEqual(plan.search("hidden id").first?.display_name, "Friendly Name")
    }

    func testSpeedOptionsRespectCatalogAndModelIdentity() throws {
        let ids = ["gpt-6.2-astra", "gpt-5.4-2026-03-05", "gpt-6.2-sol-experiment", "ft:gpt-5:org:suffix:id"]
        let catalog = ModelCatalog(apiModelIDs: ids)
        XCTAssertEqual(catalog[ids[0]]?.speeds(usingAPIKey: true).map(\.id), [.projectDefault, .standard, .fast, .ultrafast])
        XCTAssertEqual(catalog[ids[1]]?.speeds(usingAPIKey: true).map(\.id), [.projectDefault, .standard, .fast])
        for id in ids.suffix(2) { XCTAssertEqual(catalog[id]?.speeds(usingAPIKey: true), []) }
        XCTAssertEqual(catalog[ids[0]]?.speeds(usingAPIKey: false), [])

        let data = Data(#"""
            [{"id":"gpt-6.2-astra","service_tiers":[],"additional_speed_tiers":["fast"]},
             {"id":"experimental","service_tiers":["ultrafast","other"]}]
            """#.utf8)
        let advertised = ModelCatalog(apiModels: try JSONDecoder().decode([APIModel].self, from: data))
        XCTAssertEqual(advertised["gpt-6.2-astra"]?.speeds(usingAPIKey: true), [])
        XCTAssertEqual(advertised["experimental"]?.speeds(usingAPIKey: true).map(\.id), [.projectDefault, .standard, .ultrafast])

        let legacy = Data(#"{"slug":"legacy","display_name":"Legacy","additional_speed_tiers":["fast"]}"#.utf8)
        let plan = try JSONDecoder().decode(AvailableModel.self, from: legacy)
        XCTAssertEqual(plan.speeds(usingAPIKey: false).map(\.serviceTier), [nil, "priority"])
    }

    @MainActor func testSpeedOnSendAndRetryIsScopedToModelAndCredential() async throws {
        let (auth, store) = try await open()
        let connected = await store.connectAPIKey("fixture-project", auth: auth)
        XCTAssertTrue(connected)
        store.setModel("gpt-6.2-sol")
        XCTAssertEqual(store.selectedSpeed?.id, .projectDefault)
        store.setDraft("Hello")
        store.send(auth: auth)
        let automatic = try await reply(in: store)
        XCTAssertEqual(automatic.text, "omitted")
        let requests: [(ResponseSpeed.Kind, String)] = [(.standard, "default"), (.fast, "fast"), (.ultrafast, "ultrafast")]
        for (speed, expected) in requests {
            store.setSpeed(speed)
            store.retry(auth: auth)
            let answer = try await reply(in: store)
            XCTAssertEqual(answer.text, expected)
        }
        store.setModel("gpt-project")
        store.setSpeed(.ultrafast)
        XCTAssertNil(store.selectedSpeed)
        store.setModel("gpt-6.2-sol")
        store.newChat()
        await store.flush()

        let (reopened, chats) = try await open()
        XCTAssertEqual(chats.selectedSpeed?.id, .ultrafast)
        let replaced = await chats.connectAPIKey("fixture-project", auth: reopened)
        XCTAssertTrue(replaced)
        XCTAssertEqual(chats.selectedSpeed?.id, .projectDefault)
        await chats.flush()
    }

    func testAPIKeyErrorsDistinguishProviderReasonsAndMissingDescriptions() throws {
        let credential = ResponseCredential.apiKey("fixture-key")
        let error = ResponseAccumulator.apiError(["message": "IP is outside the project's allowlist.",
            "code": "ip_not_authorized"], status: 401, requestID: "req_test", credential: credential)
        XCTAssertEqual(error.message, "IP is outside the project's allowlist.\nHTTP 401 · ip_not_authorized\nRequest ID: req_test")
        let noReason = ResponseAccumulator.apiError(["message": " "], status: 401, credential: credential)
        XCTAssertEqual(noReason.message, "OpenAI returned an error without a description.\nHTTP 401")
        var stream = ResponseAccumulator()
        let event = Data(#"{"type":"error","message":"Denied fixture-key (sk-proj-test…abcd)","code":"denied"}"#.utf8)
        XCTAssertThrowsError(try stream.consume(event, credential: credential)) { error in
            XCTAssertEqual(error.localizedDescription, "Denied [redacted] ([redacted])\ndenied")
        }
    }

    @MainActor func testSwitchingAndRemovingKeyPreservesLegacyAccountAndModels() async throws {
        let legacy = Data(#"""
            {"hostID":"host","activeID":"client","accounts":[{"id":"client","email":"fixture@example.org",
             "subject":"person","accessToken":"fixture-chatgpt","refreshToken":"refresh","expiresAt":9999999999,
             "scopes":["chatgpt.tokens.use.direct"]}]}
            """#.utf8)
        try keychain.save(JSONDecoder().decode(CredentialVault.self, from: legacy))
        let (auth, store) = try await open()
        XCTAssertEqual(auth.connection, .chatGPT("client"))
        XCTAssertEqual(store.models.primary.map(\.display_name), ["Preferred", "Second"])
        XCTAssertTrue(store.models.experimental.isEmpty)
        XCTAssertEqual(store.speeds.map(\.id), [.standard, .fast])
        store.setSpeed(.ultrafast)
        XCTAssertEqual(store.selectedSpeed?.id, .standard)
        store.setSpeed(.fast)
        store.setDraft("Hello")
        store.send(auth: auth)
        let fastReply = try await reply(in: store)
        XCTAssertEqual(fastReply.text, "priority")
        store.setModel("plan-second")
        store.setDraft("Keep this draft")
        let saved = await store.connectAPIKey("fixture-project", auth: auth)
        XCTAssertTrue(saved)
        store.setModel("gpt-project")
        await store.flush()

        let (reopened, chats) = try await open()
        XCTAssertEqual(reopened.connection, auth.connection)
        XCTAssertEqual(chats.selectedModel?.slug, "gpt-project")
        reopened.useChatGPT()
        chats.send(auth: reopened)
        XCTAssertFalse(chats.busy, "Sending must wait for the selected account's catalog.")
        XCTAssertEqual(chats.current?.draft, "Keep this draft")
        await chats.refreshModels(auth: reopened)
        XCTAssertEqual(chats.selectedModel?.slug, "plan-second")
        chats.send(auth: reopened)
        let reply = try await reply(in: chats)
        XCTAssertEqual(reply.status, .complete, reply.error ?? "")
        XCTAssertEqual(reply.text, "Plan reply")

        reopened.useSavedAPIKey()
        await chats.refreshModels(auth: reopened)
        XCTAssertEqual(chats.selectedModel?.slug, "gpt-project")
        reopened.removeAPIKey()
        await chats.refreshModels(auth: reopened)
        XCTAssertTrue(chats.models.isEmpty)
        let disconnected = AuthService(keychain: keychain)
        XCTAssertNil(disconnected.connection)
        XCTAssertNil(disconnected.vault.apiKey)
        XCTAssertEqual(disconnected.vault.hostID, "host")
        XCTAssertEqual(disconnected.chatGPTAccount?.refreshToken, "refresh")
        disconnected.useChatGPT()
        XCTAssertEqual(disconnected.connection, .chatGPT("client"))
        await chats.flush()
    }
}

private extension ModelCatalog {
    init(apiModelIDs: [String]) {
        self.init(apiModels: apiModelIDs.map { APIModel(id: $0) })
    }
}

private final class FixtureAPI: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let bearer = request.value(forHTTPHeaderField: "Authorization")
        switch (request.httpMethod, request.url?.absoluteString) {
        case ("GET", "https://api.openai.com/v1/models"):
            switch bearer {
            case "Bearer fixture-chatgpt":
                respond(#"""
                    {"models":[{"slug":"plan-first","display_name":"Preferred","visibility":"list",
                                "service_tiers":[{"id":"priority","name":"Fast"}]},
                    {"slug":"hidden","display_name":"Hidden","visibility":"hide"},
                    {"slug":"plan-second","display_name":"Second","visibility":"list"}]}
                    """#)
            case "Bearer fixture-project":
                respond(#"""
                    {"object":"list","data":[{"id":"whisper-1"},{"id":"gpt-project"},{"id":"text-embedding-3-small"},
                    {"id":"gpt-6.2-sol"},{"id":"gpt-image-1"},{"id":"ft:gpt-4.1:org:audio:123"},{"id":"gpt-4o-realtime-preview"}]}
                    """#)
            case "Bearer fixture-limited": respond(#"{"data":[{"id":"gpt-limited"}]}"#)
            default: respond(#"{"error":{"code":"invalid_api_key","message":"Incorrect API key provided: sk-proj-test***end."}}"#, status: 401)
            }
        case ("POST", "https://api.openai.com/v1/responses"):
            let body = bodyData().flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            switch (bearer, body?["model"] as? String) {
            case ("Bearer fixture-project", "gpt-6.2-sol"), ("Bearer fixture-chatgpt", "plan-first"):
                stream(body?["service_tier"] as? String ?? "omitted")
            case ("Bearer fixture-project", "gpt-project"): stream("API reply")
            case ("Bearer fixture-chatgpt", "plan-second"): stream("Plan reply")
            case ("Bearer fixture-limited", "gpt-limited"):
                respond(#"{"error":{"message":"Missing permission for fixture-limited"}}"#, status: 403)
            default: respond(#"{"error":{"message":"Unexpected credential or model"}}"#, status: 400)
            }
        default: respond("{}", status: 404)
        }
    }

    private func bodyData() -> Data? {
        if let data = request.httpBody { return data }
        // URLSession can deliver a POST body to URLProtocol as an input stream.
        guard let input = request.httpBodyStream else { return nil }
        input.open()
        defer { input.close() }
        var data = Data()
        var bytes = [UInt8](repeating: 0, count: 1024)
        while input.hasBytesAvailable {
            let count = input.read(&bytes, maxLength: bytes.count)
            if count <= 0 { break }
            data.append(bytes, count: count)
        }
        return data
    }

    private func stream(_ text: String) {
        respond("data: {\"type\":\"response.output_text.delta\",\"delta\":\"\(text)\"}\n\n"
            + "data: {\"type\":\"response.completed\",\"response\":{\"output\":[]}}\n\n", type: "text/event-stream")
    }

    private func respond(_ body: String, status: Int = 200, type: String = "application/json") {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
            headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
