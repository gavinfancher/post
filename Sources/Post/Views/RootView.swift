import AppKit
import PostKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var window = WindowState()

    var body: some View {
        @Bindable var model = model
        Group {
            if !model.needsSetup {
                mail
            } else {
                VStack(spacing: 0) {
                    ChromeStrip(background: Theme.bg, reserveLights: true) { EmptyView() }
                    SetupView()
                }
            }
        }
        .environment(window)
        .background(WindowConfigurator(state: window))
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 900, minHeight: 560)
        .background(Theme.bg)
        .preferredColorScheme(ThemeState.shared.scheme)
        .tint(Theme.accent)
        .task {
            model.openComposeWindow = { id in openWindow(id: "compose", value: id) }
            await model.start()
        }
        .sheet(item: $model.linkPrompt) { p in LinkPromptView(prompt: p) }
        .sheet(item: $model.rawSource) { r in RawSourceView(source: r) }
        .onOpenURL { url in
            guard url.scheme?.lowercased() == "mailto" else { return }
            let p = UnsubscribeOptions.mailtoParts(url)
            model.compose(to: p.to, subject: p.subject, body: p.body)
        }
    }

    private var mail: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                ChromeStrip(background: Theme.side, reserveLights: true) {
                    Brand()
                    Spacer(minLength: 0)
                    IconButton(symbol: "square.and.pencil", help: "New message (⌘N)") { model.compose() }
                }
                SidebarView()
            }
            .background(Theme.side)
            .ignoresSafeArea(.container, edges: .top)
            .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 320)
            .toolbar(removing: .sidebarToggle)
        } content: {
            VStack(spacing: 0) {
                ChromeStrip(background: Theme.list) { SearchField() }
                ThreadListView()
            }
            .ignoresSafeArea(.container, edges: .top)
            .navigationSplitViewColumnWidth(min: 320, ideal: 410, max: 600)
        } detail: {
            VStack(spacing: 0) {
                ChromeStrip(background: Theme.bg) { DetailActions() }
                ThreadDetailView()
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .overlay { SettingsOverlay() }
        .overlay(alignment: .bottom) { ToastView() }
    }
}

/// Settings, over the mail in the same window: the mail dims behind it, and a click there, Esc or ✕ closes it.
struct SettingsOverlay: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            if model.settingsOpen {
                Color.black.opacity(0.62)
                    .contentShape(Rectangle())
                    .onTapGesture { model.settingsOpen = false }
                    .transition(.opacity)
                SettingsView()
                    .frame(maxWidth: 1180, maxHeight: 860)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.borderStrong, lineWidth: 1))
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 10)
                    .padding(.horizontal, 36).padding(.top, 44).padding(.bottom, 28)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: model.settingsOpen)
    }
}

/// The search box at the top of the list. ⌥⌘F or / puts the cursor in it; esc clears the search.
struct SearchField: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
            TextField("Search mail", text: $model.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($focused)
                .onSubmit { model.search(model.searchText) }
                .onExitCommand { model.searchText = ""; model.clearSearch(); focused = false }
            if !model.searchText.isEmpty {
                Button { model.searchText = ""; model.clearSearch() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.faint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? Theme.accent.opacity(0.6) : Theme.border, lineWidth: 1))
        .onChange(of: model.searchText) { _, t in if t.isEmpty { model.clearSearch() } }
        .onChange(of: model.focusSearch) { focused = true }
    }
}

/// Actions on the selected or open conversations, at the top of the reading pane.
struct DetailActions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let keys = model.targetKeys
        let labels = keys.map(model.labelsOf)
        let none = keys.isEmpty
        let inSpam = labels.contains { $0.contains(Gmail.spam) }
        let inTrash = labels.contains { $0.contains(Gmail.trash) }
        let inInbox = labels.contains { $0.contains(Gmail.inbox) }
        let unread = labels.contains { $0.contains(Gmail.unread) }
        let starred = !labels.isEmpty && labels.allSatisfy { $0.contains(Gmail.starred) }

        HStack(spacing: 2) {
            if inInbox || none {
                IconButton(symbol: "archivebox", help: "Archive (e)") { model.perform(.archive) }.disabled(none)
            } else if !inSpam && !inTrash {
                IconButton(symbol: "tray.and.arrow.down", help: "Move to Inbox") { model.perform(.moveToInbox) }
            }
            if inTrash {
                IconButton(symbol: "arrow.uturn.backward", help: "Restore") { model.perform(.restore) }
            } else {
                IconButton(symbol: "trash", help: "Move to Trash (#)") { model.perform(.trash) }.disabled(none)
            }
            if inSpam {
                IconButton(symbol: "checkmark.shield", help: "Not spam") { model.perform(.notSpam) }
            } else {
                IconButton(symbol: "xmark.octagon", help: "Mark as spam (!)") { model.perform(.spam) }.disabled(none)
            }
            IconButton(symbol: unread ? "envelope.open" : "envelope.badge", help: unread ? "Mark as read (u)" : "Mark as unread (u)") {
                model.toggleRead()
            }
            .disabled(none)
            IconButton(symbol: starred ? "star.fill" : "star", help: "Star (s)", active: starred, tint: Theme.star) { model.toggleStar() }
                .disabled(none)
            IconButton(symbol: "folder", help: "Move to folder and more") {
                FloatingMenu.shared.show(at: NSEvent.mouseLocation) { ThreadMenuView(keys: keys) }
            }
            .disabled(none)
        }
        .opacity(none ? 0.5 : 1)
    }
}

