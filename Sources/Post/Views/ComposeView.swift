import PostKit
import SwiftUI
import UniformTypeIdentifiers

/// The compose window. Plain text only, on purpose: nothing in a message post sends can track the reader.
struct ComposeWindow: View {
    @Environment(AppModel.self) private var model
    let id: UUID?

    var body: some View {
        if let id, let c = model.composers[id] {
            ComposeView(c: c)
        } else {
            VStack(spacing: 10) {
                PixelArt(rows: PixelArt.envelope, size: 30, color: Theme.faint)
                Text("This draft isn't open any more. It's in Drafts if it was saved.")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
            .frame(minWidth: 420, minHeight: 200)
            .background(Theme.bg)
        }
    }
}

struct ComposeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Bindable var c: ComposeModel
    @FocusState private var focus: Field?
    @State private var importing = false
    @State private var dropping = false

    enum Field: Hashable { case to, cc, bcc, subject, body }

    var body: some View {
        VStack(spacing: 0) {
            fields
            Rectangle().fill(Theme.border).frame(height: 1)
            TextEditor(text: $c.body)
                .font(.system(size: 14))
                .foregroundStyle(Theme.ink)
                .scrollContentBackground(.hidden)
                .lineSpacing(3)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .focused($focus, equals: .body)
                .background(Theme.panel)
            if !c.attachments.isEmpty || !c.missing.isEmpty || c.loadingAttachments > 0 { attachmentBar }
            footer
        }
        .background(Theme.panel)
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: Theme.radius)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Theme.accentSoft.opacity(0.4))
                    .overlay(Text("Drop to attach").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.accent))
                    .padding(8)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            urls.forEach(c.attach)
            return !urls.isEmpty
        } isTargeted: { dropping = $0 }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { urls.forEach(c.attach) }
        }
        .frame(minWidth: 560, minHeight: 440)
        .navigationTitle(c.windowTitle)
        .preferredColorScheme(ThemeState.shared.scheme)
        .tint(Theme.accent)
        .onAppear { focus = c.focusBody ? .body : (c.to.isEmpty ? .to : .subject) }
        .onChange(of: c.to) { c.changed() }
        .onChange(of: c.cc) { c.changed() }
        .onChange(of: c.bcc) { c.changed() }
        .onChange(of: c.subject) { c.changed() }
        .onChange(of: c.body) { c.changed() }
        .onChange(of: c.closed) { _, closed in if closed { dismiss() } }
        .onDisappear { model.composeClosed(c) }
        .background(KeyboardShortcutButtons(send: send, attach: { importing = true }))
    }

    private var fields: some View {
        VStack(spacing: 0) {
            if model.multipleAccounts {
                fieldRow("From") {
                    Dropdown(selection: c.accountId,
                             sections: [.init(items: model.accounts.map { (value: $0.id, label: $0.email) })]) { c.sendFrom($0) }
                    Spacer()
                }
            }
            fieldRow("To") { AddressField(text: $c.to, focus: $focus, field: .to) }
            fieldRow("Cc") { AddressField(text: $c.cc, focus: $focus, field: .cc) }
            fieldRow("Bcc") { AddressField(text: $c.bcc, focus: $focus, field: .bcc) }
            fieldRow("Subject") {
                TextField("", text: $c.subject)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, weight: .medium))
                    .focused($focus, equals: .subject)
                    .onSubmit { focus = .body }
            }
        }
        .background(Theme.bg)
    }

    private func fieldRow<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(Theme.mono(10.5))
                .foregroundStyle(Theme.faint)
                .frame(width: 52, alignment: .trailing)
            content()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private var attachmentBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(c.attachments) { a in
                    HStack(spacing: 6) {
                        Image(systemName: Format.symbol(forMime: a.mimeType, name: a.filename)).foregroundStyle(Theme.accent)
                        Text(a.filename).lineLimit(1)
                        Text(Format.size(a.data.count)).font(Theme.mono(10)).foregroundStyle(Theme.faint)
                        Button {
                            c.attachments.removeAll { $0.id == a.id }
                            c.changed()
                        } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                            .buttonStyle(.plain).foregroundStyle(Theme.faint)
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Capsule().fill(Theme.panel2))
                    .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
                }
                ForEach(c.missing, id: \.self) { name in
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("\(name) couldn't be loaded").lineLimit(1)
                        Button { c.missing.removeAll { $0 == name } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                            .buttonStyle(.plain).help("Send without it")
                    }
                    .font(.system(size: 12)).foregroundStyle(Theme.danger)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Capsule().fill(Theme.panel2))
                    .overlay(Capsule().strokeBorder(Theme.danger.opacity(0.5), lineWidth: 1))
                }
                if c.loadingAttachments > 0 {
                    ProgressView().controlSize(.small)
                    Text("Adding attachments…").font(.system(size: 12)).foregroundStyle(Theme.faint)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.never)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(action: send) {
                HStack(spacing: 6) {
                    Image(systemName: "paperplane.fill")
                    Text("Send")
                }
            }
            .buttonStyle(QuietButtonStyle(prominent: true))
            .disabled(c.loadingAttachments > 0)
            .help("Send (⌘↩)")

            IconButton(symbol: "paperclip", help: "Attach files (⇧⌘A)") { importing = true }

            statusText
            Spacer()
            Text("plain text").font(Theme.mono(10)).foregroundStyle(Theme.faint)
                .help("post sends plain text, so nothing in your message can track whoever reads it.")
            IconButton(symbol: "trash", help: "Discard draft") {
                Task { await model.discard(c) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.bg)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    @ViewBuilder
    private var statusText: some View {
        switch c.status {
        case .idle: EmptyView()
        case .saving: Text("saving…").font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
        case .saved: Text("saved to Drafts").font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
        case .failed(let e): Text(e).font(.system(size: 11.5)).foregroundStyle(Theme.danger).lineLimit(2)
        }
    }

    private func send() {
        guard c.loadingAttachments == 0 else { return }
        model.send(c)
    }
}

