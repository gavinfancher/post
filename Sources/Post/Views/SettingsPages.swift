import AppKit
import PostKit
import SwiftUI

struct AccountsSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let prefs = model.prefs
        Page {
            Card(title: "Accounts", key: "accounts",
                 note: model.isDemo ? "These are the demo's made-up accounts. Quit and open post without --demo to use your own."
                     : "Removing an account also revokes post's access at Google and deletes its token from your keychain.") {
                ForEach(model.accounts) { a in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Circle().fill(Color(hex: a.color.hex)).frame(width: 9, height: 9)
                            Text(a.email).font(Theme.mono(12.5)).foregroundStyle(Theme.text)
                            Spacer()
                            Dropdown(selection: a.color,
                                     sections: [.init(items: AccountColor.allCases.map { ($0, $0.rawValue.capitalized) })],
                                     width: 120) { model.setColor($0, for: a.id) }
                            Button("Remove…") {
                                let model = model
                                PostDialog.shared.show(.init(
                                    title: "Remove \(a.email)?",
                                    message: "Your mail stays in Gmail. post forgets the account and revokes its access.",
                                    confirm: "Remove account", destructive: true,
                                    onConfirm: { _ in Task { await model.removeAccount(a.id) } }))
                            }
                            .buttonStyle(QuietButtonStyle(danger: true))
                        }
                        labeled("Name on sent mail") {
                            BoxedField(prompt: "Your name", text: Binding(
                                get: { prefs.config.account(a.id)?.name ?? "" }, set: { model.setName($0, for: a.id) }))
                        }
                        labeled("Signature") {
                            BoxedField(prompt: "Added under every message you send", text: Binding(
                                get: { prefs.config.account(a.id)?.signature ?? "" }, set: { model.setSignature($0, for: a.id) }),
                                axis: .vertical)
                                .lineLimit(2...5)
                        }
                    }
                    .padding(14)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
                }
                if !model.isDemo {
                    HStack(spacing: 10) {
                        GoogleButton(waiting: model.signingIn) { model.signIn() }
                            .disabled(model.oauthConfig == nil || model.signingIn)
                        if model.signingIn { Button("Cancel") { model.cancelSignIn() }.buttonStyle(QuietButtonStyle()) }
                        else if model.signInError == nil {
                            Text(model.hasAccounts ? "to add another Gmail account" : "to add your Gmail account")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                        if let e = model.signInError { Text(e).foregroundStyle(Theme.danger).font(.system(size: 11.5)) }
                        Spacer()
                    }
                    .padding(14)
                }
            }

            if let c = model.oauthConfig, !model.isDemo {
                Card(title: "Google OAuth client", note: "Stored in your keychain. To use a different client, remove every account, then change it on the setup screen.") {
                    SettingRow(label: "Client ID") {
                        Text(c.clientId).font(Theme.mono(11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
            }

            ConfigFileCard()
        }
    }

    private func labeled<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.system(size: 12.5)).foregroundStyle(Theme.muted).frame(width: 130, alignment: .leading)
            content()
        }
    }
}

struct PrivacySettings: View {
    @Environment(AppModel.self) private var model
    @State private var showTrusted = false

    var body: some View {
        if showTrusted { TrustedSenders { showTrusted = false } } else { main }
    }

