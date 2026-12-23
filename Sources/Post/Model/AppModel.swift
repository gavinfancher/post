import AppKit
import Foundation
import Observation
import PostKit

/// An open conversation in the reading pane.
struct ThreadDetail: Identifiable {
    var key: ThreadKey
    var subject: String
    var messages: [MailMessage]
    var labelIds: Set<String>
    /// Message ids shown open (the rest are one-line summaries).
    var expanded: Set<String>
    /// cid → data: URI for each message's embedded images, once fetched.
    var inline: [String: [String: String]] = [:]
    var id: ThreadKey { key }
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    var message: String
    var isError = false
    var undo: (@MainActor () -> Void)?
    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

/// A link waiting for you to say yes before it opens.
struct LinkPrompt: Identifiable {
    let id = UUID()
    var link: LinkRef
    var url: URL
    var sender: MailAddress
}

struct RawSource: Identifiable {
    let id = UUID()
    var title: String
    var text: String
    var data: Data
}

enum ThreadAction {
    case archive, trash, restore, spam, notSpam, markRead, markUnread, star, unstar, moveToInbox
    case addLabel(String), removeLabel(String), moveToLabel(String)
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    let isDemoLaunch = CommandLine.arguments.contains("--demo") || ProcessInfo.processInfo.environment["POST_DEMO"] == "1"
    private(set) var isDemo = false
    let prefs: Preferences
    private var config: Config { prefs.config }

    // Accounts (kept in the config file)
    var accounts: [AccountInfo] { config.accounts.map(AccountInfo.init) }
    private var services: [String: MailService] = [:]
    var labels: [String: [GmailLabel]] = [:]
    private var historyIds: [String: String] = [:]

    // The local cache (nil when it's off in the config, or couldn't be opened)
    private(set) var cache: MailCache?
    var cacheStats: MailCache.Stats?
    var cacheError: String?
    /// True while the network couldn't be reached and what's shown came from the cache.
    var offline = false
    /// Loads recent mail ahead of time; the sidebar's status bar shows how far along it is.
    let loader = MailLoader()
    private var prefetchTask: Task<Void, Never>?
    private var labelRefresh: [String: Set<String>] = [:]
    private var labelRefreshTask: Task<Void, Never>?
    var accountErrors: [String: String] = [:]
    /// Where each account's Gmail filters stand against `rules` in the config.
    var ruleStatus: [String: RuleStatus] = [:]
    private var ruleTasks: [String: Task<Void, Never>] = [:]
    /// Every earlier version of the rules since an account's last good sync: a burst of edits cancels
    /// the syncs in between, and the filter made for the first version still has to go.
    private var rulesBefore: [String: [Config.Rule]] = [:]
    /// The rule the Rules settings should open, when one was just made from a message.
    var editRule: Int?
    /// Settings is open, as a panel over the mail in the main window.
    @ObservationIgnored var openSettingsWindow: () -> Void = {}
    var oauthConfig: OAuthClientConfig?
    var signingIn = false
    /// Conversations being dragged from the list (to drop on a folder).
    var draggingThreads: [ThreadKey]?
    var signInError: String?
    var started = false

    // The list
    private(set) var mailbox: Mailbox = .unifiedInbox
    private(set) var threads: [ThreadSummary] = []
    var loading = false
    private(set) var loadingMore = false
    /// Why the next page didn't load, until it does.
    private(set) var loadMoreError: String?
    /// Mail that's loaded but can't be shown yet: another account's list doesn't reach back that far, so
    /// there'd be a hole in the list above it (`MailSync.merge`).
    @ObservationIgnored private var waiting: [ThreadSummary] = []
    /// The oldest mail loaded for each account that has more.
    @ObservationIgnored private var pageEnds: [String: Date] = [:]
    /// Changes when the list starts over, so the bottom of the list knows to ask for more again.
    private(set) var listStamp = 0
    var listError: String?
    private var pageTokens: [String: String] = [:]
    private var listGeneration = 0
    /// The last refresh of the list didn't work, so what's shown may be out of date.
    @ObservationIgnored private var behind = false
    var searchText = ""
    private(set) var activeSearch: String?
    /// The list shows only unread email (any box, and search too). Stays on from box to box.
    var unreadOnly = false {
        didSet {
            guard unreadOnly != oldValue else { return }
            selection = []
            Task { await reload() }
        }
    }
    /// The box's list in the cache (its unread-only view kept apart).
    private var listCacheKey: String { mailbox.cacheKey + (unreadOnly ? "|unread" : "") }
    var focusSearch = 0

    // Selection and reading
    var selection: Set<ThreadKey> = []
    /// Where a selection starts, and the end that ⇧↑ and ⇧↓ move.
    private var anchor: ThreadKey?
    private var cursor: ThreadKey?
    var detail: ThreadDetail?
    var detailLoading = false
    var detailError: String?
    private var detailTask: Task<Void, Never>?
    /// What `detailTask` is loading, or loaded.
    @ObservationIgnored private var opening: ThreadKey?
    var allowedRemote: Set<String> = []
    var showQuotes: Set<String> = []
    /// Embedded (cid:) images per message id, already turned into data: URIs.
    @ObservationIgnored var inlineMaps: [String: [String: String]] = [:]
    /// Unread mail outside Spam and Trash, per account (see `badgeCount`).
    var unreadTotals: [String: Int] = [:]
    @ObservationIgnored private var unreadCountTask: Task<Void, Never>?

    // Overlays
    var toast: Toast?
    var linkPrompt: LinkPrompt?
    var rawSource: RawSource?

    // Composing
    var composers: [UUID: ComposeModel] = [:]
    var knownAddresses: [String: MailAddress] = [:]
    var openComposeWindow: ((UUID) -> Void)?

    private var pollTask: Task<Void, Never>?
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("\(AppModel.tempPrefix)\(ProcessInfo.processInfo.processIdentifier)")
    private static let tempPrefix = "com.gavinfancher.post-"

    /// Where the caches are, when it's not the usual place (the tests).
    private let cacheDirectory: URL?

    /// The app uses `shared`. The tests make their own, with settings and caches of their own.
    init(prefs: Preferences? = nil, cacheDirectory: URL? = nil) {
        let demo = CommandLine.arguments.contains("--demo") || ProcessInfo.processInfo.environment["POST_DEMO"] == "1"
        self.prefs = prefs ?? Preferences(readOnly: demo)
        self.cacheDirectory = cacheDirectory
        self.prefs.onChange = { [weak self] old, new in self?.configChanged(from: old, to: new) }
        AppearanceController.shared.apply(self.prefs.config.appearance)
    }

    // MARK: start-up

    func start() async {
        guard !started else { return }
        started = true
        clearOldTempFiles()
        if isDemoLaunch { await startDemo(); return }
        migrateAccountsFromDefaults()
        adoptKeychainItems()
        oauthConfig = OAuthClientConfig.load() ?? OAuthClientConfig.bundled()
        openCache()
        connectAccounts()
        if !accounts.isEmpty { await afterAccountsChanged() }
    }

    func startDemo() async {
        let personal = DemoMailService(email: "alex@example.com", seed: .personal)
        let work = DemoMailService(email: "alex@work.example.org", seed: .work)
        await start(accounts: [Config.Account(email: personal.email, color: "coral", name: "Alex Rivera"),
                               Config.Account(email: work.email, color: "sky", name: "Alex Rivera",
                                              signature: "Alex Rivera\nPlatform team")],
                    services: [personal, work])
    }

    /// Runs on these made-up accounts: no keychain, no Google. The demo and the tests.
    func start(accounts: [Config.Account], services made: [MailService]) async {
        started = true
        isDemo = true
        // The demo shares your settings but never saves them, and its accounts live only in memory.
        prefs.update { $0.accounts = accounts }
        for (a, s) in zip(accounts, made) { services[a.id] = mode(s) }
        // Demo mail is made up fresh each launch (its ids repeat), so its cache starts empty each time.
        for m in [false, true] { try? MailCache.clear(at: MailCache.defaultURL(demo: true, messages: m, in: cacheDirectory)) }
        openCache()
        await afterAccountsChanged()
    }

    /// Makes a Gmail client for each account in the config that has a sign-in in the keychain.
    private func connectAccounts() {
        guard !isDemo else { return }
        let ids = Set(accounts.map(\.id))
        for id in services.keys where !ids.contains(id) { services[id] = nil }
        for a in accounts where services[a.id] == nil {
            guard let config = oauthConfig, let tokens = OAuthTokens.load(for: a.email) else {
                accountErrors[a.id] = Keychain.exists(OAuthTokens.key(for: a.email))
                    ? "Not signed in on this Mac (the sign-in was saved by an older build of post)."
                    : "Not signed in on this Mac."
                continue
            }
            services[a.id] = mode(GmailClient(tokens: TokenManager(config: config, email: a.email, tokens: tokens)))
        }
    }

    /// Shows an account's error. When Google has ended the sign-in, the account is disconnected so the
    /// sidebar offers "Sign in again" (and nothing keeps retrying with a dead token).
    private func accountFailed(_ id: String, _ error: Error) {
        if GmailError.isCancelled(error) { return }
        if GmailError.isSignInEnded(error) { services[id] = nil }
        accountErrors[id] = error.localizedDescription
    }

    /// Re-saves post's keychain items once per signing identity, so ones an older build saved stop
    /// asking for your password. (The signing certificate is stable, so this runs once, not per build.)
    private func adoptKeychainItems() {
        let signer = Self.signingIdentity()
        guard UserDefaults.standard.string(forKey: "post.keychainSigner") != signer else { return }
        Keychain.adopt(["oauth-client", "cache-key"] + accounts.map { OAuthTokens.key(for: $0.email) })
        UserDefaults.standard.set(signer, forKey: "post.keychainSigner")
    }

    /// The certificate post is signed with ("adhoc" when there's none).
    private static func signingIdentity() -> String {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certs.first
        else { return "adhoc" }
        return (SecCertificateCopySubjectSummary(leaf) as String?) ?? "signed"
    }

    /// Before the config file, accounts lived in UserDefaults. Move them once.
    private func migrateAccountsFromDefaults() {
        struct Old: Decodable { var email: String; var color: String }
        struct OldPrefs: Decodable { var signatures: [String: String]? }
        guard prefs.fileError == nil, let d = UserDefaults.standard.data(forKey: "post.accounts"),
              let old = try? JSONDecoder().decode([Old].self, from: d) else { return }
        let sigs = UserDefaults.standard.data(forKey: "post.prefs")
            .flatMap { try? JSONDecoder().decode(OldPrefs.self, from: $0) }?.signatures ?? [:]
        prefs.update { c in
            for o in old where c.account(o.email) == nil {
                let id = o.email.lowercased()
                c.accounts.append(Config.Account(email: o.email, color: o.color,
                                                 name: sigs["name:\(id)"]?.nilIfBlank, signature: sigs[id]?.nilIfBlank))
            }
        }
        prefs.saveNow()
        UserDefaults.standard.removeObject(forKey: "post.accounts")
        UserDefaults.standard.removeObject(forKey: "post.prefs")
        UserDefaults.standard.removeObject(forKey: "post.prefs.demo")
    }

