import AppKit
import PostKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    /// Which tab is open; the sidebar's "Customize sidebar…" sets it to "sidebar".
    @AppStorage("settingsTab") private var tab = "accounts"

    var body: some View {
        TabView(selection: $tab) {
            AccountsSettings().tabItem { Label("Accounts", systemImage: "person.crop.circle") }.tag("accounts")
            SidebarSettings().tabItem { Label("Sidebar", systemImage: "sidebar.left") }.tag("sidebar")
            RulesSettings().tabItem { Label("Rules", systemImage: "line.3.horizontal.decrease.circle") }.tag("rules")
            PrivacySettings().tabItem { Label("Privacy", systemImage: "hand.raised") }.tag("privacy")
            ReadingSettings().tabItem { Label("Reading", systemImage: "envelope.open") }.tag("reading")
            KeysSettings().tabItem { Label("Shortcuts", systemImage: "keyboard") }.tag("keys")
            CacheSettings().tabItem { Label("Cache", systemImage: "internaldrive") }.tag("cache")
            ConfigSettings().tabItem { Label("Config", systemImage: "curlybraces") }.tag("config")
        }
        .frame(minWidth: 640, minHeight: 600)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
    }
}

private struct AccountsSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        Form {
            Section {
                ForEach(model.accounts) { a in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(a.email).font(.system(size: 13, weight: .medium))
                            Spacer()
                            Picker("", selection: Binding(get: { a.color }, set: { model.setColor($0, for: a.id) })) {
                                ForEach(AccountColor.allCases, id: \.self) { c in
                                    Text(c.rawValue.capitalized).tag(c)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 100)
                            Circle().fill(Color(hex: a.color.hex)).frame(width: 9, height: 9)
                            Button("Remove…") {
                                let model = model
                                PostDialog.shared.show(.init(
                                    title: "Remove \(a.email)?",
                                    message: "Your mail stays in Gmail. post forgets the account and revokes its access.",
                                    confirm: "Remove account", destructive: true,
                                    onConfirm: { _ in Task { await model.removeAccount(a.id) } }))
                            }
                        }
                        TextField("Name on sent mail", text: Binding(
                            get: { prefs.config.account(a.id)?.name ?? "" },
                            set: { model.setName($0, for: a.id) }))
                        TextField("Signature", text: Binding(
                            get: { prefs.config.account(a.id)?.signature ?? "" },
                            set: { model.setSignature($0, for: a.id) }), axis: .vertical)
                            .lineLimit(2...5)
                    }
                    .padding(.vertical, 4)
                }
                if !model.isDemo {
                    HStack {
                        Button(model.signingIn ? "Waiting for your browser…" : "Add Gmail account…") { model.signIn() }
                            .disabled(model.oauthConfig == nil || model.signingIn)
                        if model.signingIn { Button("Cancel") { model.cancelSignIn() } }
                        if let e = model.signInError { Text(e).foregroundStyle(Theme.danger).font(.system(size: 11.5)) }
                    }
                }
            } header: {
                Text("Accounts")
            } footer: {
                Text(model.isDemo ? "These are the demo's made-up accounts. Quit and open post without --demo to use your own."
                     : "Removing an account also revokes post's access at Google and deletes its token from your keychain.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
            }

            if let c = model.oauthConfig, !model.isDemo {
                Section("Google OAuth client") {
                    LabeledContent("Client ID") { Text(c.clientId).font(Theme.mono(11)).lineLimit(1).truncationMode(.middle) }
                    Text("Stored in your keychain. To use a different client, remove every account, then change it on the setup screen.")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct PrivacySettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        Form {
            Section {
                Toggle("Load remote images in every message", isOn: $prefs.loadRemoteContent).configKey("privacy.loadRemoteContent")
                Toggle("Remove tracking pixels, even when images load", isOn: $prefs.blockTrackers).configKey("privacy.blockTrackers")
                Toggle("Strip tracking parameters from links (utm_, fbclid, …)", isOn: $prefs.cleanLinks).configKey("privacy.cleanLinks")
                Picker("Ask before opening a link", selection: $prefs.confirmLinks) {
                    Text("Always").tag(Preferences.LinkConfirm.always)
                    Text("When it looks off").tag(Preferences.LinkConfirm.suspicious)
                    Text("Never").tag(Preferences.LinkConfirm.never)
                }
                .configKey("privacy.confirmLinks")
            } header: { Text("Remote content") } footer: {
                Text("Remote images tell the sender when and where you opened a message. post blocks them, along with remote fonts and stylesheets, until you choose to load them. “Looks off” means the link's text names a different site, it goes through a click tracker, it isn't https, or the sender failed Gmail's checks.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
            }

            Section("Senders whose images always load") {
                if prefs.trustedSenders.isEmpty {
                    Text("None yet. Use “Always for sender” on a message.").foregroundStyle(Theme.faint)
                }
                ForEach(prefs.trustedSenders, id: \.self) { s in
                    HStack {
                        Text(s).font(Theme.mono(12))
                        Spacer()
                        Button("Remove") { prefs.untrust(s) }
                    }
                }
            }

            Section {
                Picker("Notifications show", selection: $prefs.notificationDetail) {
                    Text("Sender, subject and preview").tag(Preferences.NotificationDetail.full)
                    Text("Sender only").tag(Preferences.NotificationDetail.senderOnly)
                    Text("Just “New mail”").tag(Preferences.NotificationDetail.none)
                }
                .configKey("notifications.detail")
            } header: { Text("Notifications") } footer: {
                Text("Notifications can show on the lock screen. “Sender only” keeps subjects off it.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
            }

            Section("What post keeps") {
                Text("Your OAuth client, account tokens and the cache's encryption key, in the keychain. These settings, in a plain JSON file (see Config). Mail you've looked at, in the cache, encrypted, unless you turn the cache off (see Cache). Attachments you preview go to a temporary folder that's emptied when post quits. No analytics, no crash reports, no servers but Google's.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

/// The sidebar's layout, edited the way it looks: one card per part of the sidebar, rows you drag by
/// their handle, names you type over, and dividers ("Under More", "Hidden") you drag things past.
private struct SidebarSettings: View {
    @Environment(AppModel.self) private var model
    private var prefs: Preferences { model.prefs }
    private var cfg: Config.Sidebar { prefs.config.sidebar }

    private static let moreMark = "#more"
    private static let hiddenMark = "#hidden"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Drag rows by their handle to reorder them, or past a divider to tuck them under More or hide them. Click a name to rename it; leave it empty for the usual name. The same works in the sidebar itself, by dragging and right-clicking.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                Card(title: "Sections", key: "sidebar.sections", note: "Top to bottom.") {
                    OrderEditor(ids: cfg.sections.map(\.rawValue), move: moveSection) { id in
                        sectionRow(Config.Section(rawValue: id)!)
                    }
                }

                Card(title: "Accounts", key: "accounts, sidebar.names", note: "The heading over each account. Its address still shows wherever it matters.") {
                    OrderEditor(ids: model.accounts.map(\.id), move: moveAccount) { id in
                        let a = model.accounts.first { $0.id == id }
                        HStack(spacing: 9) {
                            Circle().fill(a.map { Color(hex: $0.color.hex) } ?? Theme.faint).frame(width: 8, height: 8)
                            NameField(key: id, fallback: id, mono: true)
                        }
                    }
                }

                Card(title: "Boxes in each account", key: "sidebar.boxes, sidebar.more", note: "Above the line: always shown. Under More: shown when you open More. Hidden: not in the sidebar.") {
                    OrderEditor(ids: accountIds, markers: [Self.moreMark, Self.hiddenMark], move: moveBox) { id in
                        switch id {
                        case Self.moreMark: GroupDivider(title: "Under", trailing: AnyView(NameField(key: "more", fallback: "More", small: true)))
                        case Self.hiddenMark: GroupDivider(title: "Hidden")
                        default: boxRow(Config.Box(rawValue: id)!, dimmed: isHidden(id, in: accountIds))
                        }
                    }
                }

                Card(title: "All accounts", key: "sidebar.allAccounts, sidebar.showAllAccounts",
                     note: "Boxes that gather every account together. Shown when you have two or more.",
                     toggle: Binding(get: { cfg.showAllAccounts }, set: { v in prefs.update { $0.sidebar.showAllAccounts = v } })) {
                    OrderEditor(ids: unifiedIds, markers: [Self.hiddenMark], move: moveUnified) { id in
                        if id == Self.hiddenMark { GroupDivider(title: "Hidden") }
                        else { boxRow(Config.Box(rawValue: id)!, dimmed: isHidden(id, in: unifiedIds)) }
                    }
                    .disabled(!cfg.showAllAccounts)
                    .opacity(cfg.showAllAccounts ? 1 : 0.45)
                }

                Card(title: "Favorites", key: "sidebar.favorites", note: "Right-click any box or folder in the sidebar to pin it here.") {
                    if cfg.favorites.isEmpty {
                        Text("Nothing pinned yet.").font(.system(size: 12.5)).foregroundStyle(Theme.faint)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    } else {
                        OrderEditor(ids: cfg.favorites.indices.map(String.init), move: moveFavorite) { id in
                            favoriteRow(Int(id)!)
                        }
                    }
                }

                Card(title: "Folders", key: "sidebar.showFolders, sidebar.hiddenFolders, sidebar.folderOrder",
                     note: "Drag folders in the sidebar to order them among their neighbors. Rename them there too (that renames them in Gmail).",
                     toggle: Binding(get: { cfg.showFolders }, set: { v in prefs.update { $0.sidebar.showFolders = v } })) {
                    VStack(spacing: 0) {
                        SettingRow(label: "Section title") { NameField(key: "folders", fallback: "Folders").frame(width: 200) }
                        ForEach(cfg.hiddenFolders, id: \.self) { path in
                            SettingRow(label: path, symbol: "eye.slash") {
                                Button("Show") { prefs.update { $0.sidebar.hiddenFolders.removeAll { $0 == path } } }
                                    .buttonStyle(QuietButtonStyle())
                            }
                        }
                        SettingRow(label: cfg.folderOrder.isEmpty ? "Order: A to Z" : "Order: yours") {
                            Button("Sort A to Z") { prefs.update { $0.sidebar.folderOrder = [] } }
                                .buttonStyle(QuietButtonStyle()).disabled(cfg.folderOrder.isEmpty)
                        }
                    }
                    .disabled(!cfg.showFolders)
                    .opacity(cfg.showFolders ? 1 : 0.45)
                }

                Card(title: "Look", key: "sidebar.density, sidebar.counts, sidebar.showIcons, sidebar.showAccountColors, sidebar.sectionTitles") {
                    VStack(spacing: 0) {
                        SettingRow(label: "Spacing") {
                            Picker("", selection: Binding(get: { cfg.density }, set: { v in prefs.update { $0.sidebar.density = v } })) {
                                Text("Compact").tag(Config.Density.compact)
                                Text("Comfortable").tag(Config.Density.comfortable)
                                Text("Spacious").tag(Config.Density.spacious)
                            }
                            .labelsHidden().pickerStyle(.segmented).frame(width: 270)
                        }
                        SettingRow(label: "Counts") {
                            Picker("", selection: Binding(get: { cfg.counts }, set: { v in prefs.update { $0.sidebar.counts = v } })) {
                                Text("Unread").tag(Config.Counts.unread)
                                Text("None").tag(Config.Counts.none)
                            }
                            .labelsHidden().pickerStyle(.segmented).frame(width: 160)
                        }
                        SettingRow(label: "Icons") { Toggle("", isOn: bind(\.showIcons)).labelsHidden().toggleStyle(.switch).controlSize(.small) }
                        SettingRow(label: "Account colors") { Toggle("", isOn: bind(\.showAccountColors)).labelsHidden().toggleStyle(.switch).controlSize(.small) }
                        SettingRow(label: "Section titles") { Toggle("", isOn: bind(\.sectionTitles)).labelsHidden().toggleStyle(.switch).controlSize(.small) }
                    }
                }

                HStack {
                    Spacer()
                    Button("Reset the sidebar") { prefs.update { $0.sidebar = Config.Sidebar() } }
                        .buttonStyle(QuietButtonStyle(danger: true))
                }
            }
            .padding(24)
        }
        .scrollIndicators(.automatic)
        .background(Theme.bg)
    }

    private func bind(_ kp: WritableKeyPath<Config.Sidebar, Bool>) -> Binding<Bool> {
        Binding(get: { cfg[keyPath: kp] }, set: { v in prefs.update { $0.sidebar[keyPath: kp] = v } })
    }

    // MARK: rows

    @ViewBuilder
    private func sectionRow(_ s: Config.Section) -> some View {
        HStack(spacing: 9) {
            Image(systemName: s == .favorites ? "star" : s == .allAccounts ? "tray.2" : "person.2")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 16)
            switch s {
            case .favorites: NameField(key: "favorites", fallback: "Favorites")
            case .allAccounts: NameField(key: "allAccounts", fallback: "All accounts")
            case .accounts: Text("Your accounts").font(.system(size: 13)).foregroundStyle(Theme.text)
            }
            Spacer(minLength: 0)
        }
    }

    private func boxRow(_ b: Config.Box, dimmed: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: SystemBox(b).symbol).font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 16)
            NameField(key: b.rawValue, fallback: SystemBox(b).title)
        }
        .opacity(dimmed ? 0.5 : 1)
    }

    private func favoriteRow(_ i: Int) -> some View {
        let f = cfg.favorites[i]
        return HStack(spacing: 9) {
            Image(systemName: f.folder != nil ? "folder" : SystemBox(f.box ?? .inbox).symbol)
                .font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 16)
            TextField("", text: Binding(get: { f.name ?? "" }, set: { v in
                prefs.update { c in if c.sidebar.favorites.indices.contains(i) { c.sidebar.favorites[i].name = v.isEmpty ? nil : v } }
            }), prompt: Text(f.folder.map { $0.split(separator: "/").last.map(String.init) ?? $0 } ?? SystemBox(f.box ?? .inbox).title))
                .textFieldStyle(.plain).font(.system(size: 13))
            Text([f.account ?? "all accounts", f.folder].compactMap { $0 }.joined(separator: " · "))
                .font(Theme.mono(10.5)).foregroundStyle(Theme.faint).lineLimit(1).truncationMode(.middle)
            Button { prefs.update { c in if c.sidebar.favorites.indices.contains(i) { c.sidebar.favorites.remove(at: i) } } } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.faint).frame(width: 18, height: 18)
            }
            .buttonStyle(.plain).help("Unpin")
        }
    }

    // MARK: lists with dividers

    private var accountIds: [String] {
        let rest = Config.Box.allCases.filter { !cfg.boxes.contains($0) && !cfg.more.contains($0) }
        return cfg.boxes.map(\.rawValue) + [Self.moreMark] + cfg.more.map(\.rawValue) + [Self.hiddenMark] + rest.map(\.rawValue)
    }

    private var unifiedIds: [String] {
        cfg.allAccounts.map(\.rawValue) + [Self.hiddenMark] + Config.Box.allCases.filter { !cfg.allAccounts.contains($0) }.map(\.rawValue)
    }

    private func isHidden(_ id: String, in ids: [String]) -> Bool {
        guard let h = ids.firstIndex(of: Self.hiddenMark), let i = ids.firstIndex(of: id) else { return false }
        return i > h
    }

    /// Splits an edited list at its dividers.
    private func groups(_ ids: [String], at marks: [String]) -> [[Config.Box]] {
        var out: [[Config.Box]] = [[]]
        for id in ids {
            if marks.contains(id) { out.append([]) } else if let b = Config.Box(rawValue: id) { out[out.count - 1].append(b) }
        }
        return out
    }

    private func moveBox(_ ids: [String]) {
        let g = groups(ids, at: [Self.moreMark, Self.hiddenMark])
        prefs.update { c in c.sidebar.boxes = g[0]; c.sidebar.more = g.count > 1 ? g[1] : [] }
    }

    private func moveUnified(_ ids: [String]) {
        let g = groups(ids, at: [Self.hiddenMark])
        prefs.update { $0.sidebar.allAccounts = g[0] }
    }

    private func moveSection(_ ids: [String]) {
        prefs.update { $0.sidebar.sections = ids.compactMap(Config.Section.init(rawValue:)) }
    }

    private func moveAccount(_ ids: [String]) {
        prefs.update { c in c.accounts.sort { (ids.firstIndex(of: $0.id) ?? 0) < (ids.firstIndex(of: $1.id) ?? 0) } }
    }

    private func moveFavorite(_ ids: [String]) {
        prefs.update { c in
            let old = c.sidebar.favorites
            c.sidebar.favorites = ids.compactMap { Int($0) }.filter(old.indices.contains).map { old[$0] }
        }
    }
}

