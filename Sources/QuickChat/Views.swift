import SwiftUI
import AppKit
import ImageIO
import QuickChatCore

enum Theme {
    static let background = Color(red: 0.081, green: 0.091, blue: 0.090)
    static let surface = Color(red: 0.135, green: 0.146, blue: 0.145)
    static let border = Color.white.opacity(0.10)
    static let muted = Color.white.opacity(0.48)
}

@MainActor final class WindowState: ObservableObject {
    private let defaults: UserDefaults
    @Published var historyVisible = false
    @Published var settingsVisible = false
    @Published var modelPickerVisible = false
    @Published var scrollToBottomRequest = UUID()
    @Published private(set) var chatFontSize: CGFloat
    @Published var keepOnTop: Bool {
        didSet {
            defaults.set(keepOnTop, forKey: "keepOnTop")
            updateWindowLevel?(keepOnTop)
        }
    }
    var toggleHistory: (() -> Void)?
    var dismiss: (() -> Void)?
    var updateWindowLevel: ((Bool) -> Void)?
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        keepOnTop = defaults.bool(forKey: "keepOnTop")
        let savedSize = defaults.object(forKey: "chatFontSize") as? Double ?? 15
        chatFontSize = savedSize.isFinite ? min(26, max(12, CGFloat(savedSize))) : 15
    }
    func handleFontSizeShortcut(_ event: NSEvent) -> Bool {
        guard !settingsVisible,
              event.modifierFlags.intersection([.command, .control, .option]) == .command else { return false }
        let size: CGFloat
        switch event.charactersIgnoringModifiers {
        case "+", "=": size = chatFontSize + 1
        case "-": size = chatFontSize - 1
        case "0": size = 15
        default: return false
        }
        chatFontSize = min(26, max(12, size))
        defaults.set(Double(chatFontSize), forKey: "chatFontSize")
        return true
    }
    func handleHistoryShortcut(_ event: NSEvent) -> Bool {
        guard !settingsVisible,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "b" else { return false }
        toggleHistory?()
        return true
    }
    func handleLatestShortcut(_ event: NSEvent) -> Bool {
        guard !settingsVisible, event.keyCode == 125,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else { return false }
        scrollToBottomRequest = UUID()
        return true
    }
}