    /// First paint comes from the cache (labels, history id, the list); then Gmail is asked what changed.
    private func afterAccountsChanged() async {
        let ids = accounts.map(\.id)
        if let cache {
            for a in ids {
                if labels[a] == nil, let l = await cache.labels(account: a) { labels[a] = l }
                if historyIds[a] == nil, let h = await cache.meta("history:\(a)") { historyIds[a] = h }
                if unreadTotals[a] == nil, let u = await cache.meta("unread:\(a)").flatMap(Int.init) { unreadTotals[a] = u }
            }
            updateBadge()
        }
        async let list: Void = reload()
        await withTaskGroup(of: Void.self) { g in
            for a in ids {
                g.addTask {
                    // With labels and a history id from last time, only what changed since needs fetching.
                    if await self.labels[a] != nil, await self.historyIds[a] != nil {
                        await self.catchUp(a)
                    } else {
                        await self.baselineHistory(a) // first, so nothing that arrives meanwhile is missed
                        await self.refreshLabels(a)
                    }
                }
            }
        }
        await list
        for a in ids { syncRules(a) }
        startPolling()
        loadAhead()
        if !isDemo { Notifier.requestPermission(enabled: config.notifications.enabled) }
    }

    /// At launch: what changed while post was closed. No notifications for it.
    private func catchUp(_ a: String) async {
        guard let s = services[a], let since = historyIds[a] else { return }
        do {
            let d = try await s.history(since: since)
            defer { if services[a] != nil { setHistory(a, d.historyId) } }
            if let cache, !d.deletedMessages.isEmpty { await cache.removeMessages(account: a, ids: d.deletedMessages) }
            if d.reset { await refreshLabels(a) }
            else if !d.touchedLabels.isEmpty { await refreshLabels(a, only: d.touchedLabels) }
            accountErrors[a] = nil
            warm(a, touched: d.reset ? nil : d.touchedLabels, launch: true)
        } catch {
            if GmailError.isOffline(error) { offline = true; return }
            await refreshLabels(a)
        }
    }

    private func setHistory(_ a: String, _ h: String?) {
        historyIds[a] = h
        if let cache { Task { await cache.setMeta("history:\(a)", h) } }
    }

    // MARK: config

    private func configChanged(from old: Config, to new: Config) {
        if old.appearance != new.appearance { AppearanceController.shared.apply(new.appearance) }
        if old.sync.pollSeconds != new.sync.pollSeconds, pollTask != nil { startPolling() }
        if old.reading.conversations != new.reading.conversations { Task { await switchListMode() } }
        if old.notifications.dockBadge != new.notifications.dockBadge { updateBadge() }
        if old.cache != new.cache, started { openCache(); loadAhead() }
        if old.rules != new.rules, started {
            for a in accounts.map(\.id) { syncRules(a, previous: old.rules) }
        }
        if old.accounts.map(\.id) != new.accounts.map(\.id), started, !isDemo {
            connectAccounts()
            Task { await reload(); loadAhead() }
        }
    }

    // MARK: cache

    /// The local cache for this view: conversations and single emails are cached apart.
    private var cacheURL: URL { MailCache.defaultURL(demo: isDemo, messages: !config.reading.conversations, in: cacheDirectory) }
    /// The other view's. What you clear, turn off or remove goes from both.
    private var otherCacheURL: URL { MailCache.defaultURL(demo: isDemo, messages: config.reading.conversations, in: cacheDirectory) }

    /// A Gmail service as the list wants it: one row per email (MessageModeService) unless
    /// `reading.conversations` is on.
    private func mode(_ s: MailService) -> MailService {
        let base = (s as? MessageModeService)?.base ?? s
        return config.reading.conversations ? base : MessageModeService(base)
    }

    /// Switches between one row per email and one per conversation: same accounts, other view and cache.
    private func switchListMode() async {
        for (id, s) in services { services[id] = mode(s) }
        openCache()
        threads = []
        selection = []
        closeDetail()
        waiting = []
        reindex()
        await reload()
        loadAhead()
    }

    /// Loads recent mail (`cache.loadDays`) that isn't here yet, in the background, for these accounts or all.
    private func loadAhead(_ only: Set<String>? = nil) {
        guard let cache else { return }
        for a in accounts.map(\.id) where only?.contains(a) ?? true {
            guard let s = services[a] else { continue }
            loader.load(a, from: s, into: cache, days: config.cache.loadDays, concurrency: min(4, max(1, config.sync.concurrency / 2))) { [weak self] in
                self?.refreshCacheStats()
            }
        }
    }

    private func openCache() {
        loader.stop()
        let old = cache
        cache = nil
        cacheError = nil
        guard config.cache.enabled else {
            // Off means off: nothing of your mail stays on disk.
            Task {
                await old?.close()
                guard !config.cache.enabled else { return } // turned back on meanwhile
                for u in [cacheURL, otherCacheURL] { try? MailCache.clear(at: u) }
                refreshCacheStats()
            }
            return
        }
        MailCache.clear(at: otherCacheURL, unlessEncrypted: config.cache.encrypt)
        do { cache = try MailCache(url: cacheURL, config: config.cache, ephemeralKey: isDemo) }
        catch { cacheError = error.localizedDescription }
        refreshCacheStats()
    }

    func refreshCacheStats() {
        if let cache { Task { cacheStats = await cache.stats() } }
        else { cacheStats = MailCache.stats(at: cacheURL) }
    }

    func clearCache() async {
        let before = cacheStats?.bytes ?? 0
        if let cache { await cache.clear() } else { try? MailCache.clear(at: cacheURL) }
        try? MailCache.clear(at: otherCacheURL)
        // The history ids lived in the cache too; keep the ones in memory so checking for mail carries on.
        if let cache { for (a, h) in historyIds { await cache.setMeta("history:\(a)", h) } }
        refreshCacheStats()
        show("Cleared the cache (\(Format.size(Int(before))) freed).")
    }

    var hasAccounts: Bool { !accounts.isEmpty }
    /// No Google client post can use (none saved, or one an earlier build saved that this one can't read):
    /// nothing can connect until it's pasted again, so the setup screen shows.
    var needsSetup: Bool { !hasAccounts || (!isDemo && oauthConfig == nil) }
    /// Accounts in the config that post isn't connected to (no readable sign-in).
    func isConnected(_ id: String) -> Bool { isDemo || services[id] != nil }
    var disconnectedCount: Int { isDemo ? 0 : accounts.filter { services[$0.id] == nil }.count }
    var multipleAccounts: Bool { accounts.count > 1 }

    func account(_ id: String) -> AccountInfo? { accounts.first { $0.id == id } }
    func service(_ id: String) -> MailService? { services[id] }

    // MARK: accounts

    func saveOAuthConfig(_ c: OAuthClientConfig) throws {
        try c.save()
        oauthConfig = c
    }

    private var signInTask: Task<Void, Never>?

    /// Starts signing in; `cancelSignIn` stops waiting for the browser.
    func signIn() {
        signInTask?.cancel()
        signInTask = Task { await addAccount() }
    }

    func cancelSignIn() {
        signInTask?.cancel()
        signInTask = nil
        signingIn = false
    }

    func addAccount() async {
        guard let client = oauthConfig else { signInError = "Add your Google OAuth client first."; return }
        signingIn = true
        signInError = nil
        defer { signingIn = false }
        do {
            let tokens = try await OAuth.authorize(config: client) { url in
                Task { @MainActor in NSWorkspace.shared.open(url) }
            }
            NSApp.activate(ignoringOtherApps: true)
            let probe = GmailClient(tokens: TokenManager(config: client, email: "", tokens: tokens))
            let email = try await probe.profile().emailAddress
            try tokens.save(for: email)
            let id = email.lowercased()
            services[id] = mode(GmailClient(tokens: TokenManager(config: client, email: email, tokens: tokens)))
            accountErrors[id] = nil
            await cache?.welcome(account: id)
            if config.account(id) == nil {
                let used = Set(accounts.map(\.color))
                let color = AccountColor.allCases.first { !used.contains($0) } ?? .coral
                prefs.update { $0.accounts.append(Config.Account(email: email, color: color.rawValue)) }
            }
            await refreshLabels(id)
            await baselineHistory(id)
            await reload()
            syncRules(id) // on a new machine: the config's rules go into Gmail here
            startPolling()
            loadAhead([id])
            Notifier.requestPermission(enabled: config.notifications.enabled)
            show(accounts.count > 1 || config.account(id)?.rulesImported == true ? "Signed in to \(email)." : "Added \(email).")
        } catch {
            if case OAuthError.cancelled = error { return }
            signInError = error.localizedDescription
        }
    }

    func removeAccount(_ id: String) async {
        guard let a = account(id) else { return }
        // Disconnected first, so nothing starts for it (or saves a fresh sign-in) while Google is told.
        loader.stop(id)
        ruleTasks[id]?.cancel()
        ruleTasks[id] = nil
        services[id] = nil
        if !isDemo, let tokens = OAuthTokens.load(for: a.email) {
            await OAuth.revoke(token: tokens.refreshToken)
        }
        OAuthTokens.remove(for: a.email)
        labels[id] = nil
        historyIds[id] = nil
        accountErrors[id] = nil
        unreadTotals[id] = nil
        ruleStatus[id] = nil
        rulesBefore[id] = nil
        warmPending[id] = nil
        prefs.update { $0.accounts.removeAll { $0.id == id } }
        await cache?.forget(account: id)
        MailCache.forget(account: id, at: otherCacheURL)
        updateBadge()
        refreshCacheStats()
        if mailbox.accountId == id { mailbox = .unifiedInbox }
        closeDetail()
        selection = []
        await reload()
    }

    func setColor(_ color: AccountColor, for id: String) {
        prefs.update { c in
            if let i = c.accounts.firstIndex(where: { $0.id == id }) { c.accounts[i].color = color.rawValue }
        }
    }

    func setName(_ name: String, for id: String) {
        prefs.update { c in
            if let i = c.accounts.firstIndex(where: { $0.id == id }) { c.accounts[i].name = name.nilIfBlank }
        }
    }

    func setSignature(_ sig: String, for id: String) {
        prefs.update { c in
            if let i = c.accounts.firstIndex(where: { $0.id == id }) { c.accounts[i].signature = sig.isEmpty ? nil : sig }
        }
    }

    // MARK: labels and counts

    /// Fetches label counts: all of them, or just `only` (the ones a change touched).
    func refreshLabels(_ id: String, only: Set<String>? = nil) async {
        guard let s = services[id] else { return }
        do {
            let fresh = try await s.labels(only: only, previous: labels[id] ?? [], concurrency: config.sync.concurrency)
            guard services[id] != nil else { return }
            labels[id] = fresh
            labelIndex[id] = nil
            accountErrors[id] = nil
            offline = false
            await cache?.putLabels(account: id, fresh)
        } catch {
            if GmailError.isOffline(error) { offline = true }
            else { accountFailed(id, error) }
        }
        updateBadge()
    }

    /// Collects label ids to refresh and fetches them together a moment later, so ten quick
    /// archives cost a handful of requests rather than ten full refreshes.
    private func scheduleLabelRefresh(_ account: String, _ ids: Set<String>) {
        labelRefresh[account, default: []].formUnion(ids)
        labelRefreshTask?.cancel()
        labelRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, let self else { return }
            self.labelRefreshTask = nil // from here on it finishes: the next one starts its own
            let work = self.labelRefresh
            self.labelRefresh = [:]
            for (a, ids) in work { await self.refreshLabels(a, only: ids) }
        }
    }

    @ObservationIgnored private var labelIndex: [String: [String: GmailLabel]] = [:]