struct ToastView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let t = model.toast {
                HStack(spacing: 14) {
                    Text(t.message)
                        .font(.system(size: 12.5))
                        .foregroundStyle(t.isError ? Theme.danger : Theme.text)
                        .lineLimit(3)
                    if let undo = t.undo {
                        Button("Undo") { undo() }
                            .buttonStyle(.plain)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                    }
                    Button { model.toast = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        .buttonStyle(.plain).foregroundStyle(Theme.faint)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.elev))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(t.isError ? Theme.danger.opacity(0.4) : Theme.borderStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
                .padding(.bottom, 22)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(t.id)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.toast)
    }
}

/// Shown before opening a link that looks off: where it really goes, and why post is asking.
struct LinkPromptView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let prompt: LinkPrompt

    var body: some View {
        let host = LinkCleaner.displayHost(prompt.url)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: prompt.link.isSuspicious ? "exclamationmark.triangle.fill" : "link")
                    .foregroundStyle(prompt.link.isSuspicious ? Theme.danger : Theme.accent)
                Text(prompt.link.isSuspicious ? "This link isn't going where it says" : "Open this link?")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("IT GOES TO").font(Theme.mono(10, .medium)).tracking(1.2).foregroundStyle(Theme.faint)
                Text(host.isEmpty ? prompt.url.absoluteString : host)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(prompt.link.isSuspicious ? Theme.danger : Theme.text)
                Text(prompt.url.absoluteString)
                    .font(Theme.mono(11)).foregroundStyle(Theme.muted).textSelection(.enabled).lineLimit(4)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radiusSm).fill(Theme.panel2))

            VStack(alignment: .leading, spacing: 6) {
                if let claimed = prompt.link.claimedHost {
                    reason("The text says \(claimed), but the link goes to \(host).")
                }
                if let t = prompt.link.trackerHost {
                    reason("It passes through \(t), a click tracker, so the sender learns you clicked.")
                }
                if prompt.url.scheme?.lowercased() == "http" {
                    reason("It isn't encrypted (http, not https).")
                }
                if prompt.url.absoluteString != prompt.link.original, prompt.link.trackerHost == nil {
                    reason("post removed tracking from it before showing it here.")
                }
                reason("From \(prompt.sender.readable).")
            }
            HStack {
                Button("Copy link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(prompt.url.absoluteString, forType: .string)
                    dismiss()
                }
                .buttonStyle(QuietButtonStyle())
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Open in browser") {
                    NSWorkspace.shared.open(prompt.url)
                    dismiss()
                }
                .buttonStyle(QuietButtonStyle(prominent: !prompt.link.isSuspicious, danger: prompt.link.isSuspicious))
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(Theme.panel)
    }

    private func reason(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text("–").foregroundStyle(Theme.faint)
            Text(s).font(.system(size: 12.5)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct RawSourceView: View {
    @Environment(\.dismiss) private var dismiss
    let source: RawSource

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Original: \(source.title)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(source.text, forType: .string)
                }
                .buttonStyle(QuietButtonStyle())
                Button("Done") { dismiss() }.buttonStyle(QuietButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
            }
            .padding(14)
            Rectangle().fill(Theme.border).frame(height: 1)
            ScrollView([.vertical, .horizontal]) {
                Text(source.text)
                    .font(Theme.mono(11.5))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 760, height: 560)
        .background(Theme.bg)
    }
}

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ForEach(model.accounts) { a in
            let n = model.label(Gmail.inbox, in: a.id)?.threadsUnread ?? 0
            Text("\(a.email): \(n == 0 ? "nothing new" : "\(n) unread")")
        }
        Divider()
        Button("New Message") { NSApp.activate(ignoringOtherApps: true); model.compose() }
        Button("Check for New Mail") { Task { await model.checkForMail(manual: true) } }
        Button("Open post") {
            NSApp.activate(ignoringOtherApps: true)
            if !NSApp.windows.contains(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }) {
                openWindow(id: "main")
            }
        }
        Divider()
        Button("Quit post") { NSApp.terminate(nil) }
    }
}
