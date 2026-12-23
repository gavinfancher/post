import PostKit
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    /// Drawn as a picture in Settings: no footer.
    var preview = false
    @State private var showMore: Set<String> = []
    /// What's being dragged and what it's over, by drag id ("box:inbox", "folder:me@x.io|org/homelab", …).
    @State private var dragging: String?
    @State private var hovering: String?
    @State private var folderDrop: FolderDrop.Target?

    /// Something being renamed: a name in `sidebar.names`, a favorite, or a folder (renamed in Gmail).
    enum Rename: Equatable {
        case name(key: String, current: String)
        case favorite(index: Int, current: String)
        case folder(account: String, path: String)
        var current: String {
            switch self {
            case .name(_, let c), .favorite(_, let c): return c
            case .folder(_, let p): return p
            }
        }
    }

    private var cfg: Config.Sidebar { model.prefs.config.sidebar }
    private func name(_ key: String, _ fallback: String) -> String { cfg.names[key] ?? fallback }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(cfg.sections, id: \.self) { section in
                        switch section {
                        case .favorites: favoritesSection
                        case .allAccounts: allAccountsSection
                        case .accounts: ForEach(model.accounts) { a in accountSection(a) }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 10)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)

            if !preview { footer }
        }
        .background(Theme.side)
    }

    // MARK: sections

    @ViewBuilder
    private var favoritesSection: some View {
        let favorites = cfg.favorites.enumerated().compactMap { i, f in resolve(f).map { (i, $0.0, $0.1) } }
        if !favorites.isEmpty {
            header("favorites", "Favorites")
            ForEach(favorites, id: \.0) { i, box, title in
                row(box, title: title, favoriteIndex: i)
                    .reorderable("fav:\(i)", dragging: $dragging, hovering: $hovering, accepts: { $0.hasPrefix("fav:") }) { from, _, below in
                        guard let f = Int(from.dropFirst(4)) else { return }
                        model.prefs.update { c in
                            guard c.sidebar.favorites.indices.contains(f), c.sidebar.favorites.indices.contains(i) else { return }
                            let target = c.sidebar.favorites[i]
                            let item = c.sidebar.favorites.remove(at: f)
                            let at = (c.sidebar.favorites.firstIndex(of: target) ?? c.sidebar.favorites.count) + (below ? 1 : 0)
                            c.sidebar.favorites.insert(item, at: min(at, c.sidebar.favorites.count))
                        }
                    }
            }
            Spacer().frame(height: 12)
        }
    }

    @ViewBuilder
    private var allAccountsSection: some View {
        if model.multipleAccounts && cfg.showAllAccounts && !cfg.allAccounts.isEmpty {
            header("allAccounts", "All accounts")
            ForEach(cfg.allAccounts, id: \.self) { b in
                row(.system(SystemBox(b)))
                    .reorderable("all:\(b.rawValue)", dragging: $dragging, hovering: $hovering, accepts: { $0.hasPrefix("all:") }) { from, _, below in
                        guard let moving = Config.Box(rawValue: String(from.dropFirst(4))) else { return }
                        model.prefs.update { c in
                            c.sidebar.allAccounts.removeAll { $0 == moving }
                            let at = (c.sidebar.allAccounts.firstIndex(of: b) ?? c.sidebar.allAccounts.count) + (below ? 1 : 0)
                            c.sidebar.allAccounts.insert(moving, at: min(at, c.sidebar.allAccounts.count))
                        }
                    }
            }
            Spacer().frame(height: 12)
        }
    }

    private func header(_ key: String, _ fallback: String) -> some View {
        SidebarHeader(title: name(key, fallback))
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onRightClick { p in menu(at: p, account: nil, rename: .name(key: key, current: name(key, fallback))) }
    }

    /// A favorite as something the sidebar can show; nil when its account or folder is gone.
    private func resolve(_ f: Config.Favorite) -> (Mailbox, String)? {
        if let b = f.box {
            if let acct = f.account, model.account(acct) == nil { return nil }
            let box = Mailbox.system(SystemBox(b), f.account)
            let suffix = f.account != nil && model.multipleAccounts ? " · " + (f.account!.split(separator: "@").first.map(String.init) ?? "") : ""
            return (box, f.name ?? model.title(box) + suffix)
        }
        guard let path = f.folder, let acct = f.account ?? model.accounts.first?.id,
              let l = model.userLabels(acct).first(where: { $0.name == path }) else { return nil }
        let box = Mailbox(accountId: acct, kind: .label(id: l.id, name: l.name))
        return (box, f.name ?? box.title)
    }

    @ViewBuilder
    private func accountSection(_ a: AccountInfo) -> some View {
        let open = !cfg.closedAccounts.contains(a.id)
        Button {
            model.prefs.update { c in
                if open { c.sidebar.closedAccounts.append(a.id) } else { c.sidebar.closedAccounts.removeAll { $0 == a.id } }
            }
        } label: {
            HStack(spacing: 7) {
                if cfg.showAccountColors { Circle().fill(Color(hex: a.color.hex)).frame(width: 7, height: 7) }
                Text(name(a.id, a.email))
                    .font(Theme.mono(10.5, .medium))
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onRightClick { p in menu(at: p, account: a.id, rename: .name(key: a.id, current: name(a.id, a.email))) }
        .reorderable("acct:\(a.id)", dragging: $dragging, hovering: $hovering, accepts: { $0.hasPrefix("acct:") }) { from, _, below in
            let moving = String(from.dropFirst(5))
            model.prefs.update { c in
                guard let f = c.accounts.firstIndex(where: { $0.id == moving }) else { return }
                let item = c.accounts.remove(at: f)
                let at = (c.accounts.firstIndex(where: { $0.id == a.id }) ?? c.accounts.count) + (below ? 1 : 0)
                c.accounts.insert(item, at: min(at, c.accounts.count))
            }
        }

        if let err = model.accountErrors[a.id] {
            VStack(alignment: .leading, spacing: 6) {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.isConnected(a.id) {
                    Button(model.signingIn ? "Waiting for your browser…" : "Sign in again") { model.signIn() }
                        .buttonStyle(QuietButtonStyle(prominent: true))
                        .disabled(model.signingIn)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
        }

        if open {
            ForEach(cfg.boxes, id: \.self) { b in boxRow(b, account: a.id) }
            if !cfg.more.isEmpty {
                let more = showMore.contains(a.id)
                if more {
                    ForEach(cfg.more, id: \.self) { b in boxRow(b, account: a.id) }
                }
                Button {
                    if more { showMore.remove(a.id) } else { showMore.insert(a.id) }
                } label: {
                    HStack(spacing: 9) {
                        if cfg.showIcons { Image(systemName: more ? "chevron.up" : "ellipsis").font(.system(size: 11)).frame(width: 16) }
                        Text(more ? "Less" : name("more", "More")).font(.system(size: 13))
                        Spacer()
                    }
                    .foregroundStyle(Theme.faint)
                    .padding(.horizontal, 8)
                    .frame(height: SidebarRow.height(cfg.density))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onRightClick { p in menu(at: p, account: nil, rename: .name(key: "more", current: name("more", "More"))) }
            }

            if cfg.showFolders {
                if cfg.sectionTitles {
                    HStack {
                        Text(name("folders", "Folders").uppercased()).font(Theme.mono(10, .medium)).tracking(1.2).foregroundStyle(Theme.faint)
                        Spacer()
                        Button {
                            newFolder(in: a.id, parent: nil)
                        } label: {
                            Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint)
                        }
                        .buttonStyle(.plain)
                        .help("New folder")
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
                    .padding(.bottom, 3)
                    .contentShape(Rectangle())
                    .background(RoundedRectangle(cornerRadius: 7).fill(Theme.accent.opacity(folderDrop == .top(a.id) ? 0.16 : 0)))
                    .onRightClick { p in menu(at: p, account: a.id, rename: .name(key: "folders", current: name("folders", "Folders"))) }
                    // Drop a folder on the heading to take it out of its parent, to the top level.
                    .onDrop(of: [.plainText, .utf8PlainText, .text], delegate: TopLevelDrop(
                        account: a.id,
                        dragging: $dragging,
                        state: $folderDrop) { moving in
                            dragging = nil
                            Task { await model.renameFolder(moving, to: FolderNode.lastComponent(moving), in: a.id) }
                        })
                } else {
                    Spacer().frame(height: 8)
                }
                let hidden = Set(cfg.hiddenFolders)
                let tree = FolderNode.tree(model.userLabels(a.id).filter { l in
                    !hidden.contains { l.name == $0 || l.name.hasPrefix($0 + "/") }
                }, order: cfg.folderOrder)
                ForEach(FolderNode.visible(tree, closed: closed(a.id))) { item in
                    folderRow(item, account: a.id, tree: tree)
                }
                if tree.isEmpty && cfg.sectionTitles {
                    Text("No folders yet.").font(.system(size: 12)).foregroundStyle(Theme.faint).padding(.horizontal, 8).padding(.vertical, 3)
                }
            }
            Spacer().frame(height: 10)
        }
    }

    /// A box in an account. Dragging it among the others reorders them; dropping it on one under More
    /// moves it under More, and the other way round.
    private func boxRow(_ b: Config.Box, account: String) -> some View {
        row(.system(SystemBox(b), account))
            .reorderable("box:\(b.rawValue)|\(account)", dragging: $dragging, hovering: $hovering, accepts: { $0.hasPrefix("box:") }) { from, _, below in
                guard let moving = Config.Box(rawValue: String(from.dropFirst(4).prefix { $0 != "|" })), moving != b else { return }
                let d = below ? 1 : 0
                model.prefs.update { c in
                    c.sidebar.boxes.removeAll { $0 == moving }
                    c.sidebar.more.removeAll { $0 == moving }
                    if let i = c.sidebar.boxes.firstIndex(of: b) { c.sidebar.boxes.insert(moving, at: i + d) }
                    else if let i = c.sidebar.more.firstIndex(of: b) { c.sidebar.more.insert(moving, at: i + d) }
                }
            }
    }

    /// Folded-shut folders are in the config (by path, the same in every account), so a new machine opens the same way.
    private func closed(_ account: String) -> Set<String> { Set(cfg.closedFolders) }

    private func toggle(_ path: String, in account: String) {
        model.prefs.update { c in
            if c.sidebar.closedFolders.contains(path) { c.sidebar.closedFolders.removeAll { $0 == path } }
            else { c.sidebar.closedFolders.append(path) }
        }
    }

    private static func parent(_ path: String) -> String {
        path.split(separator: "/").dropLast().joined(separator: "/")
    }

    private func folderRow(_ item: FolderNode.Visible, account: String, tree: [FolderNode]) -> some View {
        let n = item.node
        let box = n.labelId.map { Mailbox(accountId: account, kind: .label(id: $0, name: n.path)) }
        let parent = Self.parent(n.path)
        return HStack(spacing: 0) {
            // The disclosure arrow sits in its own column, so names line up whether or not a folder has children.
            Group {
                if !n.children.isEmpty {
                    Button { toggle(n.path, in: account) } label: {
                        Image(systemName: item.open ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Theme.faint)
                            .frame(width: 14, height: SidebarRow.height(cfg.density)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Spacer().frame(width: 14)
                }
            }
            .padding(.leading, CGFloat(item.depth) * 14)
            SidebarRow(box: box ?? Mailbox(accountId: account, kind: .label(id: "", name: n.path)),
                       selected: box != nil && model.mailbox == box, count: count(box),
                       symbol: "folder", title: n.name, style: style) {
                if let box { model.select(box) } else { toggle(n.path, in: account) }
            }
        }
        .onRightClick { p in menu(at: p, account: account, folder: n.path) }
        .overlay(RoundedRectangle(cornerRadius: 7).fill(Theme.accent.opacity(folderDrop == .into(n.path) ? 0.16 : 0)))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.accent.opacity(folderDrop == .into(n.path) ? 0.8 : 0), lineWidth: 1))
        // Reordering among its neighbors: a line where it will go, not an outline (that means "inside").
        .overlay(alignment: folderDrop == .beside(n.path, below: true) ? .bottom : .top) {
            if folderDrop == .beside(n.path, below: true) || folderDrop == .beside(n.path, below: false) {
                InsertionLine().padding(.leading, CGFloat(item.depth) * 14 + 14)
                    .offset(y: folderDrop == .beside(n.path, below: true) ? 3.5 : -3.5)
            }
        }
        .onDrag {
            model.draggingThreads = nil
            dragging = "folder:\(account)|\(n.path)"
            return NSItemProvider(object: dragging! as NSString)
        }
        .onDrop(of: [.plainText, .utf8PlainText, .text], delegate: FolderDrop(
            path: n.path, labelId: n.labelId, account: account, rowHeight: style.height,
            dragging: $dragging, model: model,
            isSibling: { Self.parent($0) == parent },
            state: $folderDrop,
            perform: { kind in
                switch kind {
                case .threads(let keys):
                    model.draggingThreads = nil
                    if let id = n.labelId { Task { await model.apply(.moveToLabel(id), to: keys) } }
                case .nest(let moving):
                    let target = n.path + "/" + FolderNode.lastComponent(moving)
                    Task { await model.renameFolder(moving, to: target, in: account) }
                case .reorder(let moving, let below):
                    var siblings = FolderNode.siblings(of: n.path, in: tree).map(\.path)
                    siblings.removeAll { $0 == moving }
                    let at = (siblings.firstIndex(of: n.path) ?? siblings.count) + (below ? 1 : 0)
                    siblings.insert(moving, at: min(at, siblings.count))
                    model.prefs.update { c in
                        c.sidebar.folderOrder = c.sidebar.folderOrder.filter { !siblings.contains($0) } + siblings
                    }
                }
                dragging = nil
            }))
    }

    private var style: SidebarRow.Style { SidebarRow.Style(height: SidebarRow.height(cfg.density), icons: cfg.showIcons) }

    private func count(_ box: Mailbox?) -> Int {
        guard let box, cfg.counts != .none else { return 0 }
        return model.unreadCount(box)
    }

    private func row(_ box: Mailbox, title: String? = nil, favoriteIndex: Int? = nil) -> some View {
        SidebarRow(box: box, selected: model.mailbox == box, count: count(box), title: title ?? model.title(box), style: style) {
            model.select(box)
        }
        .onRightClick { p in
            let shown = title ?? model.title(box)
            if let i = favoriteIndex {
                menu(at: p, account: box.accountId, favoriteIndex: i, rename: .favorite(index: i, current: shown))
            } else if case .label(_, let name) = box.kind {
                menu(at: p, account: box.accountId, folder: name)
            } else if let b = box.systemBox {
                menu(at: p, account: box.accountId, box: Config.Box(b), rename: .name(key: b.rawValue, current: shown))
            }
        }
    }

    // MARK: renaming

    /// Folder names are shown and edited without their path: "europe-trip-2026", not
    /// "old/trips/europe-trip-2026". Where a folder sits is changed by dragging it.
    static func leaf(_ path: String) -> String { FolderNode.lastComponent(path) }
    /// A name typed for a folder: no slashes (they'd nest it somewhere unexpected), no stray spaces.
    static func cleanName(_ s: String) -> String {
        s.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func startRename(_ r: Rename) {
        switch r {
        case .folder(let account, let path):
            let parent = Self.parent(path)
            PostDialog.shared.show(.init(
                title: "Rename folder",
                field: .init(text: Self.leaf(path), placeholder: "Folder name",
                             context: parent.isEmpty ? nil : "Inside \(Self.leaf(parent))"),
                confirm: "Rename",
                onConfirm: { text in
                    let name = Self.cleanName(text)
                    guard !name.isEmpty, name != Self.leaf(path) else { return }
                    Task { await model.renameFolder(path, to: parent.isEmpty ? name : parent + "/" + name, in: account) }
                }))
        case .name(let key, let current):
            PostDialog.shared.show(.init(
                title: "Rename “\(current)”",
                message: "Only post uses this name; Gmail doesn't change.",
                field: .init(text: current, placeholder: "Name"),
                confirm: "Rename",
                extra: [("Use the default", { model.prefs.update { $0.sidebar.names[key] = nil } })],
                onConfirm: { text in
                    let t = text.trimmingCharacters(in: .whitespaces)
                    model.prefs.update { $0.sidebar.names[key] = t.isEmpty ? nil : t }
                }))
        case .favorite(let i, let current):
            let clear = {
                model.prefs.update { c in if c.sidebar.favorites.indices.contains(i) { c.sidebar.favorites[i].name = nil } }
            }
            PostDialog.shared.show(.init(
                title: "Rename “\(current)”",
                message: "Only post uses this name; Gmail doesn't change.",
                field: .init(text: current, placeholder: "Name"),
                confirm: "Rename",
                extra: [("Use the default", clear)],
                onConfirm: { text in
                    let t = text.trimmingCharacters(in: .whitespaces)
                    model.prefs.update { c in
                        if c.sidebar.favorites.indices.contains(i) { c.sidebar.favorites[i].name = t.isEmpty ? nil : t }
                    }
                }))
        }
    }

    private func newFolder(in account: String, parent: String?) {
        PostDialog.shared.show(.init(
            title: "New folder",
            field: .init(text: "", placeholder: "Folder name", context: parent.map { "Inside \(Self.leaf($0))" }),
            confirm: "Make folder",
            onConfirm: { text in
                let name = Self.cleanName(text)
                guard !name.isEmpty else { return }
                Task { await model.createLabel(parent.map { $0 + "/" + name } ?? name, in: account) }
            }))
    }

    private func confirmDelete(_ path: String, in account: String) {
        let (folders, rules) = model.deletionImpact(path, in: account)
        var parts: [String] = []
        let inside = folders.count - 1
        if inside > 0 { parts.append("The \(inside) folder\(inside == 1 ? "" : "s") inside it go\(inside == 1 ? "es" : "") too.") }
        parts.append("No email is deleted: anything in \(inside > 0 ? "them" : "it") stays in Archive and any other folders it's in.")
        if !rules.isEmpty {
            parts.append("\(rules.count == 1 ? "The rule" : "These rules") \(rules.map { "“\($0)”" }.joined(separator: ", ")) file\(rules.count == 1 ? "s" : "") mail into it and will be switched off.")
        }
        PostDialog.shared.show(.init(
            title: "Delete “\(Self.leaf(path))”?",
            message: parts.joined(separator: " "),
            confirm: "Delete folder",
            destructive: true,
            onConfirm: { _ in Task { await model.deleteFolder(path, in: account) } }))
    }

    // MARK: right-click

    private func menu(at point: NSPoint, account: String?, box: Config.Box? = nil, folder: String? = nil,
                      favoriteIndex: Int? = nil, rename: Rename? = nil) {
        let prefs = model.prefs
        let fav: Config.Favorite? = favoriteIndex.flatMap { prefs.config.sidebar.favorites.indices.contains($0) ? prefs.config.sidebar.favorites[$0] : nil }
            ?? ((box != nil || folder != nil) ? Config.Favorite(account: account, box: box, folder: folder) : nil)
        let same: (Config.Favorite) -> Bool = { f in f.account == fav?.account && f.box == fav?.box && f.folder == fav?.folder }
        let isFavorite = favoriteIndex != nil || prefs.config.sidebar.favorites.contains(where: same)
        let renameAction: Rename? = rename ?? (folder != nil && account != nil ? .folder(account: account!, path: folder!) : nil)
        FloatingMenu.shared.show(at: point) {
            SidebarMenuView(
                isTarget: fav != nil,
                isFavorite: isFavorite,
                folder: folder,
                toggleFavorite: {
                    prefs.update { c in
                        if let i = favoriteIndex { if c.sidebar.favorites.indices.contains(i) { c.sidebar.favorites.remove(at: i) } }
                        else if let i = c.sidebar.favorites.firstIndex(where: same) { c.sidebar.favorites.remove(at: i) }
                        else if let fav { c.sidebar.favorites.append(fav) }
                    }
                },
                rename: renameAction.map { r in { startRename(r) } },
                hide: favoriteIndex != nil ? nil : {
                    prefs.update { c in
                        if let folder { c.sidebar.hiddenFolders.append(folder) }
                        else if let box, account != nil { c.sidebar.boxes.removeAll { $0 == box }; c.sidebar.more.removeAll { $0 == box } }
                        else if let box { c.sidebar.allAccounts.removeAll { $0 == box } }
                    }
                },
                newFolder: account.flatMap { a in favoriteIndex != nil ? nil : { newFolder(in: a, parent: folder) } },
                delete: folder.flatMap { f in account.map { a in { confirmDelete(f, in: a) } } },
                customize: {
                    model.openSettings(tab: "sidebar")
                })
        }
    }

    /// What post is doing: loading mail ahead (how much, and a bar), checking, offline, or up to date.
    private var footer: some View {
        let load = model.disconnectedCount > 0 || model.offline ? nil : model.loader.overall
        return VStack(spacing: 6) {
            if let load { LoadBar(done: load.done, total: load.total).padding(.top, 2) }
            footerRow(load)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private func footerRow(_ load: MailLoader.Progress?) -> some View {
        HStack(spacing: 6) {
            if model.isDemo {
                Text("DEMO").font(Theme.mono(10, .semibold)).tracking(1.5).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Theme.accentSoft))
                    .fixedSize()
            }
            if let load {
                VStack(alignment: .leading, spacing: 1) {
                    Text("loading mail").foregroundStyle(Theme.muted)
                    Text("\(load.done.formatted()) of \(load.total.formatted())").foregroundStyle(Theme.faint)
                }
                .font(Theme.mono(10.5))
                .monospacedDigit()
                .lineLimit(1)
                .help("Loading your recent mail, newest first. Choose how far back in Settings › Storage.")
            } else {
                Text(model.disconnectedCount > 0 ? "not signed in" : model.offline ? "offline" : model.loading ? "checking…" : "up to date")
                    .font(Theme.mono(10.5))
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            IconButton(symbol: "arrow.clockwise", help: "Check for new mail (⇧⌘N)") {
                Task { await model.checkForMail(manual: true) }
            }
            IconButton(symbol: "gearshape", help: "Settings (⌘,)") { model.openSettings() }
        }
    }
}

/// A thin progress bar.
struct LoadBar: View {
    let done: Int
    let total: Int

    var body: some View {
        let part = total > 0 ? min(1, Double(done) / Double(total)) : 0
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.panel2)
                Capsule().fill(Theme.accent).frame(width: max(4, g.size.width * part))
            }
        }
        .frame(height: 4)
        .animation(.easeOut(duration: 0.3), value: part)
        .accessibilityElement()
        .accessibilityLabel("Loading mail")
        .accessibilityValue("\(Int(part * 100)) percent")
    }
}

struct SidebarHeader: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .font(Theme.mono(10, .medium))
            .tracking(1.2)
            .foregroundStyle(Theme.faint)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
    }
}

struct SidebarRow: View {
    struct Style { var height: CGFloat = 27; var icons = true }

    static func height(_ d: Config.Density) -> CGFloat {
        switch d { case .compact: 23; case .comfortable: 27; case .spacious: 32 }
    }

    let box: Mailbox
    let selected: Bool
    let count: Int
    var dot: Color?
    var indent: CGFloat = 0
    var symbol: String? = nil
    var title: String? = nil
    var style = Style()
    let action: () -> Void
    @State private var hover = false

    // A tap, not a Button: a Button keeps the mouse to itself, so the row could never be dragged.
    var body: some View {
        Group {
            HStack(spacing: 9) {
                if let dot {
                    Circle().fill(dot).frame(width: 7, height: 7).frame(width: 16)
                } else if style.icons {
                    let sym = symbol ?? box.symbol
                    Image(systemName: selected ? sym + ".fill" : sym)
                        .font(.system(size: 12))
                        .frame(width: 16)
                        .foregroundStyle(selected ? Theme.accent : Theme.muted)
                }
                Text(title ?? box.title)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? Theme.text : Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if count > 0 {
                    Text("\(count)")
                        .font(Theme.mono(11))
                        .foregroundStyle(box.systemBox == .drafts || box.systemBox == .spam ? Theme.faint : Theme.accent)
                }
            }
            .padding(.leading, 8 + indent)
            .padding(.trailing, 8)
            .frame(height: style.height)
            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Theme.accentSoft : hover ? Theme.panel : .clear))
            .contentShape(Rectangle())
        }
        .onTapGesture(perform: action)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, action)
        .onHover { hover = $0 }
    }
}

