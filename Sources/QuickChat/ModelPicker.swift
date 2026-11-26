import AppKit
import QuickChatCore
import SwiftUI

struct ModelPicker: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var auth: AuthService
    @Binding var showing: Bool

    var body: some View {
        let title = store.loadingModels ? "Loading models…" : store.selectedModel?.display_name ?? "Choose model"
        Button { showing.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("k")
        .help("Search models (⌘K)")
        .accessibilityLabel("Choose model")
        .accessibilityValue(title)
        .disabled(store.busy || store.loadingModels)
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            ModelBrowser(catalog: store.models, selected: store.selectedModel?.slug, connection: auth.connection,
                         choose: { slug in
                if store.models[slug] != nil { store.setModel(slug) }
                showing = false
            }, refresh: {
                showing = false
                Task { await store.refreshModels(auth: auth) }
            }, close: { showing = false })
            .preferredColorScheme(.dark)
            .presentationBackground(Theme.surface)
        }
        .onChange(of: auth.connection) { showing = false }
        .onChange(of: store.busy) { showing = false }
        .onDisappear { showing = false }
    }
}

private struct ModelBrowser: View {
    enum Category: String { case more = "More models", experimental = "Experimental" }
    enum Row {
        case model(AvailableModel)
        case category(Category)
    }

    let catalog: ModelCatalog
    let selected: String?
    let connection: Connection?
    let choose: (String) -> Void
    let refresh: () -> Void
    let close: () -> Void

    @State private var query = ""
    @State private var category: Category?
    @State private var rows: [Row] = []
    @State private var highlighted = 0
    @State private var rowToReveal: Int?
    private let rowHeight: CGFloat = 27

    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var emptyMessage: String {
        guard !catalog.isEmpty else {
            return connection == nil ? "Connect to see available models" : "No models loaded"
        }
        switch connection {
        case .apiKey: return "No matches in this API project"
        case .chatGPT: return "No matches for this ChatGPT account"
        case nil: return "No matching models"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ModelSearchField(text: Binding(get: { query }, set: { query = $0; updateRows() }),
                                 command: handleCommand)
                    .frame(height: 28)
                Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).disabled(connection == nil)
                    .help("Refresh models").accessibilityLabel("Refresh models")
            }.padding(12)
            Divider()
            if let category, !searching {
                Button { goBack() } label: {
                    Label(category.rawValue, systemImage: "chevron.left")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 7)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("Back to all models")
            }
            if rows.isEmpty {
                Text(emptyMessage)
                    .foregroundStyle(.secondary).frame(height: 52)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows.indices, id: \.self) { index in
                                rowButton(rows[index], index: index)
                            }
                        }
                    }
                    .frame(height: rowHeight * CGFloat(min(rows.count, 12)))
                    .onChange(of: rowToReveal, initial: true) {
                        if let rowToReveal { proxy.scrollTo(rowToReveal); self.rowToReveal = nil }
                    }
                }.padding(6)
            }
        }
        .frame(width: 324)
        .onAppear { updateRows() }
    }

    private func rowButton(_ row: Row, index: Int) -> some View {
        Button { activate(row) } label: {
            HStack(spacing: 7) {
                switch row {
                case .model(let model):
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
                        .opacity(model.slug == selected ? 1 : 0).accessibilityHidden(true)
                    Text(model.display_name).lineLimit(1).truncationMode(.middle).help(model.slug)
                    Spacer(minLength: 0)
                case .category(let category):
                    Text(category.rawValue).padding(.leading, 18)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
            }
            .font(.system(size: 13)).padding(.horizontal, 9).frame(height: rowHeight)
            .background(index == highlighted ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onContinuousHover { if case .active = $0 { highlighted = index } }
    }

    private func updateRows() {
        if searching {
            rows = catalog.search(query).map(Row.model)
        } else {
            switch category {
            case .more: rows = catalog.more.map(Row.model)
            case .experimental: rows = catalog.experimental.map(Row.model)
            case nil:
                rows = catalog.primary.map(Row.model)
                if !catalog.more.isEmpty { rows.append(.category(.more)) }
                if !catalog.experimental.isEmpty { rows.append(.category(.experimental)) }
            }
        }
        highlighted = 0
        rowToReveal = 0
    }

    private func activate(_ row: Row) {
        switch row {
        case .model(let model): choose(model.slug)
        case .category(let group): category = group; updateRows()
        }
    }
    private func goBack() {
        let previous = category
        category = nil
        updateRows()
        if let index = rows.firstIndex(where: { if case .category(let group) = $0 { return group == previous }; return false }) {
            highlighted = index
            rowToReveal = index
        }
    }
    private func handleCommand(_ command: Selector) -> Bool {
        let row = rows.indices.contains(highlighted) ? rows[highlighted] : nil
        switch command {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            let step = command == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            highlighted = max(0, min(rows.count - 1, highlighted + step))
            rowToReveal = highlighted
        case #selector(NSResponder.insertNewline(_:)):
            if let row { activate(row) }
        case #selector(NSResponder.moveRight(_:)):
            guard query.isEmpty, case .category(let group) = row else { return false }
            activate(.category(group))
        case #selector(NSResponder.moveLeft(_:)):
            guard query.isEmpty, category != nil else { return false }
            goBack()
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }
}

// Keep the field editor active while arrow keys navigate the results.
// AppKit's editing delegate also preserves normal cursor and IME commands.
private struct ModelSearchField: NSViewRepresentable {
    @Binding var text: String
    let command: (Selector) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.delegate = context.coordinator
        field.placeholderString = "Search models"
        field.setAccessibilityLabel("Search models")
        field.controlSize = .large
        field.font = .systemFont(ofSize: 13)
        field.sendsSearchStringImmediately = true
        DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        return field
    }
    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: ModelSearchField
        init(_ parent: ModelSearchField) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { parent.text = field.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            !textView.hasMarkedText() && parent.command(selector)
        }
    }
}