/// A titled group in the Sidebar settings, with the config keys it writes and an optional on/off switch.
private struct Card<Content: View>: View {
    let title: String
    var key: String? = nil
    var note: String? = nil
    var toggle: Binding<Bool>? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                if let key { Text(key).font(Theme.mono(10)).foregroundStyle(Theme.faint).lineLimit(1).truncationMode(.tail) }
                Spacer()
                if let toggle { Toggle("", isOn: toggle).labelsHidden().toggleStyle(.switch).controlSize(.small) }
            }
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            if let note {
                Text(note).font(.system(size: 11.5)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A plain row in a card: a label on the left, a control on the right.
private struct SettingRow<Control: View>: View {
    let label: String
    var symbol: String? = nil
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: 9) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 16) }
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer()
            control()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }
}

/// A name you can type over in place; empty means the usual one, shown faintly.
private struct NameField: View {
    @Environment(AppModel.self) private var model
    let key: String
    let fallback: String
    var mono = false
    var small = false

    var body: some View {
        TextField("", text: Binding(
            get: { model.prefs.config.sidebar.names[key] ?? "" },
            set: { v in model.prefs.update { $0.sidebar.names[key] = v.trimmingCharacters(in: .whitespaces).isEmpty ? nil : v } }),
            prompt: Text(fallback).foregroundStyle(Theme.ink))
            .textFieldStyle(.plain)
            .font(mono ? Theme.mono(small ? 10.5 : 12) : .system(size: small ? 11 : 13))
            .foregroundStyle(Theme.text)
            .help("Type to rename; empty for “\(fallback)”")
    }
}