/// Right-clicking something in the sidebar.
struct SidebarMenuView: View {
    let isTarget: Bool
    let isFavorite: Bool
    let folder: String?
    let toggleFavorite: () -> Void
    let rename: (() -> Void)?
    let hide: (() -> Void)?
    let newFolder: (() -> Void)?
    var delete: (() -> Void)? = nil
    let customize: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let rename {
                MenuRow(symbol: "pencil", title: folder == nil ? "Rename…" : "Rename folder…") { FloatingMenu.shared.close(); rename() }
            }
            if isTarget {
                MenuRow(symbol: isFavorite ? "star.slash" : "star", title: isFavorite ? "Remove from Favorites" : "Add to Favorites") {
                    FloatingMenu.shared.close(); toggleFavorite()
                }
            }
            if let newFolder {
                MenuRow(symbol: "folder.badge.plus", title: folder == nil ? "New folder…" : "New folder inside…") {
                    FloatingMenu.shared.close(); newFolder()
                }
            }
            if isTarget, let hide {
                MenuRow(symbol: "eye.slash", title: folder == nil ? "Hide from sidebar" : "Hide folder") {
                    FloatingMenu.shared.close(); hide()
                }
            }
            if let delete {
                MenuRow(symbol: "trash", title: "Delete folder…") { FloatingMenu.shared.close(); delete() }
            }
            if rename != nil || isTarget || newFolder != nil || delete != nil { MenuDivider() }
            MenuRow(symbol: "slider.horizontal.3", title: "Customize sidebar…") { FloatingMenu.shared.close(); customize() }
        }
        .padding(5)
        .frame(width: 240)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.elev))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.borderStrong, lineWidth: 1))
    }
}