struct RootView: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var auth: AuthService
    @ObservedObject var window: WindowState
    @ObservedObject var hotkey: GlobalShortcut
    @State private var copyConfirmation: UUID?
    @State private var focusAPIKey = false
    var body: some View {
        Group {
            if window.settingsVisible {
                SettingsView(auth: auth, store: store, hotkey: hotkey, window: window, focusAPIKey: focusAPIKey) {
                    window.settingsVisible = false
                    store.focusRequest = UUID()
                }
            } else { chat }
        }
        .foregroundStyle(Color.white.opacity(0.92)).background(Theme.background)
        .clipShape(RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(Theme.border, lineWidth: 1))
        .preferredColorScheme(.dark)
        .alert("You’re using your ChatGPT plan", isPresented: $auth.showPlanWelcome) {
            Button("Got it") { UserDefaults.standard.set(true, forKey: "planWelcomeShown") }
        } message: { Text("Eligible requests in QuickChat use your ChatGPT plan or available credits. You can manage app usage in ChatGPT settings.") }
        .task { await store.load() }
        .task(id: auth.connection) { await store.refreshModels(auth: auth, ifNeeded: true) }
        .onChange(of: window.settingsVisible) { _, visible in
            if !visible { focusAPIKey = false }
        }
    }
    private var chat: some View {
        HStack(spacing: 0) {
            if window.historyVisible {
                HistoryView(store: store, window: window).frame(width: 222)
                Rectangle().fill(Theme.border).frame(width: 1)
            }
            VStack(spacing: 0) {
                toolbar
                Rectangle().fill(Theme.border).frame(height: 1)
                if store.current?.messages.isEmpty != false {
                    welcome
                } else { TranscriptView(store: store, auth: auth, window: window, fontSize: window.chatFontSize) }
                if let error = store.error ?? auth.error ?? store.modelError ?? hotkey.error {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                        Text(error).font(.system(size: 12)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        Button { store.error = nil; auth.error = nil; store.modelError = nil; hotkey.error = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("Dismiss message")
                    }.padding(12).background(.orange.opacity(0.07)).clipShape(RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 18).padding(.bottom, 10)
                }
                composer
                footer
            }.frame(minWidth: 0, maxWidth: .infinity)
        }
    }
    private var toolbar: some View {
        HStack(spacing: 15) {
            if !window.historyVisible { IconButton("sidebar.left", help: "History (⌘B)") { window.toggleHistory?() } }
            HStack(spacing: 8) {
                ModelPicker(store: store, auth: auth, showing: $window.modelPickerVisible)
                SpeedPicker(store: store)
            }
            WindowDragArea().frame(minWidth: 24, maxWidth: .infinity, maxHeight: .infinity).help("Drag to move window")
            IconButton(copyConfirmation == nil ? "list.clipboard" : "checkmark",
                       help: copyConfirmation == nil ? "Copy Conversation" : "Conversation Copied") {
                if store.copyConversation(store.selectedID) { copyConfirmation = UUID() }
            }
            .disabled(store.current?.messages.isEmpty != false)
            .onChange(of: store.selectedID) { copyConfirmation = nil }
            .task(id: copyConfirmation) {
                guard copyConfirmation != nil else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                copyConfirmation = nil
            }
            IconButton("square.and.pencil", help: "New chat (⌘N)") { store.newChat() }
            IconButton("gearshape", help: "Settings (⌘,)") { window.settingsVisible = true }
        }.padding(.horizontal, 22).frame(height: 52)
    }
    private var welcome: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 30, weight: .ultraLight)).foregroundStyle(Theme.muted)
            Text("A quick question. A clearer thought.").font(.system(size: 20, weight: .medium))
            Text("Ask anything, rewrite some text, or paste a screenshot.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
            if !auth.connected && !store.demo {
                HStack(spacing: 12) {
                    Button(auth.signingIn ? "Waiting for browser…" : "Continue with ChatGPT") { auth.useChatGPT() }
                        .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                    Button(auth.vault.apiKey == nil ? "Use API key…" : "Use saved API key") {
                        if auth.vault.apiKey != nil {
                            auth.useSavedAPIKey()
                        } else {
                            focusAPIKey = true
                            window.settingsVisible = true
                        }
                    }
                }.disabled(auth.changingAccount || store.checkingAPIKey)
                if auth.signingIn { Button("Cancel sign-in") { auth.cancelSignIn() }.buttonStyle(.plain).foregroundStyle(Theme.muted) }
            }
            Spacer()
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(24)
    }
    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let attachments = store.current?.draftAttachments, !attachments.isEmpty {
                HStack(spacing: 8) {
                    ForEach(attachments) { attachment in
                        AttachmentThumbnail(attachment: attachment, history: store.history).frame(width: 64, height: 48)
                            .overlay(alignment: .topTrailing) {
                                Button { store.removeAttachment(attachment) } label: { Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black) }.buttonStyle(.plain).offset(x: 5, y: -5).help("Remove screenshot")
                            }
                    }
                }.padding(.top, 2)
            }
            HStack(alignment: .bottom, spacing: 12) {
                ZStack(alignment: .topLeading) {
                    if store.current?.draft.isEmpty != false { Text("Ask anything, or paste a screenshot…").foregroundStyle(Theme.muted).font(.system(size: window.chatFontSize)).padding(.top, 4).allowsHitTesting(false) }
                    ComposerEditor(text: Binding(get: { store.current?.draft ?? "" }, set: store.setDraft), focus: store.focusRequest, fontSize: window.chatFontSize,
                        onSend: { store.send(auth: auth) }, onImage: store.attach, onPasteError: { store.error = $0 })
                }.frame(height: composerHeight)
                Button { if store.busy { store.stop() } else { store.send(auth: auth) } } label: {
                    Image(systemName: store.busy ? "stop.fill" : "arrow.up").font(.system(size: store.busy ? 13 : 18, weight: .semibold))
                        .foregroundStyle(Theme.background).frame(width: 32, height: 32).background(.white.opacity(canSend || store.busy ? 0.94 : 0.32)).clipShape(Circle())
                }.buttonStyle(.plain).disabled(!canSend && !store.busy).help(store.busy ? "Stop response" : "Send (Return)").accessibilityLabel(store.busy ? "Stop response" : "Send message")
            }
        }.padding(15).background(Theme.surface).clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1)).padding(.horizontal, 18)
    }
    private var canSend: Bool { (!((store.current?.draft ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) || !(store.current?.draftAttachments.isEmpty ?? true)) && store.requestProblem(auth: auth) == nil }
    private var composerHeight: CGFloat { min(132, max(46, CGFloat(store.current?.draft.components(separatedBy: "\n").count ?? 1) * (window.chatFontSize + 5) + 8)) }
    private var connectionLabel: String {
        switch auth.connection {
        case .chatGPT: return "Using ChatGPT plan"
        case .apiKey: return "Using API key"
        case nil: return "Connect"
        }
    }
    private var footer: some View {
        HStack(spacing: 9) {
            Circle().fill(store.demo ? Color.orange : (auth.connected ? Color.green : Theme.muted)).frame(width: 6, height: 6)
            Button { window.settingsVisible = true } label: {
                Text(store.demo ? "Preview · no network" : connectionLabel)
            }.buttonStyle(.plain).fixedSize()
            Menu {
                Button { store.setSearch(true) } label: { Label("Auto", systemImage: store.current?.searchEnabled == true ? "checkmark" : "globe") }
                Button { store.setSearch(false) } label: { Label("Off", systemImage: store.current?.searchEnabled == false ? "checkmark" : "minus") }
            } label: { Label(store.current?.searchEnabled == true ? "Auto" : "Off", systemImage: "globe") }
                .menuStyle(.borderlessButton).fixedSize().help("Web search").disabled(store.busy)
            Spacer(minLength: 4)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    Text("⌘N").font(.system(size: 10, design: .monospaced)).padding(.horizontal, 4).padding(.vertical, 2).background(.white.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 3))
                    Text("New chat")
                    Text("esc").font(.system(size: 10, design: .monospaced)).padding(.horizontal, 4).padding(.vertical, 2).background(.white.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 3))
                    Text("Close")
                }
                Text("⌘N · esc").font(.system(size: 10, design: .monospaced)).help("Command–N: New chat · Escape: Close")
            }
        }.font(.system(size: 11)).foregroundStyle(Theme.muted).padding(.horizontal, 23).frame(height: 38)
    }
}

