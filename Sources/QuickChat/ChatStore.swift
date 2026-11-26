import AppKit
import QuickChatCore

@MainActor final class ChatStore: ObservableObject {
    @Published var chats: [Conversation] = []
    @Published var selectedID: UUID?
    @Published private(set) var models = ModelCatalog()
    @Published private(set) var loadingModels = false
    @Published private(set) var checkingAPIKey = false
    @Published var modelError: String?
    @Published var runningID: UUID?
    @Published var searching = false
    @Published var error: String?
    @Published var focusRequest = UUID()
    let history: HistoryStore
    let demo: Bool
    private let client: ResponsesClient
    private let defaults: UserDefaults
    private var responseTask: Task<Void, Never>?
    private var saves: [UUID: Task<Void, Never>] = [:]
    private var lastStreamSave = Date.distantPast
    private var loaded = false
    private var modelRequest = UUID()
    private var catalogConnection: Connection?
    private var attachmentDestinations: [UUID: UUID] = [:]
    var current: Conversation? { chats.first { $0.id == selectedID } }
    var busy: Bool { runningID != nil }
    private var usesAPIKey: Bool { catalogConnection?.usesAPIKey == true }
    private var defaultModelKey: String { usesAPIKey ? "defaultAPIModel" : "defaultModel" }
    var selectedModel: AvailableModel? {
        let slug = usesAPIKey ? current?.apiModel : current?.model
        return models[slug]
    }
    var speeds: [ResponseSpeed] { selectedModel?.speeds(usingAPIKey: usesAPIKey) ?? [] }
    private var speedKey: String? {
        guard let model = selectedModel, let catalogConnection else { return nil }
        switch catalogConnection {
        case .apiKey(let id): return "speed.api.\(id).\(model.slug)"
        case .chatGPT(let id): return "speed.chatgpt.\(id).\(model.slug)"
        }
    }
    var selectedSpeed: ResponseSpeed? {
        let options = speeds
        let saved = speedKey.flatMap { defaults.string(forKey: $0) }
        return options.first { $0.id.rawValue == saved } ?? options.first
    }
    func setSpeed(_ speed: ResponseSpeed.Kind) {
        guard !busy, !loadingModels, let speedKey, speeds.contains(where: { $0.id == speed }) else { return }
        objectWillChange.send()
        defaults.set(speed.rawValue, forKey: speedKey)
    }

