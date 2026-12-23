import AppKit
import PostKit
import SwiftUI

struct ThreadListView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.border).frame(height: 1)
            content
        }
        .background(Theme.list)
    }

    /// Shows only unread email when on: accent text on a soft accent background (off: quiet, no fill).
    private var unreadToggle: some View {
        let on = model.unreadOnly
        return Button { model.unreadOnly.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "envelope.badge").font(.system(size: 11))
                Text("Unread").font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(on ? Theme.accent : Theme.muted)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.accentSoft : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(on ? Theme.accent.opacity(0.45) : Theme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "Showing unread only. Click to show everything." : "Show only unread email")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.listTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(model.listSubtitle)
                    .font(Theme.mono(10.5))
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
            }
            Spacer()
            if model.selection.count <= 1 && !model.loading { unreadToggle }
            if model.activeSearch != nil {
                Button("Clear") { model.clearSearch() }.buttonStyle(QuietButtonStyle())
            } else if model.selection.count > 1 {
                Text("\(model.selection.count) selected").font(Theme.mono(11)).foregroundStyle(Theme.accent)
            } else if model.loading {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var content: some View {
        if model.threads.isEmpty {
            VStack(spacing: 10) {
                if model.loading {
                    ProgressView().controlSize(.small)
                } else if let e = model.listError {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.danger)
                    Text(e).font(.system(size: 12.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    Button("Try again") { Task { await model.reload() } }.buttonStyle(QuietButtonStyle())
                } else {
                    PixelArt(rows: PixelArt.envelope, size: 34, color: Theme.faint)
                    Text(emptyText).font(.system(size: 13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
            }
            .padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(model.groupedThreads, id: \.0) { group, rows in
                            Section {
                                ForEach(rows) { t in
                                    ThreadRow(thread: t, selected: model.selection.contains(t.key),
                                              accountColor: model.multipleAccounts && model.mailbox.accountId == nil
                                                  ? model.account(t.key.accountId).map { Color(hex: $0.color.hex) } : nil,
                                              showSnippet: model.prefs.showSnippets,
                                              sentView: model.mailbox.systemBox == .sent || model.mailbox.systemBox == .drafts,
                                              actions: model.prefs.config.reading.hoverActions) { a in hoverAction(a, t) }
                                        .id(t.key)
                                        .onTapGesture {
                                            let f = NSEvent.modifierFlags
                                            model.click(t.key, command: f.contains(.command), shift: f.contains(.shift))
                                        }
                                        .onRightClick { point in
                                            let keys = model.selection.contains(t.key) ? model.targetKeys : [t.key]
                                            FloatingMenu.shared.show(at: point) { ThreadMenuView(keys: keys) }
                                        }
                                        // Drag onto a folder in the sidebar to move it (the whole selection, if it's in it).
                                        .onDrag {
                                            model.draggingThreads = model.selection.contains(t.key) ? model.targetKeys : [t.key]
                                            return NSItemProvider(object: "post-threads" as NSString)
                                        }
                                }
                            } header: {
                                Text(group.uppercased())
                                    .font(Theme.mono(10, .medium))
                                    .tracking(1.2)
                                    .foregroundStyle(Theme.faint)
                                    .padding(.horizontal, 16)
                                    .padding(.top, 12)
                                    .padding(.bottom, 5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Theme.list)
                            }
                        }
                        if model.hasMore {
                            VStack(spacing: 8) {
                                if let e = model.loadMoreError {
                                    Text("Couldn't load older mail. \(e)").font(.system(size: 12)).foregroundStyle(Theme.muted)
                                        .multilineTextAlignment(.center)
                                    Button("Try again") { model.loadMore() }.buttonStyle(QuietButtonStyle())
                                } else {
                                    ProgressView().controlSize(.small)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            // Runs when it scrolls into view, and again if it's still in view after a page.
                            .task(id: "\(model.listStamp) \(model.loadingMore)") {
                                if model.loadMoreError == nil { model.loadMore() }
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
                .onChange(of: model.selection) { _, sel in
                    if sel.count == 1, let k = sel.first { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(k) } }
                }
            }
        }
    }

    /// A button on a row acts on that row alone, whatever else is selected.
    private func hoverAction(_ a: Config.HoverAction, _ t: ThreadSummary) {
        let keys = [t.key]
        switch a {
        case .read: Task { await model.apply(t.isUnread ? .markRead : .markUnread, to: keys) }
        case .archive: Task { await model.apply(.archive, to: keys) }
        case .trash: Task { await model.apply(.trash, to: keys) }
        case .star: Task { await model.apply(t.isStarred ? .unstar : .star, to: keys) }
        case .spam: Task { await model.apply(.spam, to: keys) }
        case .move: FloatingMenu.shared.show(at: NSEvent.mouseLocation) { ThreadMenuView(keys: keys, startMoving: true) }
        }
    }

    private var emptyText: String {
        let ids = model.mailbox.accountId.map { [$0] } ?? model.accounts.map(\.id)
        if !ids.isEmpty, ids.allSatisfy({ !model.isConnected($0) }) {
            return "Not signed in on this Mac, so there's no mail to show. Sign in again from the sidebar."
        }
        if model.offline { return "You're offline, and this isn't saved on this Mac." }
        if model.unreadOnly { return model.activeSearch != nil ? "Nothing unread matches that search." : "Nothing unread here." }
        if model.activeSearch != nil { return "Nothing matches that search." }
        switch model.mailbox.systemBox {
        case .inbox: return "Nothing in the inbox. Enjoy it."
        case .unread: return "Nothing unread."
        case .starred: return "No starred \(model.rowNoun)s. Press S on one to star it."
        case .drafts: return "No drafts."
        case .spam: return "No spam right now."
        case .trash: return "Trash is empty."
        case .sent: return "Nothing sent yet."
        default: return "Nothing here."
        }
    }

}

struct ThreadRow: View {
    let thread: ThreadSummary
    let selected: Bool
    let accountColor: Color?
    let showSnippet: Bool
    let sentView: Bool
    var actions: [Config.HoverAction] = []
    var onAction: (Config.HoverAction) -> Void = { _ in }
    @State private var hover = false

    var body: some View {
        let unread = thread.isUnread
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(unread ? Theme.accent : .clear)
                .frame(width: 7, height: 7)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(people)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if thread.messageCount > 1 {
                        Text("\(thread.messageCount)").font(Theme.mono(10.5)).foregroundStyle(Theme.faint).fixedSize()
                    }
                    if thread.hasDraft {
                        Text("Draft").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.danger.opacity(0.85))
                    }
                    Spacer(minLength: 6)
                    if let accountColor {
                        Circle().fill(accountColor).frame(width: 6, height: 6).help(thread.key.accountId)
                    }
                    Text(Format.short(thread.date))
                        .font(Theme.mono(10.5))
                        .foregroundStyle(Theme.faint)
                        .fixedSize()
                }
                Text(thread.subject.isEmpty ? "(no subject)" : thread.subject)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if showSnippet, !thread.snippet.isEmpty {
                    Text(thread.snippet)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.faint)
                        .lineLimit(2)
                }
                if thread.hasAttachments || thread.isStarred {
                    HStack(spacing: 5) {
                        if thread.hasAttachments {
                            Image(systemName: "paperclip").font(.system(size: 11)).foregroundStyle(Theme.faint)
                        }
                        Spacer()
                        if thread.isStarred {
                            Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(Theme.star)
                        }
                    }
                    .padding(.top, 3)
                }
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 14)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusSm)
                .fill(selected ? Theme.accentSoft : hover ? Theme.panel : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusSm)
                .strokeBorder(selected ? Theme.accent.opacity(0.28) : .clear, lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            if hover && !actions.isEmpty {
                HoverBar(actions: actions, unread: thread.isUnread, starred: thread.isStarred, onAction: onAction)
                    .padding(.top, 5).padding(.trailing, 8)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }

    private var people: String {
        if sentView {
            let to = thread.recipients.map(\.shortName)
            return to.isEmpty ? "(no recipients)" : "To: " + to.joined(separator: ", ")
        }
        if thread.senders.count == 1 { return thread.senders[0].displayName }
        let names = thread.senders.map(\.shortName)
        if names.count <= 3 { return names.joined(separator: ", ") }
        return "\(names[0]) … \(names.suffix(2).joined(separator: ", "))"
    }
}

/// The buttons on a row under the pointer (`reading.hoverActions`).
struct HoverBar: View {
    let actions: [Config.HoverAction]
    let unread: Bool
    let starred: Bool
    let onAction: (Config.HoverAction) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(actions, id: \.self) { a in
                let (symbol, help) = Self.look(a, unread: unread, starred: starred)
                IconButton(symbol: symbol, help: help, active: a == .star && starred, tint: Theme.star) { onAction(a) }
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.elev))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
    }

    static func look(_ a: Config.HoverAction, unread: Bool = true, starred: Bool = false) -> (symbol: String, help: String) {
        switch a {
        case .read: return unread ? ("envelope.open", "Mark read") : ("envelope.badge", "Mark unread")
        case .archive: return ("archivebox", "Archive")
        case .trash: return ("trash", "Move to Trash")
        case .star: return starred ? ("star.fill", "Unstar") : ("star", "Star")
        case .spam: return ("xmark.octagon", "Mark as spam")
        case .move: return ("folder", "Move to folder…")
        }
    }

    /// For Settings: what each one is called.
    static func name(_ a: Config.HoverAction) -> String {
        switch a {
        case .read: return "Read / unread"
        case .archive: return "Archive"
        case .trash: return "Delete"
        case .star: return "Star"
        case .spam: return "Spam"
        case .move: return "Move to folder"
        }
    }
}

/// The actions for one or more conversations, as a context menu or toolbar menu.