    func userLabels(_ id: String) -> [GmailLabel] {
        (labels[id] ?? []).filter(\.isUserVisible).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func label(_ labelId: String, in account: String) -> GmailLabel? {
        // Read `labels` first, always: that's what tells SwiftUI this view depends on the counts.
        // (The index is ignored by observation; going straight to it left rows showing old numbers.)
        guard let list = labels[account] else { return nil }
        if let idx = labelIndex[account] { return idx[labelId] }
        let idx = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        labelIndex[account] = idx
        return idx[labelId]
    }

    /// Unread conversations in a box (drafts count all, like Gmail).
    func unreadCount(_ box: Mailbox) -> Int {
        let ids = box.accountId.map { [$0] } ?? accounts.map(\.id)
        let labelId: String
        switch box.kind {
        case .system(let b):
            guard [.inbox, .unread, .spam, .drafts, .important, .starred].contains(b) else { return 0 }
            labelId = b.labelId ?? Gmail.unread
        case .label(let id, _): labelId = id
        }
        return ids.reduce(0) { sum, a in
            if box.systemBox == .unread { return sum + (unreadTotals[a] ?? label(Gmail.inbox, in: a)?.threadsUnread ?? 0) }
            let l = label(labelId, in: a)
            if box.systemBox == .drafts { return sum + (l?.threadsTotal ?? 0) }
            if box.systemBox == .starred { return sum }
            return sum + (l?.threadsUnread ?? 0)
        }
    }

    func createLabel(_ name: String, in account: String) async {
        let n = name.trimmingCharacters(in: CharacterSet(charactersIn: "/ ").union(.whitespacesAndNewlines))
        guard !n.isEmpty else { return }
        guard let s = services[account] else {
            show(accountErrors[account] ?? "That account isn't connected, so post can't make folders in it.", error: true)
            return
        }
        if userLabels(account).contains(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) {
            show("There's already a folder called \(FolderNode.lastComponent(n)) there.", error: true)
            return
        }
        show("Making \(FolderNode.lastComponent(n))…")
        do {
            // Gmail answers with the new label, so it goes in the sidebar at once: no need to fetch every
            // folder's counts again (one request each, which is slow with a lot of folders).
            let made = try await withTimeout(config.sync.actionTimeout) { try await s.createLabel(name: n) }
            labels[account, default: []].append(made)
            labelIndex[account] = nil
            await cache?.putLabels(account: account, labels[account] ?? [])
            show("Made the folder \(FolderNode.lastComponent(n)).")
        } catch { showError(error) }
    }

    /// Renames a folder in Gmail, and every folder inside it, then updates what the config says about them
    /// (favorites, hidden folders, order) so nothing points at the old name.
    func renameFolder(_ path: String, to newPath: String, in account: String) async {
        let target = newPath.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let s = services[account], !target.isEmpty, target != path else { return }
        let affected = userLabels(account).filter { $0.name == path || $0.name.hasPrefix(path + "/") }
            .sorted { $0.name.count < $1.name.count } // parents first
        let moved: @Sendable (String) -> String = { name in name == path ? target : target + name.dropFirst(path.count) }
        guard !target.hasPrefix(path + "/") else { return } // into itself
        if userLabels(account).contains(where: { l in
            l.name.caseInsensitiveCompare(target) == .orderedSame && !affected.contains { $0.id == l.id }
        }) {
            show("There's already a folder called \(FolderNode.lastComponent(target)) there.", error: true)
            return
        }
        // Show it now: rename the folders here, then tell Gmail. If Gmail says no, put it all back.
        let oldLabels = labels[account], oldMailbox = mailbox
        let ids = Set(affected.map(\.id))
        labels[account] = labels[account]?.map { l in
            var l = l
            if ids.contains(l.id) { l.name = moved(l.name) }
            return l
        }
        labelIndex[account] = nil
        func swapNames(_ old: String, _ new: String) {
            prefs.update { c in
                func fix(_ p: String) -> String { p == old || p.hasPrefix(old + "/") ? new + p.dropFirst(old.count) : p }
                c.sidebar.hiddenFolders = c.sidebar.hiddenFolders.map(fix)
                c.sidebar.folderOrder = c.sidebar.folderOrder.map(fix)
                c.sidebar.closedFolders = c.sidebar.closedFolders.map(fix)
                for i in c.sidebar.favorites.indices where c.sidebar.favorites[i].account == account || c.sidebar.favorites[i].account == nil {
                    if let f = c.sidebar.favorites[i].folder { c.sidebar.favorites[i].folder = fix(f) }
                }
            }
        }
        do {
            swapNames(path, target)
            if case .label(let id, let name) = mailbox.kind, name == path || name.hasPrefix(path + "/") {
                mailbox = Mailbox(accountId: mailbox.accountId, kind: .label(id: id, name: moved(name)))
            }
            show(FolderNode.parent(path) == FolderNode.parent(target)
                 ? "Renamed \(FolderNode.lastComponent(path)) to \(FolderNode.lastComponent(target))."
                 : "Moved \(FolderNode.lastComponent(path)) \(FolderNode.parent(target).isEmpty ? "to the top level" : "into \(FolderNode.lastComponent(FolderNode.parent(target)))").")
            let limit = config.sync.actionTimeout
            for l in affected {
                let newName = moved(l.name)
                _ = try await withTimeout(limit) { try await s.renameLabel(id: l.id, name: newName) }
            }
            // Rules that file into it follow, now that Gmail has the new name; with the old one they'd make
            // the old folder again.
            prefs.update { c in
                for i in c.rules.indices where c.rules[i].applies(to: account) {
                    guard let f = c.rules[i].then.folder, f == path || f.hasPrefix(path + "/") else { continue }
                    c.rules[i].then.folder = moved(f)
                }
            }
            await cache?.putLabels(account: account, labels[account] ?? [])
        } catch {
            labels[account] = oldLabels
            labelIndex[account] = nil
            swapNames(target, path)
            if mailbox.accountId == oldMailbox.accountId, mailbox.labelIds == oldMailbox.labelIds { mailbox = oldMailbox }
            show("Couldn't change \(FolderNode.lastComponent(path)): \(error.localizedDescription)", error: true)
            // Some renames may have gone through before the failure: find out what Gmail has.
            Task { await refreshLabels(account) }
        }
    }

    /// The folders deleting `path` would delete (it and every folder inside it), and the rules that file
    /// mail into any of them (deleting switches those off, or they'd make the folder again).
    func deletionImpact(_ path: String, in account: String) -> (folders: [String], rules: [String]) {
        let inside = userLabels(account).map(\.name).filter { $0 == path || $0.hasPrefix(path + "/") }.sorted()
        let rules = config.rules.filter { r in
            guard let f = r.then.folder?.nilIfBlank, r.enabled, r.account == nil || r.account == account else { return false }
            return f == path || f.hasPrefix(path + "/")
        }.map(\.displayName)
        return (inside, rules)
    }

    /// Deletes a folder and the folders inside it in Gmail. The mail in them isn't deleted: it stays in
    /// Archive (and any other folder it's in). Shown at once; put back if Gmail says no.
    func deleteFolder(_ path: String, in account: String) async {
        guard let s = services[account] else { return }
        let affected = userLabels(account).filter { $0.name == path || $0.name.hasPrefix(path + "/") }
            .sorted { $0.name.count > $1.name.count } // innermost first
        guard !affected.isEmpty else { return }
        let ids = Set(affected.map(\.id))
        let oldLabels = labels[account], oldConfig = config, oldMailbox = mailbox
        let under: (String) -> Bool = { $0 == path || $0.hasPrefix(path + "/") }

        labels[account]?.removeAll { ids.contains($0.id) }
        labelIndex[account] = nil
        if case .label(let id, _) = mailbox.kind, ids.contains(id) { select(.system(.inbox, account)) }
        prefs.update { c in
            c.sidebar.hiddenFolders.removeAll(where: under)
            c.sidebar.folderOrder.removeAll(where: under)
            c.sidebar.closedFolders.removeAll(where: under)
            c.sidebar.favorites.removeAll { f in
                (f.account == account || f.account == nil) && f.folder.map(under) == true
            }
            for i in c.rules.indices {
                guard let f = c.rules[i].then.folder?.nilIfBlank, c.rules[i].account == nil || c.rules[i].account == account,
                      under(f) else { continue }
                c.rules[i].enabled = false
            }
        }
        let without = config
        let n = affected.count
        show(n == 1 ? "Deleted the folder \(FolderNode.lastComponent(path)). Its mail is still in Archive." : "Deleted \(FolderNode.lastComponent(path)) and the \(n - 1) folder\(n == 2 ? "" : "s") inside it. Their mail is still in Archive.")
        do {
            let limit = config.sync.actionTimeout
            for l in affected {
                let id = l.id
                try await withTimeout(limit) { try await s.deleteLabel(id: id) }
            }
            await cache?.putLabels(account: account, labels[account] ?? [])
        } catch {
            labels[account] = oldLabels
            labelIndex[account] = nil
            // Back as they were, except what you've changed since.
            prefs.update { c in
                func back<T: Equatable>(_ kp: WritableKeyPath<Config, T>) {
                    if c[keyPath: kp] == without[keyPath: kp] { c[keyPath: kp] = oldConfig[keyPath: kp] }
                }
                back(\.sidebar.hiddenFolders); back(\.sidebar.folderOrder); back(\.sidebar.closedFolders)
                back(\.sidebar.favorites); back(\.rules)
            }
            if mailbox == .system(.inbox, account), mailbox != oldMailbox { select(oldMailbox) }
            show("Couldn't delete \(FolderNode.lastComponent(path)): \(error.localizedDescription)", error: true)
            Task { await refreshLabels(account) } // some may be gone already
        }
    }

    /// What a row is called: an email, or a conversation when emails are grouped.
    var rowNoun: String { config.reading.conversations ? "conversation" : "email" }
    /// "1 email", "3 emails" (or conversations).
    func count(_ n: Int) -> String { "\(n) \(rowNoun)\(n == 1 ? "" : "s")" }

    /// What the sidebar and list call a box, after your own names (`sidebar.names`).
    func title(_ box: Mailbox) -> String {
        if case .system(let b) = box.kind, let n = config.sidebar.names[b.rawValue] { return n }
        return box.title
    }

    /// Unread mail everywhere except Spam and Trash, all accounts: the Dock badge and menu bar icon.
    /// An account not counted yet stands in with its inbox's unread count.
    var badgeCount: Int {
        accounts.reduce(0) { $0 + (unreadTotals[$1.id] ?? label(Gmail.inbox, in: $1.id)?.threadsUnread ?? 0) }
    }

    private func updateBadge() {
        let n = badgeCount
        let badge = config.notifications.dockBadge && n > 0 ? (n >= Self.unreadCap ? "\(Self.unreadCap)+" : String(n)) : nil
        if NSApp.dockTile.badgeLabel != badge { NSApp.dockTile.badgeLabel = badge }
        countUnreadSoon()
    }

    /// Counting stops here (four pages of ids); the badge then shows "2000+".
    nonisolated static let unreadCap = 2000

    /// Gmail keeps unread counts per folder but not one for "everywhere but Spam and Trash" (an email can
    /// sit in several folders, or none), so post counts it: ids only, at most a few small requests, run a
    /// moment after mail changes so a burst of changes counts once.
    private func countUnreadSoon() {
        unreadCountTask?.cancel()
        unreadCountTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, !Task.isCancelled else { return }
            var changed = false
            for a in self.accounts {
                guard let s = self.services[a.id], let n = try? await MailSync.unreadCount(s, cap: Self.unreadCap) else { continue }
                guard !Task.isCancelled else { return }
                if self.unreadTotals[a.id] != n { self.unreadTotals[a.id] = n; changed = true }
                await self.cache?.setMeta("unread:\(a.id)", String(n))
            }
            if changed {
                let n = self.badgeCount
                let badge = self.config.notifications.dockBadge && n > 0 ? (n >= Self.unreadCap ? "\(Self.unreadCap)+" : String(n)) : nil
                if NSApp.dockTile.badgeLabel != badge { NSApp.dockTile.badgeLabel = badge }
            }
        }
    }


    // MARK: the list

    func select(_ box: Mailbox) {
        mailbox = box
        activeSearch = nil
        searchText = ""
        selection = []
        closeDetail()
        Task { await reload() }
    }