struct HistoryView: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var window: WindowState
    @State private var query = ""
    @State private var deleting: Conversation?
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("History").font(.system(size: 14, weight: .medium)); Spacer(); IconButton("sidebar.left", help: "Hide history (⌘B)") { window.toggleHistory?() } }.padding(.horizontal, 18).frame(height: 52)
            HStack { Image(systemName: "magnifyingglass"); TextField("Search chats", text: $query).textFieldStyle(.plain) }
                .font(.system(size: 13)).foregroundStyle(Theme.muted).padding(9).background(Theme.surface.opacity(0.5)).clipShape(RoundedRectangle(cornerRadius: 8)).padding(.horizontal, 12).padding(.top, 6)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(groups, id: \.0) { group in
                        Text(group.0).font(.system(size: 11)).foregroundStyle(Theme.muted).padding(.top, 18).padding(.bottom, 5).padding(.leading, 10)
                        ForEach(group.1) { chat in
                            Button { store.select(chat.id) } label: {
                                HStack { Text(chat.title).lineLimit(1); Spacer(minLength: 0); if store.runningID == chat.id { ProgressView().controlSize(.mini) } }
                                    .font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 10)
                                    .background(store.selectedID == chat.id ? Theme.surface : .clear).clipShape(RoundedRectangle(cornerRadius: 8))
                            }.buttonStyle(.plain).contextMenu {
                                Button("Copy Conversation") { store.copyConversation(chat.id) }.disabled(chat.messages.isEmpty)
                                Divider()
                                Button("Delete chat", role: .destructive) { deleting = chat }.disabled(store.runningID == chat.id)
                            }
                        }
                    }
                    if groups.isEmpty { Text("No matching chats").font(.system(size: 12)).foregroundStyle(Theme.muted).padding() }
                }.padding(.horizontal, 10)
            }
            Button { store.newChat() } label: { Label("New chat", systemImage: "plus").frame(maxWidth: .infinity).padding(.vertical, 10).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border)) }.buttonStyle(.plain).padding(14)
        }.background(.black.opacity(0.06))
            .alert("Delete this chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Cancel", role: .cancel) { deleting = nil }
                Button("Delete", role: .destructive) { if let deleting { store.delete(deleting.id) }; deleting = nil }
            } message: { Text("The conversation and its screenshots will be removed from this Mac.") }
    }
    private var groups: [(String, [Conversation])] {
        let filtered = store.chats.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.messages.contains { $0.text.localizedCaseInsensitiveContains(query) } }.sorted { $0.updatedAt > $1.updatedAt }
        let calendar = Calendar.current
        let today = filtered.filter { calendar.isDateInToday($0.updatedAt) }
        let yesterday = filtered.filter { calendar.isDateInYesterday($0.updatedAt) }
        let earlier = filtered.filter { !calendar.isDateInToday($0.updatedAt) && !calendar.isDateInYesterday($0.updatedAt) }
        return [("Today", today), ("Yesterday", yesterday), ("Earlier", earlier)].filter { !$0.1.isEmpty }
    }
}

