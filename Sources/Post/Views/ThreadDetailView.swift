import AppKit
import PostKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct ThreadDetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let d = model.detail {
                conversation(d)
            } else if model.detailLoading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let e = model.detailError {
                placeholder(symbol: "exclamationmark.triangle", text: e)
            } else if model.selection.count > 1 {
                bulk
            } else {
                // Nothing open: the pane stays blank.
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.bg)
    }

    private func placeholder(symbol: String?, text: String) -> some View {
        VStack(spacing: 12) {
            if let symbol { Image(systemName: symbol).foregroundStyle(Theme.faint) }
            else { PixelArt(rows: PixelArt.envelope, size: 44, color: Theme.border) }
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.faint).multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bulk: some View {
        VStack(spacing: 14) {
            Text("\(model.count(model.selection.count)) selected")
                .font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                Button("Archive") { model.perform(.archive) }.buttonStyle(QuietButtonStyle())
                Button("Mark as read") { model.perform(.markRead) }.buttonStyle(QuietButtonStyle())
                Button("Star") { model.perform(.star) }.buttonStyle(QuietButtonStyle())
                Button("Move to Trash") { model.perform(.trash) }.buttonStyle(QuietButtonStyle(danger: true))
            }
            Text("Right-click for folders, spam and more.").font(.system(size: 12)).foregroundStyle(Theme.faint)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func conversation(_ d: ThreadDetail) -> some View {
        ScrollViewReader { proxy in
        ScrollView {
            Color.clear.frame(height: 0).id("top")
            VStack(alignment: .leading, spacing: 10) {
                // One email on its own reads like a classic mail client: its headers (From, To, Subject…)
                // sit on the email itself, so no title or reply bar above it.
                let classic = !model.prefs.conversations && d.messages.count == 1
                if !classic {
                VStack(alignment: .leading, spacing: 8) {
                    Text(d.subject.isEmpty ? "(no subject)" : d.subject)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if model.multipleAccounts, let a = model.account(d.key.accountId) {
                            HStack(spacing: 5) {
                                Circle().fill(Color(hex: a.color.hex)).frame(width: 6, height: 6)
                                Text(a.email).font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
                            }
                        }
                        if let f = folder(d) {
                            Label(f.names, systemImage: "folder").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                                .help(f.paths)
                        }
                        Spacer()
                        if d.messages.count > 1 {
                            Button(d.expanded.count == d.messages.count ? "Collapse all" : "Expand all") { model.expandAll() }
                                .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                        }
                    }
                }
                .padding(.bottom, 6)
                }

                let newestFirst = model.prefs.newestFirst
                let ordered = newestFirst ? Array(d.messages.reversed()) : d.messages
                if newestFirst && !classic { replyBar(d) }
                VStack(alignment: .leading, spacing: 0) {
                    // One email on its own keeps the same card (and web view) from email to email: the next
                    // one draws over the last instead of starting from a blank view.
                    let cards = ordered.enumerated().map { i, m in (slot: classic ? "single" : m.id, i: i, m: m) }
                    ForEach(cards, id: \.slot) { card in
                        let i = card.i, m = card.m
                        if i > 0 { Rectangle().fill(Theme.borderStrong).frame(height: 1).padding(.vertical, 6) }
                        MessageCard(message: m, expanded: d.expanded.contains(m.id), inline: d.inline[m.id] ?? [:],
                                    isLast: m.id == d.messages.last?.id)
                    }
                }
                .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.panel))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Theme.border, lineWidth: 1))
                if !newestFirst && !classic { replyBar(d) }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
            .frame(maxWidth: 940, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: d.key) { proxy.scrollTo("top", anchor: .top) }
        }
    }

    @ViewBuilder
    private func replyBar(_ d: ThreadDetail) -> some View {
        if let last = d.messages.last(where: { !$0.isDraft }) {
            HStack(spacing: 8) {
                Button { model.reply(.reply, to: last) } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                if last.to.count + last.cc.count > 1 {
                    Button { model.reply(.replyAll, to: last) } label: { Label("Reply all", systemImage: "arrowshape.turn.up.left.2") }
                }
                Button { model.reply(.forward, to: last) } label: { Label("Forward", systemImage: "arrowshape.turn.up.right") }
            }
            .buttonStyle(QuietButtonStyle())
            .padding(.vertical, 4)
        }
    }

    /// The folder (or folders) the conversation is filed in, as a path: `org/homelab/ghaction`.
    /// The folders it's in, by name ("europe-trip-2026"); the full paths show on hover.
    private func folder(_ d: ThreadDetail) -> (names: String, paths: String)? {
        let paths = d.labelIds.compactMap { id -> String? in
            guard let l = model.label(id, in: d.key.accountId), l.isUserVisible else { return nil }
            return l.name
        }
        .sorted()
        guard !paths.isEmpty else { return nil }
        return (paths.map(FolderNode.lastComponent).joined(separator: ", "), paths.joined(separator: "\n"))
    }
}