    func search(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        activeSearch = q.isEmpty ? nil : q
        selection = []
        closeDetail()
        Task { await reload() }
    }

    func clearSearch() {
        guard activeSearch != nil else { return }
        searchText = ""
        search("")
    }

    var listTitle: String {
        if let q = activeSearch { return "“\(q)”" }
        return title(mailbox)
    }

    var listSubtitle: String {
        if activeSearch != nil { return mailbox.accountId ?? (multipleAccounts ? "all accounts" : accounts.first?.email ?? "") }
        if let a = mailbox.accountId { return a }
        return multipleAccounts ? "all accounts" : (accounts.first?.email ?? "")
    }

    private var scopeAccounts: [String] {
        if let a = mailbox.accountId { return services[a] == nil ? [] : [a] }
        return accounts.map(\.id).filter { services[$0] != nil }
    }

    /// Shows the box's cached first page at once (if there is one), then asks Gmail for the list. Only
    /// threads whose historyId moved since they were cached are fetched again: an unchanged inbox costs
    /// one small request per account.
    func reload(silent: Bool = false) async {
        listGeneration += 1
        let gen = listGeneration, asked = Date()
        let accts = scopeAccounts
        /// Whether the list on screen is this box's, so an account that fails can keep its rows.
        var showing = silent
        if !silent {
            listError = nil
            loading = true
            if activeSearch == nil, let cache {
                var cached: [ThreadSummary] = []
                var ends: [String: Date] = [:]
                let key = listCacheKey
                for a in accts {
                    let page = await cache.cachedPage(account: a, key: key) ?? []
                    cached += page
                    if page.count >= config.sync.pageSize { ends[a] = page.map(\.date).min() } // there's likely more
                }
                if gen == listGeneration, !cached.isEmpty {
                    pageTokens = [:]; pageEnds = ends; setThreads(cached)
                    showing = true
                }
            }
        }
        // A quiet refresh goes as far down as the list already does (plus some for new mail), so mail
        // arriving while you're scrolled down doesn't send you back to the first page.
        let loaded = silent ? Dictionary(grouping: threads + waiting, by: \.key.accountId).mapValues(\.count) : [:]
        var merged: [ThreadSummary] = []
        var tokens: [String: String] = [:]
        var ends: [String: Date] = [:]
        var errors: [String] = []
        var wentOffline = false
        await withTaskGroup(of: (String, Result<([ThreadSummary], String?), Error>).self) { g in
            for a in accts {
                let deep = (loaded[a] ?? 0) > config.sync.pageSize ? loaded[a]! + 20 : nil
                g.addTask { (a, await self.fetchPage(account: a, token: nil, atLeast: deep)) }
            }
            for await (a, r) in g {
                switch r {
                case .success(let (rows, token)):
                    merged += rows
                    if let token { tokens[a] = token; ends[a] = rows.map(\.date).min() ?? Date() }
                case .failure(let e):
                    if showing {
                        merged += (threads + waiting).filter { $0.key.accountId == a }
                        if let t = pageTokens[a] { tokens[a] = t; ends[a] = pageEnds[a] }
                    }
                    if GmailError.isOffline(e) { wentOffline = true; continue }
                    if GmailError.isSignInEnded(e) { accountFailed(a, e) }
                    if GmailError.isCancelled(e) { continue }
                    errors.append(multipleAccounts ? "\(a): \(e.localizedDescription)" : e.localizedDescription)
                }
            }
        }
        guard gen == listGeneration else { return }
        merged = updated(merged, since: asked)
        behind = wentOffline || !errors.isEmpty
        loading = false
        offline = wentOffline
        if wentOffline && !silent && tokens.isEmpty && !merged.isEmpty {
            // Keep showing the cached list rather than an empty one, and all of it: no more is coming.
            pageEnds = [:]
            setThreads(merged)
            return
        }
        pageTokens = tokens
        pageEnds = ends
        loadMoreError = nil
        listStamp += 1
        setThreads(merged)
        listError = errors.isEmpty ? nil : errors.joined(separator: "\n")
        selection = selection.filter { k in threadIndex[k] != nil }
        if let d = detail, threadIndex[d.key] != nil {
            await revalidateDetail()
        }
        schedulePrefetch()
    }

    var hasMore: Bool { !pageTokens.isEmpty }

    /// Loads older mail until there's a good screenful more to show. Only the accounts holding the list
    /// back are asked, so every one of them reaches the same date before anything older appears.
    func loadMore() {
        guard !loadingMore, hasMore else { return }
        loadingMore = true
        loadMoreError = nil
        Task {
            defer { loadingMore = false }
            let gen = listGeneration
            let goal = threads.count + 40
            while hasMore, threads.count < goal {
                let next = MailSync.behind(pageEnds).compactMap { a in pageTokens[a].map { (a, $0) } }
                var more: [ThreadSummary] = []
                var tokens = pageTokens, ends = pageEnds
                var failure: Error?
                await withTaskGroup(of: (String, Result<([ThreadSummary], String?), Error>).self) { g in
                    for (a, t) in next { g.addTask { (a, await self.fetchPage(account: a, token: t)) } }
                    for await (a, r) in g {
                        switch r {
                        case .success(let (rows, token)):
                            more += rows
                            tokens[a] = token
                            ends[a] = token == nil ? nil : rows.map(\.date).min() ?? ends[a]
                        case .failure(let e): failure = e // its place is kept, to try again
                        }
                    }
                }
                guard gen == listGeneration else { return }
                pageTokens = tokens
                pageEnds = ends
                let have = Set((threads + waiting).map(\.key))
                setThreads(threads + waiting + more.filter { !have.contains($0.key) })
                if let failure { loadMoreError = failure.localizedDescription; return }
            }
        }
    }

    /// One page for one account: the list (ids and history ids), then metadata only for threads that
    /// aren't cached at that history id. `atLeast` asks for that many rows, over as few requests as it takes.
    private func fetchPage(account: String, token: String?, atLeast: Int? = nil) async -> Result<([ThreadSummary], String?), Error> {
        guard let s = services[account] else { return .success(([], nil)) }
        let cache = self.cache
        let box = mailbox
        var labelIds = box.labelIds
        var query = box.query
        if let q = activeSearch {
            // Search looks through everything in this box's account(s), like Gmail's search box.
            labelIds = []
            query = q
        }
        // Read mail stays in the list until the next refresh (opening an email doesn't make it vanish).
        if unreadOnly { query = [query, "is:unread"].compactMap { $0 }.joined(separator: " ") }
        let listKey = token == nil && activeSearch == nil ? listCacheKey : nil
        do {
            let size = config.sync.pageSize
            var rows: [ThreadSummary] = []
            var next = token
            var pages = 0
            repeat {
                let page = try await MailSync.page(s, cache: cache, account: account, labelIds: labelIds, query: query, pageToken: next,
                                                   pageSize: min(500, max(size, (atLeast ?? 0) - rows.count)), concurrency: config.sync.concurrency,
                                                   listKey: rows.isEmpty ? listKey : nil, keep: size)
                for r in page.fetched { remember(r.senders + r.recipients) }
                rows += page.rows
                next = page.nextPageToken
                pages += 1
                // A page can come out empty (its mail was deleted meanwhile); look a little further then.
                if page.rows.isEmpty, !rows.isEmpty || pages >= 5 { break }
            } while next != nil && (rows.isEmpty || rows.count < (atLeast ?? 0))
            return .success((rows, next))
        } catch {
            return .failure(error)
        }
    }

    /// Sets the list, and the index and day groups that go with it, once (not on every render). Rows older
    /// than an account that isn't loaded that far yet are held in `waiting`.
    private func setThreads(_ list: [ThreadSummary]) {
        (threads, waiting) = MailSync.merge(list, ends: pageEnds)
        reindex()
    }

    private func reindex() {
        var idx: [ThreadKey: Int] = [:]
        idx.reserveCapacity(threads.count)
        for (i, t) in threads.enumerated() { idx[t.key] = i }
        threadIndex = idx
        var groups: [(String, [ThreadSummary])] = []
        let now = Date()
        for t in threads {
            let g = Format.group(t.date, now: now)
            if groups.last?.0 == g { groups[groups.count - 1].1.append(t) } else { groups.append((g, [t])) }
        }
        groupedThreads = groups
    }

    @ObservationIgnored private var threadIndex: [ThreadKey: Int] = [:]

    /// Rows grouped under Today, Yesterday, This week, then by month.
    private(set) var groupedThreads: [(String, [ThreadSummary])] = []

    private func remember(_ addrs: [MailAddress]) {
        let mine = Set(accounts.map(\.id))
        for a in addrs where !mine.contains(a.id) && a.isValid {
            if knownAddresses[a.id]?.name == nil { knownAddresses[a.id] = a }
        }
    }

    // MARK: selection

    func click(_ key: ThreadKey, command: Bool, shift: Bool) {
        if command {
            if selection.contains(key) { selection.remove(key) } else { selection.insert(key) }
            anchor = key
            cursor = key
        } else if shift, let r = range(to: key) {
            selection = r
            cursor = key
        } else {
            selection = [key]
            anchor = key
            cursor = key
        }
        selectionChanged()
    }

    /// Everything from the anchor to `key`.
    private func range(to key: ThreadKey) -> Set<ThreadKey>? {
        guard let i = anchor.flatMap({ threadIndex[$0] }), let j = threadIndex[key] else { return nil }
        return Set(threads[min(i, j)...max(i, j)].map(\.key))
    }

    func moveSelection(_ delta: Int, extend: Bool = false) {
        guard !threads.isEmpty else { return }
        let current = (cursor ?? anchor).flatMap { threadIndex[$0] }
        let next = current.map { max(0, min(threads.count - 1, $0 + delta)) } ?? (delta > 0 ? 0 : threads.count - 1)
        let key = threads[next].key
        if extend, let r = range(to: key) { selection = r } else { selection = [key]; anchor = key }
        cursor = key
        selectionChanged()
    }

    func selectAll() {
        selection = Set(threads.map(\.key))
        selectionChanged()
    }

    private func selectionChanged() {
        if selection.count == 1, let k = selection.first {
            open(k)
        } else {
            closeDetail() // none, or several: the pane shows what you can do with them
        }
    }

    /// The conversations an action applies to: the selection, or the open thread.
    var targetKeys: [ThreadKey] {
        if !selection.isEmpty { return threads.map(\.key).filter(selection.contains) + selection.filter { threadIndex[$0] == nil } }
        if let d = detail { return [d.key] }
        return []
    }

    var targets: [ThreadSummary] { threads.filter { selection.contains($0.key) } }

    // MARK: reading

    /// Opens a conversation. Cached messages show at once; then a `format=minimal` request (ids and
    /// labels only) checks what's current, and only messages post hasn't seen are downloaded.
    func open(_ key: ThreadKey) {
        if detail?.key == key {
            // Back to the one that's still showing: whatever else was on its way isn't wanted now.
            if opening != key { detailTask?.cancel(); detailLoading = false }
            opening = key
            detailError = nil
            return
        }
        detailTask?.cancel()
        opening = key
        detailError = nil
        guard let s = services[key.accountId] else {
            detail = nil
            detailLoading = false
            detailError = accountErrors[key.accountId] ?? "\(key.accountId) isn't signed in."
            return
        }
        detailLoading = true
        detailTask = Task {
            let cached = await cache?.messages(account: key.accountId, thread: key.threadId) ?? []
            guard !Task.isCancelled else { return }
            if !cached.isEmpty { show(thread: key, cached, fresh: false) }
            do {
                let msgs = cached.isEmpty
                    ? try await fetchWhole(key, s)
                    : try await validate(key, cached: cached, s)
                guard !Task.isCancelled else { return }
                show(thread: key, msgs, fresh: true)
                offline = false
                if config.reading.markReadOnOpen, msgs.contains(where: { ($0.labelIds ?? []).contains(Gmail.unread) }) {
                    await apply(.markRead, to: [key], quiet: true)
                }
                prefetchNext(after: key)
            } catch {
                guard !Task.isCancelled else { return }
                detailLoading = false
                if GmailError.isOffline(error) {
                    offline = true
                    if cached.isEmpty { detailError = error.localizedDescription }
                } else if detail?.key != key {
                    detailError = error.localizedDescription
                }
            }
        }
    }