/// What a folder row does with a drop: conversations move into it; another folder goes inside it when
/// dropped on the middle of the row, or reorders beside it when dropped near the top or bottom edge of a
/// sibling.
struct FolderDrop: DropDelegate {
    enum Target: Equatable { case into(String), beside(String, below: Bool), top(String) }
    enum Kind { case threads([ThreadKey]), nest(String), reorder(String, below: Bool) }

    let path: String
    let labelId: String?
    let account: String
    let rowHeight: CGFloat
    /// Read when the drop happens, not when the row was drawn: the drag starts after that.
    @Binding var dragging: String?
    let model: AppModel
    let isSibling: (String) -> Bool

    private var draggedFolder: String? {
        guard let d = dragging, d.hasPrefix("folder:\(account)|") else { return nil }
        return String(d.dropFirst("folder:\(account)|".count))
    }
    private var draggedThreads: [ThreadKey]? {
        MainActor.assumeIsolated { model.draggingThreads }?.filter { $0.accountId == account }
    }
    @Binding var state: Target?
    let perform: (Kind) -> Void

    private func kind(_ info: DropInfo) -> Kind? {
        if let t = draggedThreads, !t.isEmpty { return labelId == nil ? nil : .threads(t) }
        guard let f = draggedFolder, f != path, !path.hasPrefix(f + "/") else { return nil } // not into itself
        let top = info.location.y < rowHeight * 0.25, bottom = info.location.y > rowHeight * 0.75
        if (top || bottom) && isSibling(f) { return .reorder(f, below: bottom) }
        return FolderNode.parent(f) == path ? nil : .nest(f) // already inside this one
    }