/// The line between groups in an `OrderEditor`.
private struct GroupDivider: View {
    let title: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased()).font(Theme.mono(10, .medium)).tracking(1.2).foregroundStyle(Theme.faint)
            if let trailing { trailing.frame(maxWidth: 160) }
            Rectangle().fill(Theme.borderStrong).frame(height: 1)
        }
    }
}

/// Rows you reorder by dragging. `markers` are dividers: they move nothing themselves, but where a row
/// lands relative to them says which group it's in. Hands the new order (markers included) to `move`.
private struct OrderEditor<Row: View>: View {
    let ids: [String]
    var markers: [String] = []
    let move: ([String]) -> Void
    @ViewBuilder var row: (String) -> Row
    @State private var dragging: String?
    @State private var target: (id: String, after: Bool)?

    static var rowHeight: CGFloat { 36 }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                let marker = markers.contains(id)
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(marker ? .clear : Theme.faint)
                        .frame(width: 18, height: Self.rowHeight)
                        .contentShape(Rectangle())
                        .help(marker ? "" : "Drag to move")
                    row(id)
                }
                .padding(.trailing, 12)
                .padding(.leading, 4)
                .frame(height: marker ? 28 : Self.rowHeight)
                .background(dragging == id ? Theme.panel2 : .clear)
                .overlay(alignment: .top) { if i > 0 && !marker { Rectangle().fill(Theme.border).frame(height: 1) } }
                .overlay(alignment: target?.after == true ? .bottom : .top) {
                    // Where it'll land: a line between rows, across the whole width.
                    if target?.id == id { Rectangle().fill(Theme.accent).frame(height: 2) }
                }
                .contentShape(Rectangle())
                .onDrag {
                    guard !marker else { return NSItemProvider() }
                    dragging = id
                    return NSItemProvider(object: id as NSString)
                }
                .onDrop(of: [.text], delegate: Drop(id: id, height: marker ? 28 : Self.rowHeight, dragging: $dragging, target: $target) { moving, after in
                    var next = ids
                    next.removeAll { $0 == moving }
                    let at = (next.firstIndex(of: id) ?? next.count) + (after ? 1 : 0)
                    next.insert(moving, at: min(at, next.count))
                    if next != ids { withAnimation(.easeOut(duration: 0.15)) { move(next) } }
                })
            }
        }
    }

    struct Drop: DropDelegate {
        let id: String
        let height: CGFloat
        @Binding var dragging: String?
        @Binding var target: (id: String, after: Bool)?
        let drop: (String, Bool) -> Void

        private func after(_ info: DropInfo) -> Bool { info.location.y > height / 2 }
        func validateDrop(info: DropInfo) -> Bool { dragging != nil }
        func dropEntered(info: DropInfo) { target = (id, after(info)) }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            if target?.id != id || target?.after != after(info) { target = (id, after(info)) }
            return DropProposal(operation: .move)
        }
        func dropExited(info: DropInfo) { if target?.id == id { target = nil } }
        func performDrop(info: DropInfo) -> Bool {
            defer { dragging = nil; target = nil }
            guard let d = dragging, d != id else { return false }
            drop(d, after(info))
            return true
        }
    }
}