    /// Empties the reading pane, and stops what was being loaded for it.
    private func closeDetail() {
        detailTask?.cancel()
        opening = nil
        detail = nil
        detailLoading = false
        detailError = nil
    }

    private func fetchWhole(_ key: ThreadKey, _ s: MailService) async throws -> [GmailMessage] {
        try await MailSync.wholeThread(s, cache: cache, account: key.accountId, id: key.threadId)
    }

    private func validate(_ key: ThreadKey, cached: [GmailMessage], _ s: MailService) async throws -> [GmailMessage] {
        try await MailSync.validate(s, cache: cache, account: key.accountId, id: key.threadId, cached: cached,
                                    concurrency: config.sync.concurrency)
    }

    /// Puts messages in the reading pane, keeping what's expanded when it's the same thread.
    private func show(thread key: ThreadKey, _ raw: [GmailMessage], fresh: Bool) {
        if var d = detail, d.key == key {
            // Same thread: skip parsing entirely when nothing (ids or labels) changed.
            let oldIds = d.messages.map(\.id)
            let sameIds = raw.map(\.id) == oldIds
            if sameIds, zip(raw, d.messages).allSatisfy({ Set($0.labelIds ?? []) == $1.labelIds }) {
                if fresh { detailLoading = false }
                return
            }
            let msgs = sameIds
                ? zip(raw, d.messages).map { r, old in var m = old; m.labelIds = Set(r.labelIds ?? []); return m }
                : raw.map { MessageParser.parse($0, accountId: key.accountId) }
            let known = Set(oldIds)
            d.messages = msgs
            d.labelIds = Set(msgs.flatMap(\.labelIds))
            for m in msgs where !known.contains(m.id) { d.expanded.insert(m.id) }
            detail = d
            if fresh { detailLoading = false }
            loadInlineImages(key: key, messages: msgs.filter { !known.contains($0.id) })
            return
        }
        let msgs = raw.map { MessageParser.parse($0, accountId: key.accountId) }
        var expanded = Set(msgs.filter { $0.isUnread || $0.isDraft }.map(\.id))
        // Opening every message costs a web view each, so long threads open only their latest 12.
        if prefs.expandThreads { expanded.formUnion(msgs.suffix(12).map(\.id)) }
        if let last = msgs.last(where: { !$0.isDraft }) ?? msgs.last { expanded.insert(last.id) }
        for m in msgs { remember([m.from] + m.to + m.cc) }
        var inline: [String: [String: String]] = [:]
        for m in msgs { if let map = inlineMaps[m.id] { inline[m.id] = map } }
        detail = ThreadDetail(key: key, subject: msgs.first?.subject ?? "(no subject)", messages: msgs,
                              labelIds: Set(msgs.flatMap(\.labelIds)), expanded: expanded, inline: inline)
        detailLoading = !fresh
        loadInlineImages(key: key, messages: msgs)
    }

    /// After the list reloads: bring the open thread up to date (cheaply, via `validate`).
    private func revalidateDetail() async {
        guard let d = detail, let s = services[d.key.accountId] else { return }
        let cached = await cache?.messages(account: d.key.accountId, thread: d.key.threadId) ?? []
        let msgs: [GmailMessage]?
        if cached.isEmpty { msgs = try? await fetchWhole(d.key, s) }
        else { msgs = try? await validate(d.key, cached: cached, s) }
        guard let msgs, detail?.key == d.key else { return }
        show(thread: d.key, msgs, fresh: true)
    }

    // MARK: prefetch