struct MessageCard: View {
    @Environment(AppModel.self) private var model
    let message: MailMessage
    let expanded: Bool
    let inline: [String: String]
    let isLast: Bool
    @State private var height: CGFloat = 0
    /// Whether this body's real height is known (measured, or remembered from last time it was open).
    @State private var measured = false
    @State private var rendered: EmailDocument.Rendered?
    @State private var plain: PlainBody?
    @State private var showDetails = false
    private func askUnsubscribe() {
        let m = m, model = model
        PostDialog.shared.show(.init(title: "Unsubscribe from \(m.from.displayName)?", message: unsubscribeExplainer,
                                     confirm: "Unsubscribe", onConfirm: { _ in Task { await model.unsubscribe(m) } }))
    }
    @State private var quickLook: URL?

    private var m: MailMessage { message }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if expanded { full } else { collapsed }
        }
        .quickLookPreview($quickLook)
        .onChange(of: m.id) { showDetails = false; quickLook = nil }
    }

    // MARK: collapsed

    private var collapsed: some View {
        HStack(spacing: 10) {
            Avatar(address: m.from.email, name: m.from.displayName, size: 24)
            Text(m.from.displayName).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
            if m.isDraft { Text("Draft").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.danger) }
            Text(m.snippet).font(.system(size: 12.5)).foregroundStyle(Theme.faint).lineLimit(1)
            Spacer(minLength: 8)
            if !m.attachments.isEmpty { Image(systemName: "paperclip").font(.system(size: 11)).foregroundStyle(Theme.faint) }
            Text(Format.short(m.date)).font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture { model.toggleExpanded(m.id) }
    }

    // MARK: expanded

    private var full: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if !model.prefs.conversations { Rectangle().fill(Theme.border).frame(height: 1) }
            warnings
            if m.isDraft {
                HStack {
                    Text("This is a draft.").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button("Continue editing") { Task { await model.editDraft(m) } }.buttonStyle(QuietButtonStyle(prominent: true))
                }
            }
            privacyNotice
            if isPlainText { plainBody } else { messageBody(rendered) }
            if rendered?.hasQuotedText == true || (isPlainText && plain?.quote != nil) {
                let shown = model.showQuotes.contains(m.id)
                Button {
                    if shown { model.showQuotes.remove(m.id) } else { model.showQuotes.insert(m.id) }
                } label: {
                    Label(shown ? "Hide quoted text" : "Show quoted text", systemImage: "ellipsis")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                }
                .buttonStyle(.plain)
            }
            if !m.attachments.isEmpty { attachments }
        }
        .padding(16)
        .task(id: renderKey) { await render() }
    }

    @ViewBuilder
    private var header: some View {
        if model.prefs.conversations { modernHeader } else { classicHeader }
    }

    /// From, To, Cc, Date, Subject, one labeled line each, like a classic mail client.
    private var classicHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                // Side by side only while the lines keep a readable width.
                classicRows.frame(minWidth: 300, idealWidth: 300, maxWidth: .infinity, alignment: .leading)
                actions.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                actions.fixedSize().frame(maxWidth: .infinity, alignment: .trailing)
                classicRows
            }
        }
    }

    private var classicRows: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                label("From")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(m.from.name.map { "\($0) <\(m.from.email)>" } ?? m.from.email)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).textSelection(.enabled)
                    authBadge
                    CopyAddressButton(addresses: [m.from])
                }
            }
            if !m.replyTo.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    classicRow("Reply-To", m.replyTo.map(\.readable).joined(separator: ", "))
                    CopyAddressButton(addresses: m.replyTo)
                }
            }
            classicRow("To", m.to.isEmpty ? "(no recipients)" : m.to.map(\.readable).joined(separator: ", "))
            if !m.cc.isEmpty { classicRow("Cc", m.cc.map(\.readable).joined(separator: ", ")) }
            if !m.bcc.isEmpty { classicRow("Bcc", m.bcc.map(\.readable).joined(separator: ", ")) }
            classicRow("Date", Format.long(m.date))
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                label("Subject")
                Text(m.subject.isEmpty ? "(no subject)" : m.subject)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let f = folderNames { classicRow("Folder", f) }
        }
    }

    private func label(_ k: String) -> some View {
        // A fixed-width column, right-aligned, so the values line up (a Grid mis-measured these rows).
        Text(k).font(.system(size: 12)).foregroundStyle(Theme.faint).lineLimit(1)
            .frame(width: 58, alignment: .trailing)
    }

    private func classicRow(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            label(k)
            Text(v).font(.system(size: 12.5)).foregroundStyle(Theme.ink).textSelection(.enabled)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The folders this email is in, by name.
    private var folderNames: String? {
        let names = m.labelIds.compactMap { id -> String? in
            guard let l = model.label(id, in: m.accountId), l.isUserVisible else { return nil }
            return FolderNode.lastComponent(l.name)
        }.sorted()
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    private var actions: some View {
        HStack(spacing: 0) {
            darkButton
            IconButton(symbol: "arrowshape.turn.up.left", help: "Reply (r)") { model.reply(.reply, to: m) }
            IconButton(symbol: "arrowshape.turn.up.left.2", help: "Reply all (a)") { model.reply(.replyAll, to: m) }
            IconButton(symbol: "arrowshape.turn.up.right", help: "Forward (f)") { model.reply(.forward, to: m) }
            Menu {
                moreMenu
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28)
        }
    }

    /// Dark or as sent, for everything from this sender.
    @ViewBuilder
    private var darkButton: some View {
        if let r = rendered, !r.isPlain {
            let sender = m.from.email
            let dark = model.prefs.darkMail(for: sender).showsDark(designed: r.isDesigned)
            IconButton(symbol: dark ? "sun.max" : "moon", help: dark ? "Show mail from \(sender) as sent" : "Show mail from \(sender) dark",
                       active: model.prefs.hasOwnDarkMail(sender)) {
                model.prefs.flipDarkMail(for: sender, designed: r.isDesigned)
            }
        }
    }

    private var modernHeader: some View {
        HStack(alignment: .top, spacing: 11) {
            Avatar(address: m.from.email, name: m.from.displayName, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(m.from.name ?? m.from.email).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text)
                    if m.from.name != nil {
                        Text(m.from.email).font(.system(size: 12)).foregroundStyle(Theme.muted).textSelection(.enabled)
                    }
                    authBadge
                    CopyAddressButton(addresses: [m.from])
                }
                Button { showDetails.toggle() } label: {
                    HStack(spacing: 4) {
                        Text(recipientLine).lineLimit(1)
                        Image(systemName: showDetails ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .semibold))
                    }
                    .font(.system(size: 12)).foregroundStyle(Theme.faint)
                }
                .buttonStyle(.plain)
                if showDetails { details }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                Text(Format.short(m.date)).font(Theme.mono(10.5)).foregroundStyle(Theme.faint).help(Format.long(m.date))
                HStack(spacing: 0) {
                    darkButton
                    IconButton(symbol: "arrowshape.turn.up.left", help: "Reply (r)") { model.reply(.reply, to: m) }
                    IconButton(symbol: "arrowshape.turn.up.left.2", help: "Reply all (a)") { model.reply(.replyAll, to: m) }
                    IconButton(symbol: "arrowshape.turn.up.right", help: "Forward (f)") { model.reply(.forward, to: m) }
                    Menu {
                        moreMenu
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 28)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 1) { if !isLast || (model.detail?.messages.count ?? 0) > 1 { model.toggleExpanded(m.id) } }
    }

    @ViewBuilder
    private var authBadge: some View {
        switch m.auth.verdict {
        case .pass:
            Image(systemName: "checkmark.seal").font(.system(size: 11)).foregroundStyle(Theme.ok.opacity(0.8))
                .help("Gmail verified this came from \(m.from.domain) (\(authSummary)).")
        case .fail:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Theme.danger)
                .help("Gmail could not verify this came from \(m.from.domain) (\(authSummary)).")
        case .unknown:
            EmptyView()
        }
    }

    private var authSummary: String {
        [("SPF", m.auth.spf), ("DKIM", m.auth.dkim), ("DMARC", m.auth.dmarc)].compactMap { k, v in v.map { "\(k) \($0)" } }.joined(separator: ", ")
    }

    private var recipientLine: String {
        let me = m.accountId.lowercased()
        let names = (m.to + m.cc).map { $0.id == me ? "me" : $0.shortName }
        if names.isEmpty { return "to (undisclosed)" }
        return "to " + (names.count > 4 ? names.prefix(4).joined(separator: ", ") + " +\(names.count - 4)" : names.joined(separator: ", "))
    }

    private var details: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 3) {
            row("from", m.from.readable)
            if !m.replyTo.isEmpty { row("reply-to", m.replyTo.map(\.readable).joined(separator: ", ")) }
            row("to", m.to.map(\.readable).joined(separator: ", "))
            if !m.cc.isEmpty { row("cc", m.cc.map(\.readable).joined(separator: ", ")) }
            if !m.bcc.isEmpty { row("bcc", m.bcc.map(\.readable).joined(separator: ", ")) }
            row("date", Format.long(m.date))
            if !authSummary.isEmpty { row("checked", authSummary) }
            row("size", Format.size(m.sizeEstimate))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.radiusSm).fill(Theme.panel2))
        .padding(.top, 4)
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
            Text(v).font(.system(size: 12)).foregroundStyle(Theme.ink).textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var moreMenu: some View {
        Button("Reply") { model.reply(.reply, to: m) }
        Button("Reply all") { model.reply(.replyAll, to: m) }
        Button("Forward") { model.reply(.forward, to: m) }
        Divider()
        if !model.remoteAllowed(m) {
            Button("Load remote images") { model.allowedRemote.insert(m.id) }
        }
        if model.prefs.isTrusted(m.from.email) {
            Button("Stop loading images from \(m.from.email)") {
                model.prefs.untrust(m.from.email)
            }
        } else {
            Button("Always load images from \(m.from.email)") { model.prefs.trust(m.from.email) }
        }
        Divider()
        Button("Copy sender address") { copy(m.from.email) }
        Button("Show original") { Task { await model.showOriginal(m) } }
        Button("Save as .eml…") { saveEml() }
        if unsubscribe != nil {
            Divider()
            Button("Unsubscribe…") { askUnsubscribe() }
        }
    }

    // MARK: warnings and privacy

    @ViewBuilder
    private var warnings: some View {
        if m.auth.verdict == .fail {
            Notice(tone: .danger, symbol: "exclamationmark.shield",
                   text: "Gmail couldn't confirm this came from \(m.from.domain) (\(authSummary)). Be careful with its links and attachments.") { EmptyView() }
        }
        if m.from.nameHidesOtherAddress, let n = m.from.name {
            Notice(tone: .warn, symbol: "person.crop.circle.badge.exclamationmark",
                   text: "The name says “\(n)” but it was sent from \(m.from.email).") { EmptyView() }
        }
        if let rt = m.replyTo.first, rt.domain != m.from.domain, !m.isSent {
            Notice(tone: .info, symbol: "arrowshape.turn.up.left",
                   text: "Replies go to \(rt.email), not \(m.from.email).") { EmptyView() }
        }
    }

    @ViewBuilder
    private var privacyNotice: some View {
        if let r = rendered {
            // Trackers are removed quietly (no notice); only blocked images, which you may want, get one.
            let blocked = r.info.blockedRemote
            if blocked > 0 {
                Notice(tone: .info, symbol: "eye.slash",
                       text: "Blocked \(blocked) remote image\(blocked == 1 ? "" : "s"). The sender can't tell you opened this.") {
                    HStack(spacing: 12) {
                        SmallLinkButton(title: "Load images") { model.allowedRemote.insert(m.id) }
                        if m.auth.verdict != .fail {
                            SmallLinkButton(title: "Always for sender") { model.prefs.trust(m.from.email) }
                        }
                    }
                }
            }
        }
    }

    // MARK: body

    /// Mail with no HTML part is shown as native text: no web view, no web content process.
    private var isPlainText: Bool { (m.html ?? "").isEmpty && !(m.text ?? "").isEmpty }

    private var renderKey: String { Self.renderKey(m, model: model, inline: inline) }

    static func renderKey(_ m: MailMessage, model: AppModel, inline: [String: String]) -> String {
        let dark = model.prefs.darkMail(for: m.from.email)
        return "\(m.id)|\(model.remoteAllowed(m))|\(model.prefs.blockTrackers)|\(model.prefs.cleanLinks)|\(dark.rawValue)|\(model.showQuotes.contains(m.id) || !model.prefs.hideQuotedText)|\(inline.count)|\(ThemeState.shared.mailColors.key)"
    }

    static func options(_ m: MailMessage, model: AppModel, inline: [String: String]) -> EmailDocument.Options {
        EmailDocument.Options(
            sanitize: SanitizeOptions(allowRemote: model.remoteAllowed(m), blockTrackers: model.prefs.blockTrackers,
                                      cleanLinks: model.prefs.cleanLinks, inlineImages: inline),
            dark: model.prefs.darkMail(for: m.from.email),
            hideQuotes: model.prefs.hideQuotedText && !model.showQuotes.contains(m.id),
            colors: ThemeState.shared.mailColors
        )
    }

    /// Renders an email into the cache before it's opened, so opening it is instant.
    static func prepare(_ m: MailMessage, model: AppModel, inline: [String: String]) async {
        guard !(m.html ?? "").isEmpty else { return }
        let key = renderKey(m, model: model, inline: inline)
        guard RenderCache.html(key) == nil else { return }
        let opts = options(m, model: model, inline: inline), html = m.html, text = m.text
        let r = await Task.detached(priority: .utility) { EmailDocument.render(html: html, text: text, options: opts) }.value
        RenderCache.put(key, html: r)
    }

    /// Sanitizing a big newsletter takes a few milliseconds of regex work: do it off the main thread,
    /// and remember the result so scrolling back or re-expanding a message costs nothing.
    private func render() async {
        let key = renderKey
        if isPlainText {
            let text = m.text ?? "", clean = model.prefs.cleanLinks
            if let hit = RenderCache.plain(key) { plain = hit; return }
            let body = await Task.detached(priority: .userInitiated) { PlainText.render(text, cleanLinks: clean) }.value
            RenderCache.put(key, plain: body)
            plain = body
            return
        }
        if let hit = RenderCache.html(key) { rendered = hit; return }
        let opts = Self.options(m, model: model, inline: inline)
        let html = m.html, text = m.text
        let r = await Task.detached(priority: .userInitiated) { EmailDocument.render(html: html, text: text, options: opts) }.value
        guard !Task.isCancelled else { return }
        RenderCache.put(key, html: r)
        rendered = r
    }

    @ViewBuilder
    private var plainBody: some View {
        if let p = plain {
            let showQuote = model.showQuotes.contains(m.id) || !model.prefs.hideQuotedText
            VStack(alignment: .leading, spacing: 10) {
                Text(p.main)
                if showQuote, let q = p.quote {
                    Text(q).foregroundStyle(Theme.muted)
                }
                if p.truncated {
                    Text("This message is very long; “Show original” has all of it.").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                }
            }
            .font(.system(size: 13.5))
            .foregroundStyle(Theme.text)
            .lineSpacing(3)
            .tint(Theme.accent)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Clicks go through the same checks as links in HTML mail.
            .environment(\.openURL, OpenURLAction { url in
                if let ref = p.links[url.absoluteString] { model.handleLink(ref, in: m) }
                return .handled
            })
        }
    }

    @ViewBuilder
    private func messageBody(_ r: EmailDocument.Rendered?) -> some View {
        if let r {
            let bodyEmpty = (m.html ?? "").isEmpty && (m.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if bodyEmpty {
                Text("(no text)").font(.system(size: 12.5)).foregroundStyle(Theme.faint)
            } else {
                EmailWebView(html: r.html, allowRemote: model.remoteAllowed(m),
                             dark: r.isDark && ThemeState.shared.mailColors.dark, height: $height) { i in
                    guard i < r.info.links.count else { return }
                    model.handleLink(r.info.links[i], in: m)
                }
                // Hidden until measured, then shown at full height in one step (no growing as it loads);
                // a body opened before starts at the height it had.
                // Hidden only the very first time, until measured; after that the card is reused and the
                // last email stays on screen until the next one has drawn, then swaps in one step.
                .frame(height: measured ? max(30, height) : 120)
                .opacity(measured ? 1 : 0)
                .transaction { $0.animation = nil }
                .onAppear {
                    if let h = RenderCache.height(renderKey) { height = h; measured = true }
                }
                .onChange(of: height) { _, h in
                    guard h > 0 else { return }
                    measured = true
                    RenderCache.put(renderKey, height: h)
                }
                .background(RoundedRectangle(cornerRadius: Theme.radiusSm).fill(r.isPlain || r.isDark ? .clear : Color.white))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSm))
            }
        }
    }

    // MARK: attachments

    private var attachments: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(m.attachments.count) ATTACHMENT\(m.attachments.count == 1 ? "" : "S")")
                .font(Theme.mono(10, .medium)).tracking(1.2).foregroundStyle(Theme.faint)
            FlowLayout(spacing: 6) {
                ForEach(m.attachments) { a in
                    AttachmentChip(attachment: a,
                                   preview: { Task { quickLook = try? await model.temporaryFile(for: a, accountId: m.accountId) } },
                                   save: { save(a) })
                }
            }
        }
    }

    private func save(_ a: MailAttachment) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = a.filename
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await model.data(for: a, accountId: m.accountId).write(to: url)
                Quarantine.mark(url)
            }
            catch { model.showError(error) }
        }
    }

    private func saveEml() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (m.subject.isEmpty ? "message" : m.subject.replacingOccurrences(of: "/", with: "-")) + ".eml"
        panel.allowedContentTypes = [UTType(filenameExtension: "eml") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do { try await model.rawData(m).write(to: url); Quarantine.mark(url) } catch { model.showError(error) }
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private var unsubscribe: UnsubscribeOptions? {
        UnsubscribeOptions.parse(header: m.listUnsubscribe, post: m.listUnsubscribePost)
    }

    private var unsubscribeExplainer: String {
        guard let u = unsubscribe else { return "" }
        if u.oneClick, let w = u.web { return "post will send \(w.host ?? "the sender") a one-click unsubscribe request. No page opens." }
        if let to = u.mailto { return "post will email an unsubscribe request to \(UnsubscribeOptions.mailtoParts(to).to) from \(m.accountId)." }
        if let w = u.web { return "This opens \(w.host ?? "the sender's") unsubscribe page in your browser." }
        return ""
    }
}

struct AttachmentChip: View {
    let attachment: MailAttachment
    let preview: () -> Void
    let save: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: Format.symbol(forMime: attachment.mimeType, name: attachment.filename))
                .font(.system(size: 14)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(attachment.filename).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                Text(Format.size(attachment.size)).font(Theme.mono(10)).foregroundStyle(Theme.faint)
            }
            Button(action: save) {
                Image(systemName: "arrow.down.circle").font(.system(size: 13)).foregroundStyle(hover ? Theme.text : Theme.muted)
            }
            .buttonStyle(.plain)
            .help("Save…")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: 260, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radiusSm).fill(hover ? Theme.elev : Theme.panel2))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusSm).strokeBorder(Theme.border, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: preview)
        .onHover { hover = $0 }
        .help("Click to preview with Quick Look")
    }
}