    func validateDrop(info: DropInfo) -> Bool { kind(info) != nil }
    func dropEntered(info: DropInfo) { update(info) }
    func dropUpdated(info: DropInfo) -> DropProposal? { update(info); return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { if mine { state = nil } }
    private var mine: Bool {
        switch state {
        case .into(let p), .beside(let p, _): return p == path
        default: return false
        }
    }
    func performDrop(info: DropInfo) -> Bool {
        defer { state = nil; dragging = nil; MainActor.assumeIsolated { model.draggingThreads = nil } }
        guard let k = kind(info) else { return false }
        withAnimation(.easeOut(duration: 0.15)) { perform(k) }
        return true
    }

    private func update(_ info: DropInfo) {
        switch kind(info) {
        case .threads, .nest: state = .into(path)
        case .reorder(_, let below): state = .beside(path, below: below)
        case nil: if mine { state = nil }
        }
    }
}

/// The Folders heading: drop a nested folder here to move it to the top level.
struct TopLevelDrop: DropDelegate {
    let account: String
    @Binding var dragging: String?
    private var draggedFolder: String? {
        guard let d = dragging, d.hasPrefix("folder:\(account)|") else { return nil }
        let p = String(d.dropFirst("folder:\(account)|".count))
        return p.contains("/") ? p : nil
    }
    @Binding var state: FolderDrop.Target?
    let perform: (String) -> Void