    /// After a list loads: download the top unread conversations ahead of time, so opening them is instant.
    private func schedulePrefetch() {
        guard let cache, config.cache.prefetch > 0 else { return }
        let picks = Array(threads.filter(\.isUnread).prefix(config.cache.prefetch))
        prefetchTask?.cancel()
        prefetchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000) // let the list paint first
            for t in picks {
                guard !Task.isCancelled, let self else { return }
                await self.prefetch(t, cache: cache)
            }
        }
    }

    /// The conversation below the one you opened, which is likely the next one you'll read.
    private func prefetchNext(after key: ThreadKey) {
        guard let cache, let i = threadIndex[key] else { return }
        // The ones just below and above: the next you're likely to read either way.
        let near = [i + 1, i - 1, i + 2].filter { $0 >= 0 && $0 < threads.count }.map { threads[$0] }
        Task { for t in near { await prefetch(t, cache: cache, prepare: true) } }
    }

    private func prefetch(_ t: ThreadSummary, cache: MailCache, prepare: Bool = false) async {
        guard let s = services[t.key.accountId] else { return }
        var raw = await cache.messages(account: t.key.accountId, thread: t.key.threadId)
        if raw.count < t.messageCount, let full = try? await s.thread(id: t.key.threadId, format: .full) {
            raw = full.messages ?? []
            await cache.putMessages(account: t.key.accountId, raw)
        }
        // Get the email fully ready to show: its embedded images, and the page post draws.
        guard prepare, let last = raw.last else { return }
        let account = t.key.accountId
        let m = await Task.detached(priority: .utility) { MessageParser.parse(last, accountId: account) }.value
        let inline = m.inlineParts.isEmpty ? [:] : await inlineMap(m)
        await MessageCard.prepare(m, model: self, inline: inline)
    }

    /// Images that travel inside the message (cid:) are part of it, not remote content, so they load right away.
    private func loadInlineImages(key: ThreadKey, messages: [MailMessage]) {
        for m in messages where !m.inlineParts.isEmpty && inlineMaps[m.id] == nil {
            Task {
                let map = await inlineMap(m)
                if detail?.key == key, detail?.inline[m.id] != map { detail?.inline[m.id] = map }
            }
        }
    }

    /// A message's embedded images as data: URIs, downloaded once: kept in memory while post runs and in
    /// the (encrypted) local cache across launches, so reopening an email never asks Gmail for them again.
    func inlineMap(_ m: MailMessage) async -> [String: String] {
        if let hit = inlineMaps[m.id] { return hit }
        let s = services[m.accountId]
        var map: [String: String] = [:]
        var missing = false
        for p in m.inlineParts {
            guard let cid = p.contentId else { continue }
            let part = "part:" + p.id // Gmail hands out a new attachment id every time
            var data = p.data
            if data == nil { data = await cache?.file(account: m.accountId, message: m.id, part: part) }
            if data == nil, let aid = p.attachmentId, let s {
                data = try? await s.attachment(messageId: m.id, id: aid)
                if let data, data.count < 8_000_000 { await cache?.putFile(account: m.accountId, message: m.id, part: part, data: data) }
            }
            if let data, data.count < 8_000_000 {
                map[cid] = "data:\(p.mimeType);base64,\(data.base64EncodedString())"
            } else if data == nil {
                missing = true
            }
        }
        if missing { return map } // offline, say: try again the next time it's opened
        if inlineMaps.count > 300 { inlineMaps.removeAll() }
        inlineMaps[m.id] = map
        return map
    }

    func toggleExpanded(_ id: String) {
        guard var d = detail else { return }
        if d.expanded.contains(id) { d.expanded.remove(id) } else { d.expanded.insert(id) }
        detail = d
    }

    func expandAll() {
        guard var d = detail else { return }
        let all = Set(d.messages.map(\.id))
        d.expanded = d.expanded == all ? Set([d.messages.last?.id].compactMap { $0 }) : all
        detail = d
    }

    func remoteAllowed(_ m: MailMessage) -> Bool {
        if allowedRemote.contains(m.id) { return true }
        // A trusted sender's images load on their own, but not when Gmail couldn't verify it was them.
        if m.auth.verdict == .fail { return false }
        return config.privacy.loadRemoteContent || prefs.isTrusted(m.from.email)
    }

    // MARK: actions

    func perform(_ action: ThreadAction) {
        let keys = targetKeys
        guard !keys.isEmpty else { return }
        Task { await apply(action, to: keys) }
    }

    func toggleStar() {
        let keys = targetKeys
        let starred = keys.allSatisfy { k in labelsOf(k).contains(Gmail.starred) }
        perform(starred ? .unstar : .star)
    }

    func toggleRead() {
        let keys = targetKeys
        let unread = keys.contains { k in labelsOf(k).contains(Gmail.unread) }
        perform(unread ? .markRead : .markUnread)
    }

    private func isKnown(_ key: ThreadKey) -> Bool { threadIndex[key] != nil || detail?.key == key }

    func labelsOf(_ key: ThreadKey) -> Set<String> {
        if let i = threadIndex[key] { return threads[i].labelIds }
        if let d = detail, d.key == key { return d.labelIds }
        return []
    }

    private func changes(_ a: ThreadAction) -> (add: [String], remove: [String], verb: String?) {
        switch a {
        case .archive: return ([], [Gmail.inbox], "Archived")
        case .spam: return ([Gmail.spam], [Gmail.inbox], "Marked as spam")
        case .notSpam: return ([Gmail.inbox], [Gmail.spam], "Moved to Inbox")
        case .markRead: return ([], [Gmail.unread], nil)
        case .markUnread: return ([Gmail.unread], [], nil)
        case .star: return ([Gmail.starred], [], nil)
        case .unstar: return ([], [Gmail.starred], nil)
        case .moveToInbox: return ([Gmail.inbox], [], "Moved to Inbox")
        case .addLabel(let l): return ([l], [], "Labeled")
        case .removeLabel(let l): return ([], [l], "Removed the label from")
        case .moveToLabel(let l):
            // Folders: moving out of the folder you're looking at takes it out of that folder too.
            var remove = [Gmail.inbox]
            if case .label(let here, _) = mailbox.kind, here != l { remove.append(here) }
            return ([l], remove, "Moved")
        case .trash: return ([Gmail.trash], [Gmail.inbox], "Moved to Trash")
        case .restore: return ([Gmail.inbox], [Gmail.trash], "Restored")
        }
    }

    func apply(_ action: ThreadAction, to keys: [ThreadKey], quiet: Bool = false, isUndo: Bool = false) async {
        let (add, remove, verb) = changes(action)
        // Only for those whose labels are known: "none" would have undo take every folder off the rest.
        let before = Dictionary(keys.filter(isKnown).map { ($0, labelsOf($0)) }, uniquingKeysWith: { a, _ in a })
        let change = Change(keys: Set(keys), add: add, remove: remove)
        changes.append(change)

        // Optimistic: change the rows and the open thread now, then tell Gmail.
        let firstIndex = keys.compactMap { threadIndex[$0] }.min()
        var removedOpen = false
        for k in keys {
            guard let i = threadIndex[k] else { continue }
            threads[i].labelIds.formUnion(add)
            threads[i].labelIds.subtract(remove)
        }
        // Labels Gmail will recount: the ones changed, and for read/unread every label the threads carry.
        var touched = Set(add + remove)
        if touched.contains(Gmail.unread) || touched.contains(Gmail.trash) || touched.contains(Gmail.spam) {
            for k in keys { touched.formUnion(before[k] ?? []) }
        }
        let changedRows = keys.compactMap { threadIndex[$0].map { threads[$0] } }
        if var d = detail, keys.contains(d.key) {
            d.labelIds.formUnion(add)
            d.labelIds.subtract(remove)
            if remove.contains(Gmail.unread) { for i in d.messages.indices { d.messages[i].labelIds.remove(Gmail.unread) } }
            detail = d
        }
        // Reading an email doesn't take it out of the Unread box until the list is next refreshed. (It
        // would open the next one, which would be read too, and so on down to the last.)
        let onlyRead = add + remove == [Gmail.unread]
        if activeSearch == nil, !onlyRead {
            let leaving = Set(threads.filter { keys.contains($0.key) && !mailbox.contains($0.labelIds) }.map(\.key))
            if !leaving.isEmpty {
                removedOpen = detail.map { leaving.contains($0.key) } ?? false
                threads.removeAll { leaving.contains($0.key) }
                selection.subtract(leaving)
            }
        }
        reindex()
        cacheOptimistic(changedRows)
        // Like Gmail: when the open conversation leaves the list, open the next one.
        if removedOpen, selection.isEmpty, let i = firstIndex {
            if threads.isEmpty { closeDetail() }
            else {
                let k = threads[min(i, threads.count - 1)].key
                selection = [k]
                anchor = k
                cursor = k
                detail = nil
                open(k)
            }
        } else if removedOpen {
            closeDetail()
        }

        // Say it's done now; the list already shows it. If Gmail says no, the message is replaced.
        if let verb, !quiet, !isUndo {
            let n = keys.count
            let what = count(n)
            show("\(verb) \(what).", undo: { [weak self] in
                guard let self else { return }
                Task { await self.undo(change, before: before) }
            })
        }

        // Tell Gmail, a few at a time (one request per conversation; Gmail has no batch modify for threads),
        // each with a time limit.
        let services = self.services
        let limit = config.sync.actionTimeout
        let results = await boundedMap(keys, limit: config.sync.concurrency) { k -> (ThreadKey, Error?) in
            guard let s = services[k.accountId] else { return (k, GmailError.http(401, "")) }
            do {
                try await withTimeout(limit) {
                    switch action {
                    case .trash: try await s.trashThread(id: k.threadId)
                    case .restore: try await s.untrashThread(id: k.threadId)
                    default: try await s.modifyThread(id: k.threadId, add: add, remove: remove)
                    }
                }
                return (k, nil)
            } catch { return (k, error) }
        }
        let failures = results.filter { $0.1 != nil }
        change.finish(without: Set(failures.map(\.0)))
        changes.removeAll { $0.ended.map { Date().timeIntervalSince($0) > 120 } ?? false }
        if let first = failures.first?.1 {
            // Put just the ones Gmail didn't take back where they were.
            revert(Set(failures.map(\.0)), rows: changedRows, before: before)
            let n = failures.count
            show(n == keys.count && n == 1 ? first.localizedDescription
                 : "\(n) of \(keys.count) didn't go through and were put back. \(first.localizedDescription)", error: true)
        }
        for a in Set(keys.map(\.accountId)) { scheduleLabelRefresh(a, touched) }
    }

    /// Undoes an optimistic change in the list and the open thread: labels as they were, and rows that
    /// left the list back in it.
    private func revert(_ keys: Set<ThreadKey>, rows: [ThreadSummary], before: [ThreadKey: Set<String>]) {
        var restored: [ThreadSummary] = []
        for var r in rows where keys.contains(r.key) {
            guard let old = before[r.key] else { continue }
            r.labelIds = old
            restored.append(r)
            if let i = threadIndex[r.key] { threads[i].labelIds = old }
            else if activeSearch != nil || mailbox.contains(old) { threads.append(r) }
        }
        if var d = detail, keys.contains(d.key), let old = before[d.key] { d.labelIds = old; detail = d }
        threads.sort { $0.date > $1.date }
        reindex()
        cacheOptimistic(restored)
    }

    /// Writes optimistic label changes into the cache too, with no history id so the next list fetches them.
    /// Otherwise the next launch would briefly show an archived thread back in the inbox.
    private func cacheOptimistic(_ rows: [ThreadSummary]) {
        guard let cache, !rows.isEmpty else { return }
        let listKey = listCacheKey, search = activeSearch
        let byAccount = Dictionary(grouping: rows, by: \.key.accountId)
        let current = Dictionary(grouping: threads + waiting, by: \.key.accountId)
        Task {
            for (a, rs) in byAccount {
                await cache.putSummaries(account: a, rs.map { ($0, nil) })
                if search == nil {
                    await cache.putList(account: a, key: listKey,
                                        ids: (current[a] ?? []).prefix(config.sync.pageSize).map(\.key.threadId))
                }
            }
        }
    }

    /// Put each conversation's labels back the way they were.
    private func undo(_ change: Change, before: [ThreadKey: Set<String>]) async {
        toast = nil
        // Gmail may not have made the change yet; undoing nothing would leave it to go through afterwards.
        while change.ended == nil { try? await Task.sleep(nanoseconds: 30_000_000) }
        for k in change.keys where before[k] == nil {
            do { try await services[k.accountId]?.modifyThread(id: k.threadId, add: change.remove, remove: change.add) }
            catch { showError(error) }
        }
        let ignore: Set<String> = [Gmail.draft, Gmail.sent]
        for (k, old) in before {
            guard let s = services[k.accountId] else { showError(GmailError.http(401, "")); continue }
            do {
                func current() async throws -> Set<String> {
                    Set((try await s.thread(id: k.threadId, format: .minimal).messages ?? []).flatMap { $0.labelIds ?? [] })
                }
                var cur = try await current()
                if cur.contains(Gmail.trash) && !old.contains(Gmail.trash) {
                    try await s.untrashThread(id: k.threadId)
                    cur = try await current()
                }
                let add = old.subtracting(cur).subtracting(ignore)
                let remove = cur.subtracting(old).subtracting(ignore)
                if !add.isEmpty || !remove.isEmpty {
                    try await s.modifyThread(id: k.threadId, add: Array(add), remove: Array(remove))
                }
            } catch { showError(error) }
        }
        await reload(silent: true)
        let touched = Set(before.values.flatMap { $0 }).union([Gmail.inbox, Gmail.unread, Gmail.trash, Gmail.spam, Gmail.starred])
        for a in Set(change.keys.map(\.accountId)) { scheduleLabelRefresh(a, touched) }
    }

    /// Something done to mail, from the click until Gmail has it and a while after: a list asked for before
    /// then doesn't know about it.
    @MainActor private final class Change {
        private(set) var keys: Set<ThreadKey>
        let add: [String], remove: [String]
        private(set) var ended: Date?
        init(keys: Set<ThreadKey>, add: [String], remove: [String]) { self.keys = keys; self.add = add; self.remove = remove }
        func finish(without failed: Set<ThreadKey>) { keys.subtract(failed); ended = Date() }
    }
    @ObservationIgnored private var changes: [Change] = []

    /// A list from Gmail with what was done to its mail since it was asked for.
    private func updated(_ rows: [ThreadSummary], since: Date) -> [ThreadSummary] {
        let recent = changes.filter { $0.ended.map { $0 >= since } ?? true }
        guard !recent.isEmpty else { return rows }
        return rows.compactMap { row in
            var row = row
            var moved = false
            for c in recent where c.keys.contains(row.key) {
                row.labelIds.formUnion(c.add)
                row.labelIds.subtract(c.remove)
                if c.add + c.remove != [Gmail.unread] { moved = true }
            }
            return moved && activeSearch == nil && !mailbox.contains(row.labelIds) ? nil : row
        }
    }

    func undoLast() {
        toast?.undo?()
    }

    // MARK: checking for mail

    private func baselineHistory(_ id: String) async {
        guard historyIds[id] == nil, let s = services[id] else { return }
        if let p = try? await s.profile() { setHistory(id, p.historyId) }
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                let secs = self?.config.sync.pollSeconds ?? 60
                try? await Task.sleep(nanoseconds: UInt64(secs) * 1_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.checkForMail()
            }
        }
    }

    /// One history request per account. Only labels the changes touched are recounted, and the list
    /// reloads only if this box's accounts changed (and then fetches only the changed threads).
    func checkForMail(manual: Bool = false) async {
        if let t = checking {
            await t.value
            if !manual { return }
        }
        // A task of its own, so it finishes whatever happens to the one that asked.
        let t = Task { await check(manual: manual) }
        checking = t
        await t.value
        if checking == t { checking = nil }
    }
    @ObservationIgnored private var checking: Task<Void, Never>?

    private func check(manual: Bool) async {
        var changed: Set<String> = []
        var fresh: [(String, String)] = []
        for a in accounts.map(\.id) {
            guard let s = services[a] else { continue }
            guard let since = historyIds[a] else { await baselineHistory(a); continue }
            do {
                let d = try await s.history(since: since)
                // Remembered once what changed is dealt with, or quitting in between would skip it.
                defer { if services[a] != nil { setHistory(a, d.historyId) } }
                offline = false
                accountErrors[a] = nil
                guard d.changed || manual else { continue }
                changed.insert(a)
                fresh += d.newInboxMessageIds.map { (a, $0) }
                if let cache, !d.deletedMessages.isEmpty { await cache.removeMessages(account: a, ids: d.deletedMessages) }
                if d.reset || manual { await refreshLabels(a) }
                else if !d.touchedLabels.isEmpty { await refreshLabels(a, only: d.touchedLabels) }
                warm(a, touched: d.reset || manual ? nil : d.touchedLabels)
            } catch {
                if GmailError.isOffline(error) { offline = true }
                else { accountFailed(a, error) }
            }
        }
        let due = changed.union(accounts.map(\.id).filter(loader.wantsRetry))
        if !due.isEmpty, !offline { loadAhead(due) }
        guard !changed.isEmpty || behind else { return }
        if manual || behind || mailbox.accountId == nil || changed.contains(mailbox.accountId ?? "") {
            await reload(silent: true)
        }
        if config.notifications.enabled, !fresh.isEmpty {
            for (a, mid) in fresh.prefix(5) {
                guard let s = services[a], let m = try? await s.message(id: mid, full: false) else { continue }
                let parsed = MessageParser.parse(m, accountId: a)
                Notifier.post(key: ThreadKey(accountId: a, threadId: m.threadId), from: parsed.from, subject: parsed.subject,
                              snippet: parsed.snippet, account: multipleAccounts ? a : nil, detail: config.notifications.detail)
            }
        }
        refreshCacheStats()
    }

    // MARK: keeping other boxes current

    @ObservationIgnored private var warmTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var warmPending: [String: Set<Mailbox>] = [:]

    /// Brings the cached first page of the boxes a change touched up to date in the background, so
    /// switching to one (say Archive, after archiving on your phone) shows current mail at once instead
    /// of last time's list and then a jump. Costs one list request per box, plus metadata only for
    /// threads that changed. `touched` nil means anything may have changed (a reset, or ⌘R).
    /// At launch, boxes that were never cached are filled too.
    private func warm(_ a: String, touched: Set<String>?, launch: Bool = false) {
        guard let cache, services[a] != nil else { return }
        let userLabels = (labels[a] ?? []).filter { $0.type == "user" }
        let boxes: [Mailbox] = SystemBox.primary.map { .system($0, a) } + userLabels.map { Mailbox(accountId: a, kind: .label(id: $0.id, name: $0.name)) }
        let affected = boxes.filter { b in
            guard let t = touched else { return b.query != nil || b.systemBox != nil }
            if t.isEmpty { return false }
            // Archive is a search over everything outside the inbox: any change can move it.
            if b.query != nil { return true }
            return !Set(b.labelIds).isDisjoint(with: t)
        }
        Task { [weak self] in
            guard let self else { return }
            var picks = Set(affected)
            if launch {
                for b in boxes where b.systemBox != nil {
                    if await cache.cachedPage(account: a, key: b.cacheKey) == nil { picks.insert(b) }
                }
            }
            // The box on screen was just reloaded with the list.
            if self.mailbox.accountId == nil || self.mailbox.accountId == a {
                let onScreen = self.listCacheKey; picks = picks.filter { $0.cacheKey != onScreen }
            }
            guard !picks.isEmpty else { return }
            warmPending[a, default: []].formUnion(picks)
            if warmTasks[a] == nil { warmTasks[a] = Task { await self.drainWarm(a, cache: cache) } }
        }
    }

    private func drainWarm(_ a: String, cache: MailCache) async {
        defer { warmTasks[a] = nil }
        while let b = warmPending[a]?.popFirst() {
            guard let s = services[a] else { warmPending[a] = nil; return }
            guard let page = try? await MailSync.page(s, cache: cache, account: a, labelIds: b.labelIds, query: b.query,
                                                     pageToken: nil, pageSize: config.sync.pageSize,
                                                     concurrency: max(1, config.sync.concurrency / 2), listKey: b.cacheKey)
            else { continue }
            for r in page.fetched { remember(r.senders + r.recipients) }
        }
    }

    func openFromNotification(_ key: ThreadKey) {
        NSApp.activate(ignoringOtherApps: true)
        if mailbox != .unifiedInbox && mailbox != .system(.inbox, key.accountId) { select(.unifiedInbox) }
        selection = [key]
        anchor = key
        cursor = key
        open(key)
    }

    // MARK: attachments and files

    func data(for a: MailAttachment, accountId: String) async throws -> Data {
        if let d = a.data { return d }
        guard let s = services[accountId], let id = a.attachmentId else { throw GmailError.badResponse }
        // Attachment ids change between fetches; the part id is what's stable within a message.
        if let d = await cache?.file(account: accountId, message: a.messageId, part: a.id) { return d }
        let d = try await s.attachment(messageId: a.messageId, id: id)
        await cache?.putFile(account: accountId, message: a.messageId, part: a.id, data: d)
        return d
    }

    /// Writes an attachment to post's own temporary folder (emptied when post quits) for Quick Look.
    func temporaryFile(for a: MailAttachment, accountId: String) async throws -> URL {
        let data = try await data(for: a, accountId: accountId)
        let dir = tempDir.appendingPathComponent(a.messageId + "-" + a.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(a.filename.replacingOccurrences(of: "/", with: "-"))
        try data.write(to: url, options: .completeFileProtection)
        Quarantine.mark(url)
        return url
    }

    /// Previews a copy of post left behind when it crashed.
    private func clearOldTempFiles() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? [] where name.hasPrefix(Self.tempPrefix) {
            guard let pid = pid_t(name.dropFirst(Self.tempPrefix.count)), pid > 0, kill(pid, 0) != 0, errno == ESRCH else { continue }
            try? fm.removeItem(at: fm.temporaryDirectory.appendingPathComponent(name))
        }
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func showOriginal(_ m: MailMessage) async {
        guard let s = services[m.accountId] else { return }
        do {
            let data = try await s.rawMessage(id: m.id)
            rawSource = RawSource(title: m.subject, text: String(decoding: data.prefix(2_000_000), as: UTF8.self), data: data)
        } catch { showError(error) }
    }

    func rawData(_ m: MailMessage) async throws -> Data {
        guard let s = services[m.accountId] else { throw GmailError.badResponse }
        return try await s.rawMessage(id: m.id)
    }

    // MARK: links

    func handleLink(_ ref: LinkRef, in m: MailMessage) {
        guard let url = ref.url else { return }
        if url.scheme?.lowercased() == "mailto" {
            let p = UnsubscribeOptions.mailtoParts(url)
            compose(account: m.accountId, to: p.to, subject: p.subject, body: p.body)
            return
        }
        guard LinkCleaner.isWeb(url) else { return } // never a file, a server or another app
        let risky = ref.isSuspicious || ref.trackerHost != nil || url.scheme?.lowercased() == "http" || m.auth.verdict == .fail
        switch config.privacy.confirmLinks {
        case .always: linkPrompt = LinkPrompt(link: ref, url: url, sender: m.from)
        case .suspicious where risky: linkPrompt = LinkPrompt(link: ref, url: url, sender: m.from)
        default: NSWorkspace.shared.open(url)
        }
    }

    // MARK: unsubscribe

    func unsubscribe(_ m: MailMessage) async {
        guard let opts = UnsubscribeOptions.parse(header: m.listUnsubscribe, post: m.listUnsubscribePost) else { return }
        if opts.oneClick, let url = opts.web {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data("List-Unsubscribe=One-Click".utf8)
            let session = URLSession(configuration: .ephemeral)
            if isDemo {
                show("Unsubscribed from \(m.from.displayName).")
                return
            }
            do {
                let (_, resp) = try await session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(code) { show("Unsubscribed from \(m.from.displayName).") }
                else { show("\(m.from.displayName) didn't confirm the unsubscribe (\(code)).", error: true) }
            } catch { showError(error) }
        } else if let mailto = opts.mailto {
            let p = UnsubscribeOptions.mailtoParts(mailto)
            guard let s = services[m.accountId], let to = MailAddress.parseList(p.to).first else { return }
            let out = OutgoingMessage(from: MailAddress(email: m.accountId), to: [to], subject: p.subject.nilIfBlank ?? "unsubscribe",
                                      body: p.body.nilIfBlank ?? "unsubscribe")
            do {
                _ = try await s.send(raw: MessageBuilder.build(out), threadId: nil)
                show("Sent an unsubscribe request to \(to.email).")
            } catch { showError(error) }
        } else if let web = opts.web {
            NSWorkspace.shared.open(web)
        }
    }

    // MARK: composing

    @discardableResult
    func compose(account: String? = nil, to: String = "", subject: String = "", body: String = "") -> ComposeModel? {
        guard let acct = account ?? mailbox.accountId ?? detail?.key.accountId ?? accounts.first?.id else { return nil }
        let c = ComposeModel(app: self, accountId: acct)
        c.to = to
        c.subject = subject
        c.body = body.isEmpty ? signatureBlock(acct) : body
        c.focusBody = !to.isEmpty
        present(c)
        return c
    }

    func reply(_ mode: ReplyBuilder.Mode, to m: MailMessage) {
        let r = ReplyBuilder.make(mode, to: m, me: m.accountId, signature: config.account(m.accountId)?.signature)
        let c = ComposeModel(app: self, accountId: m.accountId)
        c.to = r.to.map(\.typed).joined(separator: ", ")
        c.cc = r.cc.map(\.typed).joined(separator: ", ")
        c.subject = r.subject
        c.body = r.body
        c.inReplyTo = r.inReplyTo
        c.references = r.references
        c.threadId = mode == .forward ? nil : m.replyThreadId
        c.focusBody = mode != .forward
        if mode == .forward, !m.attachments.isEmpty {
            c.loadingAttachments = m.attachments.count
            Task {
                for a in m.attachments {
                    if let d = try? await data(for: a, accountId: m.accountId) {
                        c.attachments.append(OutgoingAttachment(filename: a.filename, mimeType: a.mimeType, data: d))
                    } else {
                        c.missing.append(a.filename)
                    }
                    c.loadingAttachments -= 1
                }
            }
        }
        present(c)
    }

    func replyToLatest(_ mode: ReplyBuilder.Mode) {
        guard let m = detail?.messages.last(where: { !$0.isDraft }) else { return }
        reply(mode, to: m)
    }

    func editDraft(_ m: MailMessage) async {
        guard let s = services[m.accountId] else { return }
        do {
            let drafts = try await s.drafts()
            let draftId = drafts.first { $0.message?.id == m.id }?.id
            let c = ComposeModel(app: self, accountId: m.accountId)
            c.draftId = draftId
            c.to = m.to.map(\.typed).joined(separator: ", ")
            c.cc = m.cc.map(\.typed).joined(separator: ", ")
            c.bcc = m.bcc.map(\.typed).joined(separator: ", ")
            c.subject = m.subject
            c.body = m.plainBody
            c.references = m.references
            c.inReplyTo = m.references?.split(separator: " ").last.map(String.init)
            let others = detail?.messages.filter { !$0.isDraft } ?? []
            c.threadId = others.isEmpty ? nil : m.replyThreadId
            c.focusBody = true
            for a in m.attachments {
                // All or nothing: a draft opened without one would be saved without it.
                let d = try await data(for: a, accountId: m.accountId)
                c.attachments.append(OutgoingAttachment(filename: a.filename, mimeType: a.mimeType, data: d))
            }
            c.edited = false
            present(c)
        } catch { showError(error) }
    }

    private func present(_ c: ComposeModel) {
        composers[c.id] = c
        openComposeWindow?(c.id)
    }

    func signatureBlock(_ account: String) -> String {
        guard let sig = config.account(account)?.signature?.nilIfBlank else { return "" }
        return "\n\n-- \n\(sig)"
    }

    /// Saves run one after another, and finish even if what asked for them is cancelled.
    func saveDraft(_ c: ComposeModel) async {
        let previous = c.draftTask
        let t = Task { await previous?.value; await writeDraft(c) }
        c.draftTask = t
        await t.value
    }

    private func writeDraft(_ c: ComposeModel) async {
        guard !c.sent, !c.sending, !c.discarded, !c.isEmpty else { return }
        let account = c.accountId, revision = c.revision
        guard let s = services[account] else { c.status = .failed("Not saved: \(account) isn't signed in."); return }
        c.status = .saving
        do {
            let raw = MessageBuilder.build(c.outgoing(from: fromAddress(account)))
            let d = try await s.saveDraft(id: c.draftId, raw: raw, threadId: c.threadId)
            guard c.accountId == account else { // From changed while it was saving
                if !c.oldDrafts.contains(where: { $0.id == d.id }) { c.oldDrafts.append((account, d.id)) }
                return
            }
            c.draftId = d.id
            if c.threadId == nil, c.inReplyTo != nil { c.threadId = d.message?.threadId }
            c.savedRevision = revision
            c.status = .saved(Date())
            await deleteOldDrafts(c)
        } catch {
            c.status = .failed(error.localizedDescription)
        }
    }

    /// Drafts the message left in other accounts when its From changed.
    private func deleteOldDrafts(_ c: ComposeModel) async {
        let old = c.oldDrafts
        c.oldDrafts = []
        for d in old { try? await services[d.account]?.deleteDraft(id: d.id) }
    }

    func discard(_ c: ComposeModel) async {
        c.cancelAutosave()
        c.discarded = true
        c.closed = true
        await c.draftTask?.value // one being saved right now has to exist before it can be deleted
        await deleteOldDrafts(c)
        if let id = c.draftId, let s = services[c.accountId] {
            try? await s.deleteDraft(id: id)
            show("Draft discarded.")
            scheduleLabelRefresh(c.accountId, [Gmail.draft])
            if mailbox.systemBox == .drafts { await reload(silent: true) }
        }
    }

    func composeClosed(_ c: ComposeModel) {
        // A message that's sending closes its window too; that isn't a draft.
        if !c.sent, !c.sending, !c.discarded, c.edited, !c.isEmpty {
            c.cancelAutosave()
            Task {
                await saveDraft(c)
                if case .failed(let e) = c.status {
                    // Not in Drafts, so it can't just go.
                    c.closed = false
                    present(c)
                    c.status = .failed("Not saved to Drafts: \(e)")
                    return
                }
                if case .saved = c.status { show("Saved to Drafts.") }
                scheduleLabelRefresh(c.accountId, [Gmail.draft])
                composers[c.id] = nil
            }
            return
        }
        if !c.sending { composers[c.id] = nil }
    }

    func fromAddress(_ account: String) -> MailAddress {
        MailAddress(name: config.account(account)?.name?.nilIfBlank, email: account)
    }

    /// Sends after the undo-send delay. Until then, Undo brings the message back.
    func send(_ c: ComposeModel) {
        let out = c.outgoing(from: fromAddress(c.accountId))
        guard !(out.to + out.cc + out.bcc).isEmpty else { c.status = .failed("Add at least one recipient."); return }
        if let bad = (out.to + out.cc + out.bcc).first(where: { !$0.isValid }) {
            c.status = .failed("“\(bad.email)” doesn't look like an email address.")
            return
        }
        guard c.missing.isEmpty else {
            c.status = .failed("\(c.missing[0]) isn't attached. Attach it yourself, or remove it to send without it.")
            return
        }
        c.cancelAutosave()
        c.sending = true
        c.closed = true
        c.outbox = out
        let delay = config.sending.undoSendSeconds
        c.sendTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000) }
            guard !Task.isCancelled, let self else { return }
            await self.deliver(c)
        }
        if delay > 0 {
            show("Sending…", seconds: delay, undo: { [weak self] in
                guard c.sending, c.delivery == nil else { return } // already on its way
                c.sendTask?.cancel()
                self?.reopen(c, status: .idle)
                self?.toast = nil
            })
        }
    }

    /// Brings back a message that wasn't sent. It counts as edited, so closing its window saves it.
    private func reopen(_ c: ComposeModel, status: ComposeModel.Status) {
        c.sending = false
        c.outbox = nil
        c.closed = false
        c.edited = true
        c.revision += 1
        c.status = status
        present(c)
    }

    /// Sends it once, whoever asks (the undo delay running out, or post quitting).
    private func deliver(_ c: ComposeModel) async {
        if let t = c.delivery { await t.value; return }
        guard c.sending, let out = c.outbox else { return }
        let t = Task { await transmit(c, out) }
        c.delivery = t
        await t.value
        c.delivery = nil
    }

    private func transmit(_ c: ComposeModel, _ out: OutgoingMessage) async {
        guard let s = services[c.accountId] else {
            reopen(c, status: .failed("Not sent: \(c.accountId) isn't signed in. Sign in again, or send from another account."))
            return
        }
        show("Sending…", seconds: 60)
        do {
            _ = try await s.send(raw: MessageBuilder.build(out), threadId: c.threadId)
        } catch {
            if toast?.message == "Sending…" { toast = nil }
            if case GmailError.unconfirmed = error {
                reopen(c, status: .failed("Gmail didn't confirm this was sent. Look in Sent before you send it again."))
            } else {
                reopen(c, status: .failed(GmailError.isOffline(error) ? "Not sent: you're offline." : "Not sent: \(error.localizedDescription)"))
            }
            return
        }
        c.sent = true
        c.sending = false
        composers[c.id] = nil
        show("Sent.")
        remember(out.to + out.cc + out.bcc)
        await c.draftTask?.value
        await deleteOldDrafts(c)
        if let d = c.draftId { try? await s.deleteDraft(id: d) }
        scheduleLabelRefresh(c.accountId, [Gmail.sent, Gmail.draft, Gmail.inbox])
        Task { await reload(silent: true) }
    }

    // MARK: quitting

    /// Mail that would be lost if post quit now: messages on their way out and edits not in Drafts yet.
    var hasUnfinishedMail: Bool { composers.values.contains { $0.sending || $0.delivery != nil || $0.hasUnsavedEdits } }

    /// Sends what you pressed Send on (without the rest of its undo delay) and saves open drafts.
    /// Returns whether everything made it to Gmail.
    func finishMail() async -> Bool {
        await withTaskGroup(of: Void.self) { g in
            for c in composers.values {
                g.addTask { @MainActor in
                    if c.sending || c.delivery != nil { c.sendTask?.cancel(); await self.deliver(c) }
                    else if c.hasUnsavedEdits { c.cancelAutosave(); await self.saveDraft(c) }
                }
            }
        }
        return !hasUnfinishedMail
    }

    func suggestions(for text: String) -> [MailAddress] {
        let q = text.lowercased()
        guard q.count >= 2 else { return [] }
        return knownAddresses.values
            .filter { $0.email.lowercased().contains(q) || ($0.name?.lowercased().contains(q) ?? false) }
            .sorted { $0.displayName < $1.displayName }
            .prefix(6).map { $0 }
    }

    // MARK: toasts

    func show(_ message: String, error: Bool = false, seconds: Int? = nil, undo: (@MainActor () -> Void)? = nil) {
        let t = Toast(message: message, isError: error, undo: undo)
        toast = t
        let secs = seconds ?? (undo == nil ? 4 : 8)
        Task {
            try? await Task.sleep(nanoseconds: UInt64(secs) * 1_000_000_000)
            if toast?.id == t.id { toast = nil }
        }
    }

    func showError(_ error: Error) { show(error.localizedDescription, error: true) }
}