    private var main: some View {
        @Bindable var prefs = model.prefs
        return Page {
            Card(title: "Remote content", note: "Remote images tell the sender when and where you opened a message. post blocks them, along with remote fonts and stylesheets, until you choose to load them. “Looks off” means the link's text names a different site, it goes through a click tracker, it isn't https, or the sender failed Gmail's checks.") {
                SwitchRow(label: "Load remote images in every message", key: "privacy.loadRemoteContent", isOn: $prefs.loadRemoteContent)
                SwitchRow(label: "Remove tracking pixels, even when images load", key: "privacy.blockTrackers", isOn: $prefs.blockTrackers)
                SwitchRow(label: "Strip tracking parameters from links (utm_, fbclid, …)", key: "privacy.cleanLinks", isOn: $prefs.cleanLinks)
                ChoiceRow(label: "Ask before opening a link", key: "privacy.confirmLinks", value: $prefs.confirmLinks, options: [
                    (.always, "Always"), (.suspicious, "When it looks off"), (.never, "Never"),
                ])
            }

            Card(title: "Images") {
                Button { showTrusted = true } label: {
                    SettingRow(label: "Senders whose images always load") {
                        Text(prefs.trustedSenders.isEmpty ? "None" : "\(prefs.trustedSenders.count)")
                            .font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .configKey("privacy.trustedSenders")
            }

            Card(title: "Notifications", note: "Notifications can show on the lock screen. “Sender only” keeps subjects off it.") {
                ChoiceRow(label: "Notifications show", key: "notifications.detail", value: $prefs.notificationDetail, options: [
                    (.full, "Sender, subject and preview"), (.senderOnly, "Sender only"), (.none, "Just “New mail”"),
                ])
            }

            Card(title: "What post keeps") {
                Text("Your OAuth client, account tokens and the cache's encryption key, in the keychain. These settings, in a plain JSON file (see Accounts). Mail you've looked at, in the cache, encrypted, unless you turn the cache off (see Storage). Attachments you preview go to a temporary folder that's emptied when post quits. No analytics, no crash reports, no servers but Google's.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(14)
            }
        }
    }
}

struct ReadingSettings: View {
    @Environment(AppModel.self) private var model
    @State private var showSenders = false

    var body: some View {
        if showSenders { DarkMailSenders { showSenders = false } } else { main }
    }

    private var main: some View {
        @Bindable var prefs = model.prefs
        return Page {
            Card(title: "Reading", note: "Grouping off: every email is its own row, and archiving or moving one moves only that email. On: one row per conversation, like Gmail.") {
                SwitchRow(label: "Mark emails read when opened", key: "reading.markReadOnOpen", isOn: $prefs.markReadOnOpen)
                SwitchRow(label: "Show a preview line in the list", key: "reading.showSnippets", isOn: $prefs.showSnippets)
                SwitchRow(label: "Hide quoted text in replies", key: "reading.hideQuotedText", isOn: $prefs.hideQuotedText)
                SwitchRow(label: "Group emails into conversations", key: "reading.conversations", isOn: $prefs.conversations)
                SwitchRow(label: "Newest message first", key: "reading.newestFirst", isOn: $prefs.newestFirst)
                SwitchRow(label: "Open every message in a conversation", key: "reading.expandThreads", isOn: $prefs.expandThreads)
                ChoiceRow(label: "Dark mail", key: "reading.darkMail", value: $prefs.darkMail, options: [
                    (.auto, "Text mail dark, newsletters as sent"), (.always, "Everything dark, newsletters too"), (.off, "Everything as sent"),
                ])
                Button { showSenders = true } label: {
                    SettingRow(label: "Senders shown their own way") {
                        let n = prefs.config.reading.darkMailSenders.count
                        Text(n == 0 ? "None" : "\(n)").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .configKey("reading.darkMailSenders")
            }
            HoverActionsCard()
            Card(title: "Sending") {
                ChoiceRow(label: "Undo send", key: "sending.undoSendSeconds", value: $prefs.undoSendSeconds, options: [
                    (0, "Off"), (5, "5 seconds"), (10, "10 seconds"), (20, "20 seconds"), (30, "30 seconds"),
                ])
            }
            Card(title: "Checking for mail", note: Notifier.available ? nil : "Notifications need post running as an app (make app), not from swift run.") {
                ChoiceRow(label: "Check every", key: "sync.pollSeconds", value: $prefs.pollSeconds, options: [
                    (15, "15 seconds"), (30, "30 seconds"), (60, "Minute"), (120, "2 minutes"), (300, "5 minutes"), (900, "15 minutes"),
                ])
                ChoiceRow(label: "Conversations per page", key: "sync.pageSize", value: $prefs.pageSize,
                          options: [20, 40, 60, 100].map { ($0, "\($0)") })
                SwitchRow(label: "Notify me about new mail in the inbox", key: "notifications.enabled", isOn: $prefs.notifications)
                    .onChange(of: prefs.notifications) { _, on in Notifier.requestPermission(enabled: on) }
                SwitchRow(label: "Unread count on the Dock icon", key: "notifications.dockBadge", isOn: $prefs.dockBadge)
                SwitchRow(label: "Show post in the menu bar", key: "notifications.menuBarExtra", isOn: $prefs.menuBarExtra)
            }
        }
    }
}

struct KeysSettings: View {
    @Environment(AppModel.self) private var model

    private let keys: [(String, String)] = [
        ("j / k  or  ↓ / ↑", "next / previous conversation"),
        ("⇧ j / k", "add the next / previous to the selection"),
        ("e", "archive"), ("#  or  ⌫", "move to Trash"), ("!", "mark as spam"),
        ("s", "star or unstar"), ("u", "toggle read"), ("⇧ i / ⇧ u", "mark read / unread"),
        ("r / a / f", "reply / reply all / forward"), ("c", "new message"), ("v", "move to folder"), ("/", "search"),
        ("g then i, s, t, d, e, a, u", "go to Inbox, Starred, Sent, Drafts, Archive, All Mail, Unread"),
        (";", "expand or collapse every message"), ("z", "undo"), ("esc", "clear the search, or close Settings"),
        ("⌘↩", "send (in a message)"), ("⇧⌘A", "attach files (in a message)"), ("⌘,", "open Settings"),
    ]

    var body: some View {
        @Bindable var prefs = model.prefs
        Page {
            Card(title: "Single-key shortcuts", note: "They only work in the main window and never while you're typing.") {
                SwitchRow(label: "Single-key shortcuts, like Gmail's", key: "keys.singleKey", isOn: $prefs.singleKeyShortcuts)
            }
            Card(title: "Keys") {
                ForEach(keys, id: \.0) { k, v in
                    HStack(spacing: 12) {
                        Text(k).font(Theme.mono(12)).foregroundStyle(Theme.accent).frame(width: 210, alignment: .leading)
                        Text(v).font(.system(size: 13)).foregroundStyle(Theme.ink)
                        Spacer()
                    }
                    .padding(.horizontal, 12).frame(minHeight: 34)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
                }
            }
        }
    }
}

/// How far back to load mail ahead of time.
enum LoadPeriod {
    static let choices: [(value: Int, label: String)] = [
        (0, "Nothing"), (7, "Week"), (30, "Month"), (90, "3 months"), (180, "6 months"), (365, "Year"),
    ]

    /// The choices, plus a number of days set by hand in the config file.
    static func options(including days: Int) -> [(value: Int, label: String)] {
        let all = choices.map { $0.value == 0 ? (0, "Don't load ahead") : $0 }
        return all.contains { $0.0 == days } ? all : all + [(days, "\(days) days")]
    }
}

struct CacheSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        let off = !prefs.cacheEnabled
        Page {
            Card(title: "Cache", note: "Lists and messages open from the cache at once, while post checks with Gmail in the background; only what changed is downloaded. Encrypted with AES-GCM and a key in your keychain. Changing encryption, or turning the cache off, empties it.") {
                SwitchRow(label: "Keep mail on this Mac", key: "cache.enabled", isOn: $prefs.cacheEnabled)
                SwitchRow(label: "Encrypt it", key: "cache.encrypt", isOn: $prefs.cacheEncrypt, disabled: off)
                SwitchRow(label: "Keep attachments too (up to \(prefs.config.cache.maxAttachmentMB) MB each)", key: "cache.attachments",
                          isOn: $prefs.cacheAttachments, disabled: off)
                ChoiceRow(label: "Load mail from the last", key: "cache.loadDays", value: $prefs.cacheLoadDays,
                          options: LoadPeriod.options(including: prefs.cacheLoadDays), disabled: off)
                ChoiceRow(label: "Unread mail to keep ready", key: "cache.prefetch", value: $prefs.cachePrefetch,
                          options: [(0, "Only the next conversation")] + [3, 5, 10, 20].map { ($0, "Top \($0) unread") }, disabled: off)
            }
            if model.loader.full, !off {
                Notice(tone: .info, symbol: "internaldrive",
                       text: "Loading stopped because the space for mail is nearly full. Pick a bigger size to load the rest.") { EmptyView() }
            }
            SizeTiers(off: off)
            Card(title: "On disk") {
                if let s = model.cacheStats {
                    SettingRow(label: "Size") { value(Format.size(Int(s.bytes))) }
                    SettingRow(label: "Conversations") { value("\(s.threads)") }
                    SettingRow(label: "Messages") { value("\(s.messages)") }
                    SettingRow(label: "Attachments") { value("\(s.files)") }
                    SettingRow(label: "File") {
                        Text(s.path).font(Theme.mono(11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head).textSelection(.enabled)
                    }
                } else {
                    Text("Nothing cached.").font(.system(size: 12.5)).foregroundStyle(Theme.faint)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                if let e = model.cacheError {
                    Text(e).foregroundStyle(Theme.danger).font(.system(size: 11.5)).padding(12)
                }
                HStack(spacing: 8) {
                    Button("Clear cache…") {
                        let model = model
                        PostDialog.shared.show(.init(
                            title: "Clear the cache?",
                            message: "Everything post has kept on disk is deleted and its key replaced. Your mail stays in Gmail; post downloads it again as you read.",
                            confirm: "Clear cache", destructive: true,
                            onConfirm: { _ in Task { await model.clearCache() } }))
                    }
                    .buttonStyle(QuietButtonStyle(danger: true))
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.cache?.url ?? MailCache.defaultURL(demo: model.isDemo)])
                    }
                    .buttonStyle(QuietButtonStyle())
                    .disabled(model.cacheStats == nil)
                    Spacer()
                }
                .padding(12)
            }
        }
        .onAppear { model.refreshCacheStats() }
    }

    private func value(_ s: String) -> some View { Text(s).font(.system(size: 13)).foregroundStyle(Theme.muted) }
}


/// Everyone whose images load without asking, on a page of its own (the list only grows).
private struct TrustedSenders: View {
    @Environment(AppModel.self) private var model
    let back: () -> Void
    @State private var search = ""

    var body: some View {
        let prefs = model.prefs
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = prefs.trustedSenders.filter { q.isEmpty || $0.lowercased().contains(q) }
        Page {
            BackLink(title: "Privacy", action: back)
            Text("Images in mail from these senders load on their own, unless Gmail couldn't verify who sent it. Add someone with “Always for sender” on one of their messages.")
                .font(.system(size: 12.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if !prefs.trustedSenders.isEmpty {
                FilterField(prompt: "Search \(prefs.trustedSenders.count) senders", text: $search)
            }
            Card(title: "Senders whose images always load", key: "privacy.trustedSenders") {
                if prefs.trustedSenders.isEmpty {
                    Text("None yet.").font(.system(size: 12.5)).foregroundStyle(Theme.faint)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                } else if shown.isEmpty {
                    Text("No sender matches “\(search)”.").font(.system(size: 12.5)).foregroundStyle(Theme.faint)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                ForEach(shown, id: \.self) { s in
                    SettingRow(label: s) { RemoveButton(help: "Stop loading their images") { prefs.untrust(s) } }
                }
            }
            if prefs.trustedSenders.count > 1 {
                HStack {
                    Spacer()
                    Button("Remove all…") {
                        PostDialog.shared.show(.init(title: "Remove all \(prefs.trustedSenders.count) senders?",
                                                     message: "Their images will wait for you to load them again.",
                                                     confirm: "Remove all", destructive: true,
                                                     onConfirm: { _ in prefs.update { $0.privacy.trustedSenders = [] } }))
                    }
                    .buttonStyle(QuietButtonStyle(danger: true))
                }
            }
        }
    }
}

/// Senders whose mail is always dark, or always as sent, whatever "Dark mail" says.
private struct DarkMailSenders: View {
    @Environment(AppModel.self) private var model
    let back: () -> Void
    @State private var search = ""

    var body: some View {
        let prefs = model.prefs
        let all = prefs.config.reading.darkMailSenders
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = all.keys.filter { q.isEmpty || $0.contains(q) }.sorted()
        Page {
            BackLink(title: "Reading", action: back)
            Text("Mail from these senders is shown the way you picked, whatever “Dark mail” says. Add someone with the sun or moon button on one of their emails.")
                .font(.system(size: 12.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if all.count > 5 || !search.isEmpty { FilterField(prompt: "Search \(all.count) senders", text: $search) }
            Card(title: "Senders shown their own way", key: "reading.darkMailSenders") {
                if shown.isEmpty {
                    Text(all.isEmpty ? "None yet." : "No sender matches “\(search)”.").font(.system(size: 12.5)).foregroundStyle(Theme.faint)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                ForEach(shown, id: \.self) { s in
                    SettingRow(label: s) {
                        MiniSegmented(options: [(Config.DarkMail.always, "Dark"), (.off, "As sent")],
                                      selection: Binding(get: { all[s] ?? .off }, set: { prefs.setDarkMail($0, for: s) }))
                        RemoveButton(help: "Show their mail like everyone else's") { prefs.setDarkMail(nil, for: s) }
                    }
                }
            }
        }
    }
}

/// Where every setting lives, with ways to open it.
private struct ConfigFileCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let prefs = model.prefs
        Card(title: "Config file", note: "Every setting is kept in this one JSON file, and edits to it show up in post at once. Hover over a setting to see its key. See the README for the command line (post config …).") {
            SettingRow(label: prefs.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"), symbol: "curlybraces") {
                Button("Open") { prefs.saveNow(); NSWorkspace.shared.open(prefs.url) }.buttonStyle(QuietButtonStyle())
                Button("Show in Finder") { prefs.saveNow(); NSWorkspace.shared.activateFileViewerSelecting([prefs.url]) }
                    .buttonStyle(QuietButtonStyle())
            }
            if let e = prefs.fileError {
                Text(e).foregroundStyle(Theme.danger).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true).padding(12)
            }
            if prefs.readOnly {
                Text("The demo reads this file but never writes it.").font(.system(size: 11.5)).foregroundStyle(Theme.faint).padding(12)
            }
        }
    }
}


/// Which buttons show on an email when the pointer is over it: a live row, and the choices under it.
private struct HoverActionsCard: View {
    @Environment(AppModel.self) private var model
    private var chosen: [Config.HoverAction] { model.prefs.config.reading.hoverActions }

    var body: some View {
        Card(title: "Buttons on hover", key: "reading.hoverActions",
             note: "Click to add or take away. They show left to right in the order you add them, and act on that one email.") {
            VStack(alignment: .leading, spacing: 14) {
                // What a row looks like with these.
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(Theme.accent).frame(width: 7, height: 7).padding(.top, 6)
                    VStack(alignment: .leading, spacing: 2.5) {
                        Text("Ada Lovelace").font(.system(size: 13)).foregroundStyle(Theme.text)
                        Text("Notes on the engine").font(.system(size: 12.5)).foregroundStyle(Theme.ink)
                        Text("I've finished the table for the Bernoulli numbers…").font(.system(size: 12)).foregroundStyle(Theme.faint)
                    }
                    Spacer()
                }
                .padding(.leading, 9).padding(.trailing, 14).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: Theme.radiusSm).fill(Theme.list))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusSm).strokeBorder(Theme.border, lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    if !chosen.isEmpty {
                        HoverBar(actions: chosen, unread: true, starred: false) { _ in }
                            .padding(.top, 5).padding(.trailing, 8)
                    }
                }
                .frame(maxWidth: 520)

                ViewThatFits(in: .horizontal) {
                    choices(Config.HoverAction.allCases)
                    VStack(alignment: .leading, spacing: 8) { // two rows in a narrow window
                        choices(Array(Config.HoverAction.allCases.prefix(3)))
                        choices(Array(Config.HoverAction.allCases.dropFirst(3)))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
        }
    }

    private func choices(_ actions: [Config.HoverAction]) -> some View {
        HStack(spacing: 8) {
            ForEach(actions, id: \.self) { a in
                let on = chosen.contains(a)
                Button {
                    model.prefs.update { c in
                        if on { c.reading.hoverActions.removeAll { $0 == a } } else { c.reading.hoverActions.append(a) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: HoverBar.look(a).symbol).font(.system(size: 11.5))
                        Text(HoverBar.name(a)).font(.system(size: 12.5, weight: on ? .medium : .regular))
                        if on, let n = chosen.firstIndex(of: a) {
                            Text("\(n + 1)").font(Theme.mono(10, .semibold)).foregroundStyle(Theme.accent)
                        }
                    }
                    .foregroundStyle(on ? Theme.text : Theme.muted)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.accentSoft : Theme.panel2))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(on ? Theme.accent.opacity(0.6) : Theme.border, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!on && chosen.count >= 5)
            }
        }
    }
}


/// How much room the cache may take, picked like a storage size in a store: one tile per size, and a
/// bar for what's used of it now.
struct SizeTiers: View {
    @Environment(AppModel.self) private var model
    let off: Bool
    static let tiers = [512, 1024, 2048, 4096, 8192, 16384]

    static func label(_ mb: Int) -> (String, String) {
        mb >= 1024 ? ("\(mb / 1024)", "GB") : ("\(mb)", "MB")
    }

    static func bytes(_ b: Int64) -> String {
        let mb = Double(b) / 1_048_576
        if mb >= 1024 { return String(format: "%.1f GB", mb / 1024) }
        if mb >= 10 { return "\(Int(mb.rounded())) MB" }
        return String(format: "%.1f MB", mb)
    }

    var body: some View {
        let limit = model.prefs.cacheMaxSizeMB
        let stats = model.cacheStats
        Card(title: "Space for mail", key: "cache.maxSizeMB",
             note: "When the cache fills up, post lets go of what you haven't opened in the longest time. Your mail stays in Gmail either way.") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    ForEach(Self.tiers, id: \.self) { mb in
                        let (n, unit) = Self.label(mb)
                        let on = limit == mb
                        Button { model.prefs.cacheMaxSizeMB = mb } label: {
                            VStack(spacing: 3) {
                                HStack(alignment: .firstTextBaseline, spacing: 3) {
                                    Text(n).font(.system(size: 20, weight: .semibold))
                                    Text(unit).font(.system(size: 11.5, weight: .medium))
                                }
                                .foregroundStyle(on ? Theme.text : Theme.ink)
                                Text(estimate(mb, stats)).font(.system(size: 10.5)).foregroundStyle(Theme.faint).lineLimit(1).minimumScaleFactor(0.85)
                                    .padding(.horizontal, 3)
                            }
                            .frame(maxWidth: .infinity).frame(height: 62)
                            .background(RoundedRectangle(cornerRadius: 9).fill(on ? Theme.accentSoft : Theme.panel2))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? Theme.accent : Theme.border, lineWidth: on ? 2 : 1))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                if !Self.tiers.contains(limit) {
                    Text("config.json sets \(limit) MB. Pick a size to change it.").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                }
                if let s = stats {
                    let used = Double(s.bytes) / Double(max(1, limit) * 1_048_576)
                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.panel2)
                                Capsule().fill(used > 0.9 ? Theme.warn : Theme.accent).frame(width: max(6, g.size.width * min(1, used)))
                            }
                        }
                        .frame(height: 8)
                        Text("Using \(Self.bytes(s.bytes)) of \(Self.label(limit).0) \(Self.label(limit).1)")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                }
            }
            .padding(14)
            .disabled(off)
            .opacity(off ? 0.45 : 1)
        }
    }

    /// Roughly how many emails fit, from the ones already kept. Attachments and pictures vary far too much
    /// for more than a round number: the smallest size gets one, and the others are multiples of it.
    private func estimate(_ mb: Int, _ s: MailCache.Stats?) -> String {
        guard let s, s.messages > 20, s.bytes > 0 else { return " " }
        let least = Self.tiers[0]
        let n = Self.round(Double(least) * 1_048_576 * Double(s.messages) / Double(s.bytes)) * Double(mb / least)
        return "~\(Self.short(n)) emails"
    }

    /// The nearest of 1, 1.5, 2, 2.5, 3, 4, 5, 6, 8 (times ten, a hundred…).
    static func round(_ n: Double) -> Double {
        guard n >= 1 else { return 1 }
        let unit = pow(10, floor(log10(n)))
        return [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10].min { abs($0 * unit - n) < abs($1 * unit - n) }! * unit
    }

    /// 960, 1.6k, 30k, 1.3M.
    static func short(_ n: Double) -> String {
        let (v, unit) = n >= 1_000_000 ? (n / 1_000_000, "M") : n >= 1000 ? (n / 1000, "k") : (n, "")
        return (v >= 10 || v == v.rounded() ? "\(Int(v.rounded()))" : String(format: "%.1f", v)) + unit
    }
}