    func validateDrop(info: DropInfo) -> Bool { draggedFolder != nil }
    func dropEntered(info: DropInfo) { if draggedFolder != nil { state = .top(account) } }
    func dropExited(info: DropInfo) { if state == .top(account) { state = nil } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        defer { state = nil }
        guard let f = draggedFolder else { return false }
        perform(f)
        return true
    }
}

/// Drag-to-reorder for sidebar rows. Each row has a drag id; a row takes drops from ids `accepts` allows.
/// While something is over it, a line shows where it will land: above the row when the pointer is in its
/// top half, below it in the bottom half. On drop it calls `move(dragged, self, below)`.
private struct Reorderable: ViewModifier {
    let id: String
    @Binding var dragging: String?
    /// "<id>|above" or "<id>|below".
    @Binding var hovering: String?
    let accepts: (String) -> Bool
    let move: (String, String, Bool) -> Void
    @State private var height: CGFloat = 28

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .overlay(alignment: hovering == "\(id)|below" ? .bottom : .top) {
                if hovering?.hasPrefix(id + "|") == true { InsertionLine().offset(y: hovering == "\(id)|below" ? 3.5 : -3.5) }
            }
            .onDrag {
                dragging = id
                return NSItemProvider(object: id as NSString)
            }
            .onDrop(of: [.plainText, .utf8PlainText, .text],
                    delegate: Drop(id: id, height: height, dragging: $dragging, hovering: $hovering, accepts: accepts, move: move))
    }