/// Lays children out in rows, wrapping when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

/// Rendered message bodies, keyed by message and render settings. NSCache drops entries under memory
/// pressure on its own; the cost limit keeps it to a few MB regardless.
@MainActor
enum RenderCache {
    private final class Box<T> { let value: T; init(_ v: T) { value = v } }
    private static let htmlCache: NSCache<NSString, Box<EmailDocument.Rendered>> = {
        let c = NSCache<NSString, Box<EmailDocument.Rendered>>(); c.totalCostLimit = 24 * 1_048_576; return c
    }()
    private static let plainCache: NSCache<NSString, Box<PlainBody>> = {
        let c = NSCache<NSString, Box<PlainBody>>(); c.countLimit = 200; return c
    }()
    static func html(_ k: String) -> EmailDocument.Rendered? { htmlCache.object(forKey: k as NSString)?.value }
    static func plain(_ k: String) -> PlainBody? { plainCache.object(forKey: k as NSString)?.value }
    static func put(_ k: String, html r: EmailDocument.Rendered) { htmlCache.setObject(Box(r), forKey: k as NSString, cost: r.html.utf8.count) }
    static func put(_ k: String, plain p: PlainBody) { plainCache.setObject(Box(p), forKey: k as NSString) }
    /// Last measured height of each rendered body, so reopening one doesn't grow it again.
    private static var heights: [String: CGFloat] = [:]
    static func height(_ k: String) -> CGFloat? { heights[k] }
    static func put(_ k: String, height h: CGFloat) {
        if heights.count > 2000 { heights.removeAll() }
        heights[k] = h
    }
    static func clear() { htmlCache.removeAllObjects(); plainCache.removeAllObjects(); heights.removeAll() }
}

/// Copies just the address (no name, brackets or `mailto:`), and shows a checkmark for a moment.
private struct CopyAddressButton: View {
    let addresses: [MailAddress]
    @State private var copies = 0
    @State private var copied = false

    var body: some View {
        let text = addresses.map(\.email).joined(separator: ", ")
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            copies += 1
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11)).foregroundStyle(copied ? Theme.ok : Theme.faint)
                .frame(width: 18, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(copied ? "Copied" : "Copy \(text)")
        .accessibilityLabel(copied ? "Copied" : "Copy \(text)")
        .task(id: copies) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copied = false
        }
    }
}