extension String {
    var nilIfBlank: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

// MARK: rules

struct RuleStatus: Equatable {
    var plan: RuleSync.Plan?
    var working = false
    var error: String?
    /// The account was signed in before post asked for the filters permission.
    var needsPermission = false
}

extension AppModel {
    /// Makes `account`'s Gmail filters match the rules in the config. The first time an account is
    /// seen, its existing filters are brought into the config first, so nothing of yours is lost.
    /// `previous` is the rules before the change that started this: their filters are post's to delete.
    func syncRules(_ account: String, previous: [Config.Rule] = []) {
        guard let s = services[account] else { return }
        rulesBefore[account, default: []].append(contentsOf: previous)
        ruleTasks[account]?.cancel()
        ruleStatus[account, default: RuleStatus()].working = true
        ruleTasks[account] = Task { [weak self] in
            // Edits come in bursts (typing a name): wait for a quiet moment.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, !Task.isCancelled else { return }
            do {
                if self.prefs.config.account(account)?.rulesImported != true { try await self.importRules(account, service: s) }
                let plan = try await RuleSync.apply(rules: self.prefs.config.rules, previous: self.rulesBefore[account] ?? [],
                                                    account: account, service: s)
                guard !Task.isCancelled else { return }
                self.rulesBefore[account] = nil
                self.ruleStatus[account] = RuleStatus(plan: plan)
                await self.refreshLabels(account, only: nil)
            } catch {
                guard !Task.isCancelled else { return }
                let denied = (error as? GmailError).map { if case .http(403, _) = $0 { return true } else { return false } } ?? false
                self.ruleStatus[account] = RuleStatus(error: denied ? nil : error.localizedDescription, needsPermission: denied)
            }
        }
    }