    struct Drop: DropDelegate {
        let id: String
        let height: CGFloat
        @Binding var dragging: String?
        @Binding var hovering: String?
        let accepts: (String) -> Bool
        let move: (String, String, Bool) -> Void

        private func below(_ info: DropInfo) -> Bool { info.location.y > height / 2 }
        private func mark(_ info: DropInfo) {
            let h = "\(id)|\(below(info) ? "below" : "above")"
            if hovering != h { hovering = h }
        }
        func validateDrop(info: DropInfo) -> Bool { dragging.map { $0 != id && accepts($0) } ?? false }
        func dropEntered(info: DropInfo) { if validateDrop(info: info) { mark(info) } }
        func dropExited(info: DropInfo) { if hovering?.hasPrefix(id + "|") == true { hovering = nil } }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            guard validateDrop(info: info) else { return nil }
            mark(info)
            return DropProposal(operation: .move)
        }
        func performDrop(info: DropInfo) -> Bool {
            defer { dragging = nil; hovering = nil }
            guard let d = dragging, d != id, accepts(d) else { return false }
            let b = below(info)
            withAnimation(.easeOut(duration: 0.15)) { move(d, id, b) }
            return true
        }
    }
}

/// Where a dragged row will land: an accent line between rows, with a dot at its start.
struct InsertionLine: View {
    var body: some View {
        HStack(spacing: 0) {
            Circle().strokeBorder(Theme.accent, lineWidth: 2).frame(width: 7, height: 7)
            Rectangle().fill(Theme.accent).frame(height: 2)
        }
        .frame(height: 7)
        .padding(.horizontal, 2)
        .allowsHitTesting(false)
    }
}