/// Rules: made here, kept in config.json under `rules`, and put into Gmail as filters by post.
private struct RulesSettings: View {
    @Environment(AppModel.self) private var model
    @State private var open: Int?
    private var rules: [Config.Rule] { model.prefs.config.rules }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Rules act on mail as it arrives, and every rule takes its mail out of the inbox: into its folder, or into Archive. They're kept in config.json (so a new machine gets the same ones) and run as Gmail filters, on Google's servers, even with post closed.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(model.accounts) { a in status(a) }

                Card(title: "Rules", key: "rules") {
                    if rules.isEmpty {
                        Text("No rules yet. Make one here, or right-click an email and choose Make a rule….")
                            .font(.system(size: 12.5)).foregroundStyle(Theme.faint)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    }
                    OrderEditor(ids: rules.indices.map(String.init), move: { ids in
                        let old = rules
                        model.prefs.update { $0.rules = ids.compactMap(Int.init).filter(old.indices.contains).map { old[$0] } }
                        open = nil
                    }) { id in
                        ruleRow(Int(id)!)
                    }
                }

                HStack {
                    Button {
                        model.prefs.update { $0.rules.append(Config.Rule(name: "New rule", enabled: false)) }
                        open = rules.count - 1
                    } label: { Label("New rule", systemImage: "plus") }
                    .buttonStyle(QuietButtonStyle(prominent: true))
                    Spacer()
                }