    /// Brings Gmail's filters into the config as rules (those post can say), once per account.
    private func importRules(_ account: String, service: MailService) async throws {
        let labels = try await service.labelList()
        let byId = Dictionary(labels.filter { $0.type != "system" }.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let found = try await service.filters().compactMap { RuleSync.rule(from: $0, folders: byId, account: account) }
        prefs.update { c in
            for r in found where !c.rules.contains(where: { $0.when == r.when && $0.then == r.then && $0.applies(to: account) }) {
                c.rules.append(r)
            }
            if let i = c.accounts.firstIndex(where: { $0.id == account }) { c.accounts[i].rulesImported = true }
        }
        if !found.isEmpty { show("Brought \(found.count) rule\(found.count == 1 ? "" : "s") over from Gmail for \(account).") }
    }

    /// A filter in Gmail that no rule accounts for: make it a rule.
    func adopt(_ filter: GmailFilter, in account: String) {
        let byId = Dictionary((labels[account] ?? []).filter { $0.type != "system" }.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        guard let r = RuleSync.rule(from: filter, folders: byId, account: account) else {
            show("post can't show that filter (it uses something post doesn't have, like a size test or two folders). Change it in Gmail instead.", error: true)
            return
        }
        prefs.update { $0.rules.append(r) }
    }

    /// A filter in Gmail that no rule accounts for: delete it.
    func deleteFilter(_ filter: GmailFilter, in account: String) async {
        guard let s = services[account], let id = filter.id else { return }
        do { try await s.deleteFilter(id: id); syncRules(account) } catch { showError(error) }
    }

    /// Runs a rule on mail that's already there (Gmail filters only see new mail). Returns how many conversations changed.
    @discardableResult
    func runOnExisting(_ rule: Config.Rule) async -> Int {
        let q = RuleSync.query(for: rule)
        guard !q.isEmpty else { return 0 }
        var total = 0, failed = 0
        for account in accounts.map(\.id) where rule.applies(to: account) {
            guard let s = services[account] else { continue }
            do {
                // The folder has to exist to file into it.
                var folderId: String?
                if let f = rule.then.folder?.nilIfBlank {
                    folderId = (labels[account] ?? []).first { $0.name == f }?.id
                    if folderId == nil { folderId = try await s.createLabel(name: f).id }
                }
                var add: [String] = [], remove: [String] = []
                if let folderId { add.append(folderId) }
                if !rule.then.keepInInbox { remove.append(Gmail.inbox) }
                if rule.then.markRead { remove.append(Gmail.unread) }
                if rule.then.star { add.append(Gmail.starred) }
                if rule.then.important == true { add.append(Gmail.important) }
                if rule.then.important == false { remove.append(Gmail.important) }
                var token: String?
                var ids: [String] = []
                repeat {
                    let page = try await s.listThreads(labelIds: [], query: q, pageToken: token, max: 100)
                    ids += (page.threads ?? []).map(\.id)
                    token = page.nextPageToken
                } while token != nil && ids.count < 2_000
                let modify = !add.isEmpty || !remove.isEmpty
                let trash = rule.then.trash
                let addIds = add, removeIds = Array(Set(remove))
                let worked = await boundedMap(ids, limit: config.sync.concurrency) { id -> Bool in
                    do {
                        if trash { try await s.trashThread(id: id) }
                        else if modify { try await s.modifyThread(id: id, add: addIds, remove: removeIds) }
                        return true
                    } catch { return false }
                }.filter { $0 }.count
                total += worked
                failed += ids.count - worked
                await refreshLabels(account, only: nil)
            } catch { showError(error) }
        }
        await reload()
        if failed > 0 { show("Applied it to \(count(total)). \(failed) didn't go through; run it again for those.", error: true) }
        else if total > 0 { show("Applied it to \(count(total)).") }
        else if toast?.isError != true { show("Nothing there matched.") }
        return total
    }

    /// A new rule from a message: its sender, with the usual action (you change it in the editor).
    func ruleDraft(from key: ThreadKey) -> Config.Rule {
        let from = threadIndex[key].map { threads[$0] }?.senders.first?.email
            ?? detail?.messages.last?.from.email ?? ""
        let domain = from.split(separator: "@").last.map(String.init) ?? from
        // Off until you've looked at it: with a sender filled in it's already a working rule.
        return Config.Rule(name: domain.isEmpty ? "New rule" : domain, account: multipleAccounts ? key.accountId : nil,
                           enabled: false, when: .init(from: domain), then: Config.Rule.startingAction)
    }
}

extension AppModel {
    /// Opens the Settings window, or brings it forward, at `tab` (or where it was last).
    func openSettings(tab: String? = nil) {
        if let tab { UserDefaults.standard.set(tab, forKey: "settingsTab") }
        FloatingMenu.shared.close()
        NSApp.activate(ignoringOtherApps: true)
        openSettingsWindow()
    }

    /// Starts a rule from a message and opens it in Settings › Rules.
    func makeRule(from key: ThreadKey) {
        let draft = ruleDraft(from: key)
        prefs.update { $0.rules.append(draft) }
        editRule = prefs.config.rules.count - 1
        openSettings(tab: "rules")
    }
}