extension View {
    func reorderable(_ id: String, dragging: Binding<String?>, hovering: Binding<String?>,
                     accepts: @escaping (String) -> Bool, move: @escaping (String, String, Bool) -> Void) -> some View {
        modifier(Reorderable(id: id, dragging: dragging, hovering: hovering, accepts: accepts, move: move))
    }
}

extension SystemBox {
    init(_ b: Config.Box) { self = SystemBox(rawValue: b.rawValue)! }
}

extension Config.Box {
    init(_ b: SystemBox) { self = Config.Box(rawValue: b.rawValue)! }
}

/// Gmail labels named with slashes (`org/new-user/planners`), as a tree of folders.
struct FolderNode: Identifiable {
    static func parent(_ path: String) -> String { path.split(separator: "/").dropLast().joined(separator: "/") }
    static func lastComponent(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }

    let name: String
    let path: String
    /// nil when no label has this exact name (only labels under it do).
    var labelId: String?
    var children: [FolderNode] = []
    var id: String { path }

    struct Visible: Identifiable {
        let node: FolderNode
        let depth: Int
        let open: Bool
        var id: String { node.path }
    }

    /// `order` lists folder paths in the order you put them; unlisted folders follow among their siblings, A to Z.
    static func tree(_ labels: [GmailLabel], order: [String] = []) -> [FolderNode] {
        var root = FolderNode(name: "", path: "")
        for l in labels {
            let parts = l.name.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard !parts.isEmpty else { continue }
            root.insert(parts[...], prefix: "", labelId: l.id)
        }
        if !order.isEmpty {
            let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            root.sort(rank)
        }
        return root.children
    }