    init(demo: Bool, history: HistoryStore? = nil, client: ResponsesClient = ResponsesClient(), defaults: UserDefaults = .standard) {
        self.demo = demo
        self.client = client
        self.defaults = defaults
        let root = demo ? FileManager.default.temporaryDirectory.appendingPathComponent("QuickChat-Demo-\(ProcessInfo.processInfo.processIdentifier)") :
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("QuickChat")
        self.history = history ?? HistoryStore(root: root)
    }
    func load() async {
        guard !loaded else { return }; loaded = true
        if demo {
            models = ModelCatalog(models: [AvailableModel(slug: "demo", displayName: "Preview model")])
            var chat = Conversation(model: "demo"); chat.title = "Rewrite a follow-up"
            chat.messages = [Message(role: "user", text: "Make this friendlier:\nCan you send the update today? I need it before 3."),
                Message(role: "assistant", text: "Could you send me an update today when you have a chance? It would be great to have it before 3. Thanks!")]
            chat.draft = "Make it a little more casual"
            var second = Conversation(model: "demo"); second.title = "Explain async / await"
            second.updatedAt = Date().addingTimeInterval(-86400)
            chats = [chat, second]; selectedID = chat.id
            return
        }
        do {
            chats = try await history.load()
            let saved = defaults.string(forKey: "selectedChat").flatMap(UUID.init(uuidString:))
            selectedID = chats.first(where: { $0.id == saved })?.id ?? chats.first?.id
        } catch { self.error = "Could not load saved chats. Existing files were preserved. \(error.localizedDescription)" }
        if chats.isEmpty { newChat() }
        reconcileModel()
    }
    func refreshModels(auth: AuthService, ifNeeded: Bool = false) async {
        guard !demo else { return }
        if ifNeeded, let catalogConnection, catalogConnection == auth.connection { return }
        let request = UUID(); modelRequest = request
        modelError = nil
        if catalogConnection != auth.connection { catalogConnection = nil; models = ModelCatalog() }
        guard let connection = auth.connection else { loadingModels = false; return }
        loadingModels = true
        defer { if request == modelRequest { loadingModels = false } }
        do {
            let credential = try await auth.credential(for: connection)
            let fetched = try await client.models(credential: credential)
            guard !Task.isCancelled, request == modelRequest, auth.connection == connection else { return }
            install(fetched, for: connection)
        } catch {
            guard !Task.isCancelled, request == modelRequest, auth.connection == connection else { return }
            modelError = error.localizedDescription
        }
    }
    func connectAPIKey(_ input: String, auth: AuthService) async -> Bool {
        guard !demo, !busy, !checkingAPIKey, !auth.changingAccount else { return false }
        checkingAPIKey = true
        auth.error = nil
        defer { checkingAPIKey = false }
        do {
            let key = try SavedAPIKey(input)
            let fetched = try await client.models(credential: .apiKey(key.value))
            try Task.checkCancellation()
            guard auth.saveAPIKey(key) else { return false }
            install(fetched, for: .apiKey(key.id))
            return true
        } catch {
            if !Task.isCancelled { auth.error = error.localizedDescription }
            return false
        }
    }
    private func install(_ fetched: ModelCatalog, for connection: Connection) {
        modelRequest = UUID()
        modelError = nil
        loadingModels = false
        catalogConnection = connection
        models = fetched
        reconcileModel()
    }
    private func reconcileModel() {
        guard current != nil, !models.isEmpty, selectedModel == nil else { return }
        let saved = defaults.string(forKey: defaultModelKey)
        if let model = models[saved] ?? models.initialChoice {
            setModel(model.slug)
        }
    }
    func newChat() {
        var chat = Conversation(model: current?.model ?? "")
        chat.apiModel = current?.apiModel
        if let index = chats.firstIndex(where: { $0.id == selectedID }) {
            let previousID = chats[index].id
            chat.draft = chats[index].draft
            chat.draftAttachments = chats[index].draftAttachments
            chat.searchEnabled = chats[index].searchEnabled
            // Move the draft: two chats must not own the same screenshot files.
            chats[index].draft = ""; chats[index].draftAttachments = []
            attachmentDestinations = attachmentDestinations.mapValues { $0 == previousID ? chat.id : $0 }
            scheduleSave(previousID)
        }
        chats.insert(chat, at: 0); select(chat.id); scheduleSave(chat.id)
    }
    func select(_ id: UUID) {
        selectedID = id
        reconcileModel()
        if !demo { defaults.set(id.uuidString, forKey: "selectedChat") }
        focusRequest = UUID()
    }
    @discardableResult
    func copyConversation(_ id: UUID?, to pasteboard: NSPasteboard = .general) -> Bool {
        guard let chat = chats.first(where: { $0.id == id }), !chat.messages.isEmpty else { return false }
        guard ChatClipboard(conversation: chat).write(to: pasteboard) else {
            error = "Could not copy the conversation to the clipboard."
            return false
        }
        return true
    }
    func setDraft(_ text: String) { mutate { $0.draft = text }; if let selectedID { scheduleSave(selectedID) } }
    func setModel(_ model: String) {
        modelError = nil
        if usesAPIKey { mutate { $0.apiModel = model } } else { mutate { $0.model = model } }
        if !demo { defaults.set(model, forKey: defaultModelKey) }
        if let selectedID { scheduleSave(selectedID) }
    }
    func setSearch(_ enabled: Bool) { mutate { $0.searchEnabled = enabled }; if let selectedID { scheduleSave(selectedID) } }
    func delete(_ id: UUID) {
        guard id != runningID, let chat = chats.first(where: { $0.id == id }) else { return }
        saves[id]?.cancel(); saves[id] = nil
        Task {
            do {
                try await history.delete(chat)
                chats.removeAll { $0.id == id }
                if selectedID == id { if let first = chats.first { select(first.id) } else { newChat() } }
            } catch { self.error = error.localizedDescription }
        }
    }
    func attach(_ image: NSImage) {
        guard let id = selectedID else { return }
        guard (current?.draftAttachments.count ?? 0) < 4 else { error = "You can attach up to four screenshots per message."; return }
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), cg.width <= 16000, cg.height <= 16000,
              cg.width * cg.height <= 50_000_000 else { error = "This image is too large. Paste a smaller screenshot (up to 50 megapixels)."; return }
        let request = UUID()
        attachmentDestinations[request] = id
        // Keep the original pixels so small text remains readable; conversion happens off the main thread.
        Task {
            defer { attachmentDestinations[request] = nil }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    guard let data = rep.representation(using: .png, properties: [:]), data.count <= 20_000_000 else {
                        throw AppError("The screenshot is too large. Use an image under 20 MB.")
                    }
                    return data
                }.value
                let attachment = try await history.storeImage(data, width: cg.width, height: cg.height)
                guard let destination = attachmentDestinations[request],
                      let index = chats.firstIndex(where: { $0.id == destination }), chats[index].draftAttachments.count < 4 else {
                    await history.removeImage(attachment); return
                }
                chats[index].draftAttachments.append(attachment); scheduleSave(destination); focusRequest = UUID()
            } catch { self.error = error.localizedDescription }
        }
    }
    func removeAttachment(_ attachment: Attachment) {
        mutate { $0.draftAttachments.removeAll { $0.id == attachment.id } }
        if let selectedID { scheduleSave(selectedID) }
        Task { await history.removeImage(attachment) }
    }
    func requestProblem(auth: AuthService) -> String? {
        if !demo {
            guard !auth.changingAccount, !checkingAPIKey else { return "Wait for the connection to finish changing." }
            guard let connection = auth.connection else { return "Connect with ChatGPT or an API key in Settings." }
            guard connection == catalogConnection else { return modelError ?? "Load models for this connection first." }
        }
        guard selectedModel != nil else { return "Choose an available model in the toolbar first." }
        return nil
    }
    func send(auth: AuthService) {
        guard !busy, let chat = current, !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !chat.draftAttachments.isEmpty else { return }
        if let problem = requestProblem(auth: auth) { modelError = problem; return }
        mutate {
            if $0.messages.isEmpty { $0.title = String(($0.draft.isEmpty ? "Screenshot question" : $0.draft).prefix(64)).replacingOccurrences(of: "\n", with: " ") }
            $0.messages.append(Message(role: "user", text: $0.draft, attachments: $0.draftAttachments))
            $0.draft = ""; $0.draftAttachments = []; $0.updatedAt = Date()
        }
        startResponse(auth: auth)
    }
    func retry(auth: AuthService) {
        guard !busy, let chat = current, !chat.messages.isEmpty else { return }
        if let problem = requestProblem(auth: auth) { modelError = problem; return }
        mutate { if $0.messages.last?.role == "assistant" { $0.messages.removeLast() } }
        startResponse(auth: auth)
    }
    func stop() { responseTask?.cancel() }
    func flush() async {
        saves.values.forEach { $0.cancel() }; saves.removeAll()
        for chat in chats { do { try await history.save(chat) } catch { self.error = error.localizedDescription } }
    }
    private func startResponse(auth: AuthService) {
        guard let chat = current, let model = selectedModel else { return }
        let connection = catalogConnection
        let speed = selectedSpeed
        let id = chat.id
        mutate { $0.messages.append(Message(role: "assistant", text: "", status: .streaming)) }
        runningID = id; searching = false; error = nil; focusRequest = UUID()
        responseTask = Task {
            defer { runningID = nil; searching = false; responseTask = nil; scheduleSave(id) }
            do {
                if let chat = chats.first(where: { $0.id == id }) { try await history.save(chat) }
                if demo {
                    for word in "Hey! Could you send me an update today? Before 3 would be great. Thanks!".split(separator: " ") {
                        try await Task.sleep(for: .milliseconds(65))
                        apply(.delta(String(word) + " "), to: id)
                    }
                    apply(.finished(text: "Hey! Could you send me an update today? Before 3 would be great. Thanks!", citations: []), to: id)
                } else {
                    guard let connection else { throw CancellationError() }
                    let images = history.images
                    let body = try await Task.detached(priority: .userInitiated) {
                        try ResponsesClient.body(chat: chat, images: images, model: model.slug, speed: speed)
                    }.value
                    try Task.checkCancellation()
                    let credential = try await auth.credential(for: connection)
                    guard auth.connection == connection, !Task.isCancelled else { throw CancellationError() }
                    try await client.stream(credential: credential, body: body) { update in await self.apply(update, to: id) }
                }
            } catch {
                guard let i = chats.firstIndex(where: { $0.id == id }), let j = chats[i].messages.indices.last else { return }
                let cancelled = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                chats[i].messages[j].status = cancelled ? .stopped : .failed
                chats[i].messages[j].error = cancelled ? "Response stopped." : error.localizedDescription
            }
        }
    }
    private func apply(_ update: StreamUpdate, to id: UUID) {
        guard let i = chats.firstIndex(where: { $0.id == id }), let j = chats[i].messages.indices.last else { return }
        switch update {
        case .delta(let text): chats[i].messages[j].text += text; searching = false
        case .searching: searching = true
        case .finished(let text, let citations):
            chats[i].messages[j].text = text; chats[i].messages[j].citations = citations; chats[i].messages[j].status = .complete; searching = false
        }
        if Date().timeIntervalSince(lastStreamSave) > 2 { lastStreamSave = Date(); scheduleSave(id) }
    }
    private func mutate(_ body: (inout Conversation) -> Void) {
        if let i = chats.firstIndex(where: { $0.id == selectedID }) { body(&chats[i]) }
    }
    private func scheduleSave(_ id: UUID) {
        saves[id]?.cancel()
        saves[id] = Task {
            do {
                try await Task.sleep(for: .milliseconds(300))
                guard let chat = chats.first(where: { $0.id == id }) else { return }
                try await history.save(chat); saves[id] = nil
            } catch is CancellationError {} catch { self.error = "Could not save chat: \(error.localizedDescription)" }
        }
    }
}