struct TranscriptView: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var auth: AuthService
    @ObservedObject var window: WindowState
    let fontSize: CGFloat
    @State private var atBottom = true
    @State private var previousFrame: CGRect?
    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        // Measure every message so scrolling to the bottom of a follow-up
                        // uses the actual height of earlier, potentially much taller replies.
                        VStack(alignment: .leading, spacing: 26) {
                            ForEach(store.current?.messages ?? []) { message in
                                MessageView(message: message, history: store.history, fontSize: fontSize, canRetry: message.id == store.current?.messages.last?.id && !store.busy,
                                    searching: store.searching && store.runningID == store.selectedID) { store.retry(auth: auth) }
                            }
                        }
                        .frame(maxWidth: 960).padding(.horizontal, 26).padding(.top, 26).frame(maxWidth: .infinity)
                        Color.clear.frame(height: 26).id("bottom")
                    }
                    .onGeometryChange(for: CGRect.self) { geometry in
                        geometry.frame(in: .named("transcript"))
                    } action: { frame in
                        let heightChanged = previousFrame?.height != frame.height
                        let scrolledUp = previousFrame.map { frame.minY > $0.minY + 1 } ?? false
                        let followGrowth = atBottom && heightChanged && !scrolledUp
                        previousFrame = frame
                        atBottom = followGrowth || frame.maxY <= viewport.size.height + 32
                        // Follow the laid-out answer as it grows, but let an upward scroll leave the bottom.
                        if followGrowth { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
                .coordinateSpace(name: "transcript")
                .overlay(alignment: .bottom) {
                    if !atBottom {
                        Button { window.scrollToBottomRequest = UUID() } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.down")
                                Text("Latest").fontWeight(.medium)
                                Text("⌘↓").foregroundStyle(Theme.muted)
                            }.font(.system(size: 12)).padding(.horizontal, 13).padding(.vertical, 8)
                                .background(Theme.surface, in: Capsule())
                                .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                                .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
                        }.buttonStyle(.plain).help("Jump to latest message (⌘↓)")
                            .accessibilityLabel("Jump to latest message").padding(.bottom, 10)
                    }
                }
                .onChange(of: window.scrollToBottomRequest) { _, _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
                .onChange(of: store.current?.messages.count) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: store.selectedID) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }
}