    private mutating func sort(_ rank: [String: Int]) {
        children.sort { a, b in
            switch (rank[a.path], rank[b.path]) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
        for i in children.indices { children[i].sort(rank) }
    }

    /// The folders next to `path` (itself included), in the order they show.
    static func siblings(of path: String, in nodes: [FolderNode]) -> [FolderNode] {
        if nodes.contains(where: { $0.path == path }) { return nodes }
        for n in nodes where path.hasPrefix(n.path + "/") { return siblings(of: path, in: n.children) }
        return []
    }

    private mutating func insert(_ parts: ArraySlice<String>, prefix: String, labelId id: String) {
        guard let first = parts.first else { return }
        let path = prefix.isEmpty ? first : prefix + "/" + first
        var i = children.firstIndex { $0.name == first }
        if i == nil {
            children.append(FolderNode(name: first, path: path))
            children.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            i = children.firstIndex { $0.name == first }
        }
        if parts.count == 1 { children[i!].labelId = id } else { children[i!].insert(parts.dropFirst(), prefix: path, labelId: id) }
    }

    /// The rows to show, depth first, skipping what's inside a closed folder.
    static func visible(_ nodes: [FolderNode], closed: Set<String>, depth: Int = 0) -> [Visible] {
        nodes.flatMap { n -> [Visible] in
            let open = !closed.contains(n.path)
            return [Visible(node: n, depth: depth, open: open)] + (open ? visible(n.children, closed: closed, depth: depth + 1) : [])
        }
    }
}