/// Hidden buttons that give the compose window its ⌘↩ and ⇧⌘A shortcuts.
private struct KeyboardShortcutButtons: View {
    let send: () -> Void
    let attach: () -> Void
    var body: some View {
        ZStack {
            Button("Send", action: send).keyboardShortcut(.return, modifiers: .command)
            Button("Attach", action: attach).keyboardShortcut("a", modifiers: [.command, .shift])
        }
        .opacity(0)
        .allowsHitTesting(false)
    }
}

/// A comma-separated address field that suggests people from mail you've already seen (kept in memory
/// only; post never reads your contacts).
struct AddressField: View {
    @Environment(AppModel.self) private var model
    @Binding var text: String
    var focus: FocusState<ComposeView.Field?>.Binding
    let field: ComposeView.Field

    private var current: String {
        String(text.split(separator: ",", omittingEmptySubsequences: false).last ?? "").trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .focused(focus, equals: field)
                .onSubmit { if let first = suggestions.first { pick(first) } }
            if focus.wrappedValue == field, !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions) { a in
                        Button { pick(a) } label: {
                            HStack(spacing: 8) {
                                Avatar(address: a.email, name: a.displayName, size: 18)
                                Text(a.name ?? a.email).font(.system(size: 12.5)).foregroundStyle(Theme.text)
                                if a.name != nil { Text(a.email).font(.system(size: 12)).foregroundStyle(Theme.faint) }
                                Spacer()
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: Theme.radiusSm).fill(Theme.elev))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusSm).strokeBorder(Theme.borderStrong, lineWidth: 1))
            }
        }
    }

    private var suggestions: [MailAddress] {
        let already = Set(MailAddress.parseList(text).map(\.id))
        return model.suggestions(for: current).filter { !already.contains($0.id) || current.contains("@") == false }
    }

    private func pick(_ a: MailAddress) {
        var parts = text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        if parts.isEmpty { parts = [""] }
        parts[parts.count - 1] = (parts.count > 1 ? " " : "") + a.typed
        text = parts.joined(separator: ",") + ", "
    }
}