                if let i = open, rules.indices.contains(i) {
                    RuleEditor(index: i, close: { open = nil }, run: {
                        guard rules.indices.contains(i) else { return }
                        let r = rules[i], model = model
                        PostDialog.shared.show(.init(title: "Run “\(r.name)” on the mail you already have?", message: r.summary,
                                                     confirm: "Run it", onConfirm: { _ in Task { await model.runOnExisting(r) } }))
                    })
                        .id(i)
                }
            }
            .padding(24)
        }
        .background(Theme.bg)
        .onAppear { if let r = model.editRule { open = r; model.editRule = nil } }
        .onChange(of: model.editRule) { _, r in if let r { open = r; model.editRule = nil } }
    }

    private func ruleRow(_ i: Int) -> some View {
        let r = rules[i]
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { r.enabled }, set: { v in model.prefs.update { $0.rules[i].enabled = v } }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.name.isEmpty ? "Untitled rule" : r.name).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(1)
                Text(r.summary).font(.system(size: 11)).foregroundStyle(r.isComplete ? Theme.faint : Theme.warn).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 6)
            if let a = r.account { Text(a).font(Theme.mono(10)).foregroundStyle(Theme.faint).lineLimit(1) }
            Image(systemName: open == i ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.faint)
        }
        .contentShape(Rectangle())
        .onTapGesture { open = open == i ? nil : i }
        .opacity(r.enabled ? 1 : 0.55)
    }

    @ViewBuilder
    private func status(_ a: AccountInfo) -> some View {
        let st = model.ruleStatus[a.id]
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: a.color.hex)).frame(width: 7, height: 7)
                Text(a.email).font(Theme.mono(11)).foregroundStyle(Theme.muted)
                Spacer()
                if st?.working == true {
                    ProgressView().controlSize(.mini)
                    Text("Updating Gmail…").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                } else if st?.needsPermission == true {
                    Text("Needs permission").font(.system(size: 11.5)).foregroundStyle(Theme.warn)
                    Button("Sign in again") { model.signIn() }.buttonStyle(QuietButtonStyle())
                } else if let e = st?.error {
                    Text(e).font(.system(size: 11.5)).foregroundStyle(Theme.danger).lineLimit(2)
                    Button("Try again") { model.syncRules(a.id) }.buttonStyle(QuietButtonStyle())
                } else if let p = st?.plan {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.ok)
                    Text("Gmail matches · \(p.inStep) filter\(p.inStep == 1 ? "" : "s")").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                } else {
                    Text("Not checked yet").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                }
            }
            if st?.needsPermission == true {
                Text("This account was signed in before post asked to manage Gmail filters. Sign in again and leave the settings box ticked.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
            }
            if let unknown = st?.plan?.unknown, !unknown.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(unknown.enumerated()), id: \.offset) { _, f in
                        SettingRow(label: describe(f, account: a.id), symbol: "questionmark.circle") {
                            Button("Keep as a rule") { model.adopt(f, in: a.id) }.buttonStyle(QuietButtonStyle())
                            Button("Delete from Gmail") { Task { await model.deleteFilter(f, in: a.id) } }.buttonStyle(QuietButtonStyle(danger: true))
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.warn.opacity(0.35), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                Text("In Gmail but not in config.json, so not on your other machines. Made in Gmail on the web, most likely.")
                    .font(.system(size: 11)).foregroundStyle(Theme.faint)
            }
        }
    }

    private func describe(_ f: GmailFilter, account: String) -> String {
        let byId = Dictionary((model.labels[account] ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        if let r = RuleSync.rule(from: f, folders: byId, account: account) { return r.summary }
        let c = f.criteria
        let what = [c.from, c.to, c.subject, c.query].compactMap { $0 }.joined(separator: " · ")
        return what + ((f.action.removeLabelIds ?? []).contains("INBOX") ? " (post can't show all of this one)" : " (leaves mail in the inbox)")
    }
}

/// One rule, opened up: name, account, when, then.
private struct RuleEditor: View {
    @Environment(AppModel.self) private var model
    let index: Int
    let close: () -> Void
    let run: () -> Void

    private var rule: Config.Rule { model.prefs.config.rules[index] }
    private func set(_ change: @escaping (inout Config.Rule) -> Void) {
        model.prefs.update { c in if c.rules.indices.contains(index) { change(&c.rules[index]) } }
    }
    private func text(_ kp: WritableKeyPath<Config.Rule, String?>) -> Binding<String> {
        Binding(get: { rule[keyPath: kp] ?? "" }, set: { v in set { $0[keyPath: kp] = v.isEmpty ? nil : v } })
    }
    private func flag(_ kp: WritableKeyPath<Config.Rule, Bool>) -> Binding<Bool> {
        Binding(get: { rule[keyPath: kp] }, set: { v in set { $0[keyPath: kp] = v } })
    }

    /// Folders in the accounts this rule is for, for the folder menu.
    private var folders: [String] {
        let ids = rule.account.map { [$0] } ?? model.accounts.map(\.id)
        return Array(Set(ids.flatMap { model.userLabels($0).map(\.name) })).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        Card(title: rule.name.isEmpty ? "Untitled rule" : rule.name, key: "rules[\(index)]") {
            VStack(spacing: 0) {
                SettingRow(label: "Name") {
                    TextField("", text: Binding(get: { rule.name }, set: { v in set { $0.name = v } }), prompt: Text("DoorDash"))
                        .textFieldStyle(.plain).multilineTextAlignment(.trailing).frame(width: 260)
                }
                SettingRow(label: "Account") {
                    Picker("", selection: Binding(get: { rule.account ?? "" }, set: { v in set { $0.account = v.isEmpty ? nil : v } })) {
                        Text("Every account").tag("")
                        ForEach(model.accounts) { a in Text(a.email).tag(a.id) }
                    }
                    .labelsHidden().frame(width: 260)
                }
                Heading("When mail")
                field("is from", \.when.from, "doordash.com")
                field("is to", \.when.to, "me+orders@gmail.com")
                field("has a subject with", \.when.subject, "Your order")
                field("has the words", \.when.words, "\"ci run\" OR deploy")
                field("doesn't have", \.when.without, "receipt")
                SettingRow(label: "has an attachment") { Toggle("", isOn: flag(\.when.hasAttachment)).labelsHidden().toggleStyle(.switch).controlSize(.small) }

                Heading("Then: out of the inbox, and")
                SettingRow(label: "Move to folder") {
                    HStack(spacing: 4) {
                        TextField("", text: text(\.then.folder), prompt: Text("Archive"))
                            .textFieldStyle(.plain).multilineTextAlignment(.trailing).frame(width: 220)
                        Menu {
                            Button("Archive (no folder)") { set { $0.then.folder = nil } }
                            Divider()
                            ForEach(folders, id: \.self) { f in Button(f) { set { $0.then.folder = f } } }
                        } label: { Image(systemName: "folder") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24)
                        .help("Pick a folder, or type a new one: it's made in Gmail.")
                    }
                }
                toggle("Mark as read", \.then.markRead)
                toggle("Star it", \.then.star)
                SettingRow(label: "Important") {
                    Picker("", selection: Binding(get: { rule.then.important }, set: { v in set { $0.then.important = v } })) {
                        Text("Leave it").tag(Bool?.none)
                        Text("Always").tag(Bool?.some(true))
                        Text("Never").tag(Bool?.some(false))
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 220)
                }
                toggle("Never send to spam", \.then.neverSpam)
                toggle("Delete it", \.then.trash)
                field("Forward to", \.then.forward, "someone@example.com")

                HStack(spacing: 8) {
                    if !rule.isComplete {
                        Label("Say which mail under When. Until then it isn't in Gmail.", systemImage: "exclamationmark.circle")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.warn)
                    } else if !rule.enabled {
                        Text("Off: not in Gmail yet.").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                    }
                    Spacer()
                    Button("Run on existing mail…") { run() }.buttonStyle(QuietButtonStyle()).disabled(!rule.isComplete)
                    Button("Delete rule") {
                        let i = index
                        close()
                        model.prefs.update { c in if c.rules.indices.contains(i) { c.rules.remove(at: i) } }
                    }
                    .buttonStyle(QuietButtonStyle(danger: true))
                    if rule.enabled {
                        Button("Done") { close() }.buttonStyle(QuietButtonStyle(prominent: true))
                    } else {
                        Button("Save and turn on") { set { $0.enabled = true }; close() }
                            .buttonStyle(QuietButtonStyle(prominent: true)).disabled(!rule.isComplete)
                    }
                }
                .padding(12)
            }
        }
    }

    private func field(_ label: String, _ kp: WritableKeyPath<Config.Rule, String?>, _ example: String) -> some View {
        SettingRow(label: label) {
            TextField("", text: text(kp), prompt: Text(example))
                .textFieldStyle(.plain).multilineTextAlignment(.trailing).frame(width: 260)
        }
    }

    private func toggle(_ label: String, _ kp: WritableKeyPath<Config.Rule, Bool>, disabled: Bool = false, note: String? = nil) -> some View {
        SettingRow(label: label) {
            if let note { Text(note).font(.system(size: 11)).foregroundStyle(Theme.faint) }
            Toggle("", isOn: flag(kp)).labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(disabled)
        }
    }
}