struct MessageView: View {
    let message: Message
    let history: HistoryStore
    let fontSize: CGFloat
    let canRetry: Bool
    let searching: Bool
    var retry: () -> Void
    @State private var copied = false
    var body: some View {
        HStack(alignment: .top) {
            if message.role == "user" { Spacer(minLength: 52) }
            VStack(alignment: .leading, spacing: 12) {
                if !message.attachments.isEmpty {
                    HStack { ForEach(message.attachments) { image in
                        AttachmentThumbnail(attachment: image, history: history).frame(maxWidth: 180, maxHeight: 120).onTapGesture { NSWorkspace.shared.open(history.imageURL(image)) }
                    } }
                }
                if !message.text.isEmpty {
                    if message.role == "user" {
                        Text(message.text).font(.system(size: fontSize)).lineSpacing(fontSize / 3).textSelection(.enabled)
                    } else { MarkdownText(text: message.displayText, fontSize: fontSize).equatable() }
                }
                if message.status == .streaming {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(searching ? "Searching the web…" : message.text.isEmpty ? "Thinking…" : "Writing…").font(.system(size: 12)).foregroundStyle(Theme.muted) }
                }
                if let error = message.error { Text(error).font(.system(size: 12)).foregroundStyle(message.status == .stopped ? Theme.muted : .orange).textSelection(.enabled) }
                if !message.citations.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(message.citations.enumerated()), id: \.element.id) { i, source in
                            if let url = source.safeURL { Link("\(i + 1). \(source.title)", destination: url).font(.system(size: 11)).lineLimit(1).foregroundStyle(Theme.muted) }
                        }
                    }
                }
                if message.role == "assistant", message.status != .streaming {
                    HStack(spacing: 20) {
                        Button {
                            copied = ChatClipboard(reply: message).write()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                        } label: {
                            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "square.on.square")
                        }.disabled(message.text.isEmpty)
                        if canRetry { Button(action: retry) { Label("Retry", systemImage: "arrow.clockwise") } }
                    }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 2)
                }
            }.padding(message.role == "user" ? 14 : 0)
                .background(message.role == "user" ? Theme.surface : .clear, in: RoundedRectangle(cornerRadius: 14))
            if message.role != "user" { Spacer(minLength: 0) }
        }.frame(maxWidth: .infinity, alignment: message.role == "user" ? .trailing : .leading)
    }
}

struct AttachmentThumbnail: View {
    let attachment: Attachment
    let history: HistoryStore
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFit() }
            else { Image(systemName: "photo").foregroundStyle(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.background(.black.opacity(0.15)).clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel("Screenshot, \(attachment.width) by \(attachment.height)")
            .task(id: attachment.id) {
                let url = history.imageURL(attachment)
                image = await Task.detached(priority: .utility) {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceThumbnailMaxPixelSize: 360,
                            kCGImageSourceCreateThumbnailWithTransform: true
                          ] as CFDictionary) else { return NSImage?.none }
                    return NSImage(cgImage: cg, size: .zero)
                }.value
            }
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    init(_ symbol: String, help: String, action: @escaping () -> Void) { self.symbol = symbol; self.help = help; self.action = action }
    var body: some View { Button(action: action) { Image(systemName: symbol).font(.system(size: 17, weight: .regular)).frame(width: 24, height: 26).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(Color.white.opacity(0.75)).help(help).accessibilityLabel(help) }
}