private struct Heading: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).font(Theme.mono(10, .medium)).tracking(1.2).foregroundStyle(Theme.faint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 4)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }
}

private struct ReadingSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        Form {
            Section("Reading") {
                Toggle("Mark emails read when opened", isOn: $prefs.markReadOnOpen).configKey("reading.markReadOnOpen")
                Toggle("Show a preview line in the list", isOn: $prefs.showSnippets).configKey("reading.showSnippets")
                Toggle("Hide quoted text in replies", isOn: $prefs.hideQuotedText).configKey("reading.hideQuotedText")
                Toggle("Group emails into conversations", isOn: $prefs.conversations).configKey("reading.conversations")
                Text("Off: every email is its own row, and archiving or moving one moves only that email. On: one row per conversation, like Gmail.")
                    .font(.system(size: 11)).foregroundStyle(Theme.faint)
                Toggle("Newest message first", isOn: $prefs.newestFirst).configKey("reading.newestFirst")
                Toggle("Open every message in a conversation", isOn: $prefs.expandThreads).configKey("reading.expandThreads")
                Picker("Dark mail", selection: $prefs.darkMail) {
                    Text("Text mail dark, newsletters as sent").tag(Config.DarkMail.auto)
                    Text("Everything dark (inverts newsletters)").tag(Config.DarkMail.always)
                    Text("Everything as sent").tag(Config.DarkMail.off)
                }
                .configKey("reading.darkMail")
            }
            Section("Sending") {
                Picker("Undo send", selection: $prefs.undoSendSeconds) {
                    Text("Off").tag(0)
                    Text("5 seconds").tag(5)
                    Text("10 seconds").tag(10)
                    Text("20 seconds").tag(20)
                    Text("30 seconds").tag(30)
                }
                .configKey("sending.undoSendSeconds")
            }
            Section("Checking for mail") {
                Picker("Check every", selection: $prefs.pollSeconds) {
                    Text("30 seconds").tag(30)
                    Text("Minute").tag(60)
                    Text("2 minutes").tag(120)
                    Text("5 minutes").tag(300)
                    Text("15 minutes").tag(900)
                }
                .configKey("sync.pollSeconds")
                Picker("Conversations per page", selection: $prefs.pageSize) {
                    ForEach([20, 40, 60, 100], id: \.self) { Text("\($0)").tag($0) }
                }
                .configKey("sync.pageSize")
                Toggle("Notify me about new mail in the inbox", isOn: $prefs.notifications).configKey("notifications.enabled")
                    .onChange(of: prefs.notifications) { _, on in Notifier.requestPermission(enabled: on) }
                Toggle("Unread count on the Dock icon", isOn: $prefs.dockBadge).configKey("notifications.dockBadge")
                Toggle("Show post in the menu bar", isOn: $prefs.menuBarExtra).configKey("notifications.menuBarExtra")
                if !Notifier.available {
                    Text("Notifications need post running as an app (make app), not from swift run.")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct KeysSettings: View {
    @Environment(AppModel.self) private var model

    private let keys: [(String, String)] = [
        ("j / k  or  ↓ / ↑", "next / previous conversation"),
        ("⇧ j / k", "add the next / previous to the selection"),
        ("e", "archive"), ("#  or  ⌫", "move to Trash"), ("!", "mark as spam"),
        ("s", "star or unstar"), ("u", "toggle read"), ("⇧ i / ⇧ u", "mark read / unread"),
        ("r / a / f", "reply / reply all / forward"), ("c", "new message"), ("v", "move to folder"), ("/", "search"),
        ("g then i, s, t, d, e, a, u", "go to Inbox, Starred, Sent, Drafts, Archive, All Mail, Unread"),
        (";", "expand or collapse every message"), ("z", "undo"), ("esc", "clear the search"),
        ("⌘↩", "send (in a message)"), ("⇧⌘A", "attach files (in a message)"),
    ]

    var body: some View {
        @Bindable var prefs = model.prefs
        Form {
            Section {
                Toggle("Single-key shortcuts, like Gmail's", isOn: $prefs.singleKeyShortcuts).configKey("keys.singleKey")
            } footer: {
                Text("They only work in the main window and never while you're typing.").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
            }
            Section {
                ForEach(keys, id: \.0) { k, v in
                    HStack {
                        Text(k).font(Theme.mono(12)).foregroundStyle(Theme.accent).frame(width: 190, alignment: .leading)
                        Text(v).foregroundStyle(Theme.ink)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct CacheSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        Form {
            Section {
                Toggle("Keep mail on this Mac", isOn: $prefs.cacheEnabled).configKey("cache.enabled")
                Toggle("Encrypt it", isOn: $prefs.cacheEncrypt).configKey("cache.encrypt").disabled(!prefs.cacheEnabled)
                Picker("Size limit", selection: $prefs.cacheMaxSizeMB) {
                    ForEach([128, 256, 512, 1024, 2048, 4096], id: \.self) { Text(Format.size($0 * 1_048_576)).tag($0) }
                }
                .configKey("cache.maxSizeMB").disabled(!prefs.cacheEnabled)
                Toggle("Keep attachments too (up to \(prefs.config.cache.maxAttachmentMB) MB each)", isOn: $prefs.cacheAttachments)
                    .configKey("cache.attachments").disabled(!prefs.cacheEnabled)
                Picker("Download ahead", selection: $prefs.cachePrefetch) {
                    Text("Only the next conversation").tag(0)
                    ForEach([3, 5, 10, 20], id: \.self) { Text("Top \($0) unread").tag($0) }
                }
                .configKey("cache.prefetch").disabled(!prefs.cacheEnabled)
            } header: { Text("Cache") } footer: {
                Text("Lists and messages open from the cache at once, while post checks with Gmail in the background; only what changed is downloaded. Encrypted with AES-GCM and a key in your keychain. Changing encryption, or turning the cache off, empties it.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
            }
            Section("On disk") {
                if let s = model.cacheStats {
                    LabeledContent("Size", value: Format.size(Int(s.bytes)))
                    LabeledContent("Conversations", value: "\(s.threads)")
                    LabeledContent("Messages", value: "\(s.messages)")
                    LabeledContent("Attachments", value: "\(s.files)")
                    LabeledContent("File") {
                        Text(s.path).font(Theme.mono(11)).lineLimit(1).truncationMode(.head).textSelection(.enabled)
                    }
                } else {
                    Text("Nothing cached.").foregroundStyle(Theme.faint)
                }
                if let e = model.cacheError { Text(e).foregroundStyle(Theme.danger).font(.system(size: 11.5)) }
                HStack {
                    Button("Clear cache…") {
                        let model = model
                        PostDialog.shared.show(.init(
                            title: "Clear the cache?",
                            message: "Everything post has kept on disk is deleted and its key replaced. Your mail stays in Gmail; post downloads it again as you read.",
                            confirm: "Clear cache", destructive: true,
                            onConfirm: { _ in Task { await model.clearCache() } }))
                    }
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.cache?.url ?? MailCache.defaultURL(demo: model.isDemo)])
                    }
                    .disabled(model.cacheStats == nil)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshCacheStats() }
    }
}

private struct ConfigSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let prefs = model.prefs
        Form {
            Section {
                LabeledContent("File") {
                    Text(prefs.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(Theme.mono(11.5)).textSelection(.enabled)
                }
                if let e = prefs.fileError {
                    Text(e).foregroundStyle(Theme.danger).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                }
                if prefs.readOnly {
                    Text("The demo reads this file but never writes it.").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                }
                HStack {
                    Button("Open in editor") { prefs.saveNow(); NSWorkspace.shared.open(prefs.url) }
                    Button("Show in Finder") { prefs.saveNow(); NSWorkspace.shared.activateFileViewerSelecting([prefs.url]) }
                    Button("Copy path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(prefs.url.path, forType: .string)
                    }
                }
            } header: { Text("Config file") } footer: {
                Text("Every setting in this window lives in that one JSON file. Edit it by hand or with `post config set`, and a running post picks the change up at once. Hover over a setting to see its key. Missing keys use their defaults, so a file with one line in it is fine. Set POST_CONFIG to use a different file.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
            }
            Section("From the command line") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(["post config show", "post config get sync.pollSeconds", "post config set privacy.loadRemoteContent false",
                             "post config edit", "post cache stats", "post cache clear"], id: \.self) { c in
                        Text(c).font(Theme.mono(11.5)).foregroundStyle(Theme.accent).textSelection(.enabled)
                    }
                }
                Text("`make cli` links the post command into ~/.local/bin.").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
            }
        }
        .formStyle(.grouped)
    }
}

extension View {
    /// Shows the setting's config-file key on hover, so the window and the file read as one.
    func configKey(_ key: String) -> some View { help(key) }
}