struct SettingsView: View {
    @ObservedObject var auth: AuthService
    @ObservedObject var store: ChatStore
    @ObservedObject var hotkey: GlobalShortcut
    @ObservedObject var window: WindowState
    var focusAPIKey = false
    var onClose: () -> Void
    @State private var keyInput = ""
    @State private var replacingKey = false
    @State private var keyTask: Task<Void, Never>?
    @FocusState private var keyFocused: Bool
    private var usingAPIKey: Bool { auth.connection?.usesAPIKey == true }
    private var usingChatGPT: Bool { auth.connection?.usesAPIKey == false }
    private var connectionBusy: Bool { auth.changingAccount || store.busy || store.checkingAPIKey || store.demo }
    private var canSaveKey: Bool { !connectionBusy && !keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                IconButton("chevron.left", help: "Back to chat (Esc)", action: onClose)
                Text("Settings").font(.system(size: 14, weight: .medium))
                WindowDragArea().frame(minWidth: 24, maxWidth: .infinity, maxHeight: .infinity).help("Drag to move window")
                Text("esc to return").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }.padding(.horizontal, 22).frame(height: 52)
            Rectangle().fill(Theme.border).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section("Connection") {
                        account
                        Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 2)
                        apiKey
                        if let error = auth.error ?? store.modelError {
                            Text(error).font(.system(size: 12)).foregroundStyle(.orange).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    section("Window & keyboard") {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Keep QuickChat on top")
                                Text("Stay above other app windows, in every chat.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Toggle("Keep QuickChat on top", isOn: $window.keepOnTop)
                                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                                .accessibilityLabel("Keep QuickChat on top")
                        }
                        Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 2)
                        keyboard
                    }
                    section("On this Mac") {
                        HStack {
                            Label("Saved chats & screenshots", systemImage: "folder")
                            Spacer()
                            Button { NSWorkspace.shared.open(store.history.root) } label: {
                                Label("Show in Finder", systemImage: "arrow.up.right")
                            }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                        Text("History stays on this Mac. Messages and attached screenshots are shared with OpenAI when you send. Credentials stay in Keychain.")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: 590).padding(20).frame(maxWidth: .infinity)
            }
            HStack {
                Text("QuickChat 0.1")
                Spacer()
                shortcutHint("⌘N", "New chat")
                shortcutHint("↵", "Send")
                shortcutHint("⇧↵", "New line")
            }.font(.system(size: 11)).foregroundStyle(Theme.muted).padding(.horizontal, 24).frame(height: 32)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear(perform: clearKeyInput)
    }
    private var account: some View {
        Group {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.muted)
                VStack(alignment: .leading, spacing: 5) {
                    if auth.vault.accounts.count > 1 {
                        Picker("Account", selection: Binding(get: { auth.vault.activeID ?? auth.vault.accounts[0].id }, set: { auth.select($0) })) {
                            ForEach(auth.vault.accounts) { account in Text(account.email).tag(account.id) }
                        }.labelsHidden().disabled(connectionBusy)
                    } else {
                        Text(store.demo ? "Preview account" : auth.chatGPTAccount?.email ?? "ChatGPT account")
                            .font(.system(size: 13, weight: .medium)).lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        Circle().fill(store.demo ? Color.orange : usingChatGPT ? Color.green : Theme.muted).frame(width: 5, height: 5)
                        Text(store.demo ? "Preview · no network" : usingChatGPT ? "Using ChatGPT plan" : auth.chatGPTAccount?.connected == true ? "ChatGPT account saved" : "Connect to use your ChatGPT plan")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 8)
                Link(destination: URL(string: "https://chatgpt.com/settings/usage")!) {
                    Label("Manage usage", systemImage: "arrow.up.right")
                }.font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 10) {
                if auth.chatGPTAccount?.connected == true {
                    if !usingChatGPT { Button("Use ChatGPT") { auth.useChatGPT() }.disabled(connectionBusy) }
                    Button(auth.signingOut ? "Signing out…" : "Sign out") {
                        if usingChatGPT { store.stop() }
                        Task { await auth.signOut() }
                    }.disabled(auth.changingAccount || store.checkingAPIKey)
                } else {
                    Button(auth.signingIn ? "Waiting for browser…" : "Continue with ChatGPT") { auth.useChatGPT() }
                        .disabled(connectionBusy)
                }
                if !auth.vault.accounts.isEmpty {
                    Button("Add account") { auth.signIn() }.disabled(connectionBusy)
                }
                if auth.signingIn { Button("Cancel sign-in") { auth.cancelSignIn() } }
                Spacer()
            }.controlSize(.small)
        }
    }
    private var apiKey: some View {
        Group {
            HStack(spacing: 12) {
                Image(systemName: "key.fill").font(.system(size: 21)).frame(width: 28).foregroundStyle(Theme.muted)
                VStack(alignment: .leading, spacing: 5) {
                    Text("OpenAI API key").fontWeight(.medium)
                    HStack(spacing: 6) {
                        Circle().fill(usingAPIKey ? Color.green : Theme.muted).frame(width: 5, height: 5)
                        Text(usingAPIKey ? "Using API key · Billed to your API project" : "API key requests are billed to your API project")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                }
                Spacer()
                Link(destination: URL(string: "https://platform.openai.com/api-keys")!) {
                    Label("Manage keys", systemImage: "arrow.up.right")
                }.font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 10) {
                if auth.vault.apiKey == nil || replacingKey {
                    keyEditor
                    if replacingKey || store.checkingAPIKey { Button("Cancel", action: clearKeyInput) }
                } else {
                    Group {
                        if !usingAPIKey { Button("Use API key") { auth.useSavedAPIKey() } }
                        Button("Replace key…") { replacingKey = true }
                        Button("Remove key", role: .destructive) { auth.removeAPIKey() }
                            .help("Remove the saved key from this Mac")
                    }.disabled(connectionBusy)
                }
            }.controlSize(.small)
            if usingAPIKey, !store.models.isEmpty, store.selectedModel == nil {
                Text("Choose a model in the chat toolbar to start.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
        }
    }
    private var keyEditor: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        return HStack(spacing: 12) {
            SecureField("OpenAI API key", text: $keyInput, prompt: Text("Paste your API key").foregroundColor(Theme.muted))
                .textFieldStyle(.plain)
                .focused($keyFocused)
                .focusEffectDisabled()
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Theme.background, in: shape)
                .overlay(shape.strokeBorder(keyFocused ? Color.accentColor : Theme.border, lineWidth: keyFocused ? 1.5 : 1))
                .disabled(connectionBusy)
                .onSubmit(saveKey)
                .onAppear { if focusAPIKey || replacingKey { keyFocused = true } }
            Button(action: saveKey) {
                Text(store.checkingAPIKey ? "Checking key…" : "Save and use key")
                    .fontWeight(.medium)
                    .foregroundStyle(canSaveKey ? Theme.background : Theme.muted)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Color.white.opacity(canSaveKey ? 0.94 : 0.08), in: shape)
            }
            .buttonStyle(.plain)
            .disabled(!canSaveKey)
        }
        .font(.system(size: 13))
        .padding(.top, 4)
    }
    private func saveKey() {
        guard canSaveKey, keyTask == nil else { return }
        keyTask = Task {
            let saved = await store.connectAPIKey(keyInput, auth: auth)
            guard !Task.isCancelled else { return }
            keyTask = nil
            if saved {
                keyInput = ""
                replacingKey = false
                if focusAPIKey { onClose() }
            }
        }
    }
    private func clearKeyInput() {
        keyTask?.cancel()
        keyTask = nil
        keyInput = ""
        replacingKey = false
    }
    private var keyboard: some View {
        Group {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Show or hide QuickChat")
                    Text("Click to record a new shortcut.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                Spacer()
                ShortcutRecorder(hotkey: hotkey).frame(width: 155, height: 28)
            }
            if let error = hotkey.error { Text(error).font(.system(size: 12)).foregroundStyle(.orange) }
        }
    }
    private func shortcutHint(_ key: String, _ title: String) -> some View {
        HStack(spacing: 6) {
            Text(key).font(.system(size: 10, design: .monospaced)).padding(.horizontal, 5).padding(.vertical, 3)
                .background(.white.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 4))
            Text(title).font(.system(size: 11))
        }.foregroundStyle(Theme.muted)
    }
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.7).foregroundStyle(Theme.muted).padding(.leading, 2)
            VStack(alignment: .leading, spacing: 10, content: content)
                .font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(Theme.surface.opacity(0.65)).clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
        }
    }
}
