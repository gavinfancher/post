import Foundation
import Observation
import os
import PostKit

/// The app's view of the config file (`PostKit.Config`, at `ConfigFile.url`).
///
/// - Settings (⌘,) and the rest of the UI change it through `update`, which writes the file a moment
///   later (atomically, so a half-written file is never seen).
/// - Edits made to the file outside post (an editor, `post config set`, a dotfiles repo) apply live:
///   the folder and file are watched with kqueue, which costs nothing while nothing changes.
/// - A file post can't read is left alone; post keeps the last good settings and says what's wrong.
@MainActor @Observable
final class Preferences {
    typealias LinkConfirm = Config.LinkConfirm
    typealias NotificationDetail = Config.NotificationDetail

    private(set) var config: Config
    /// Why the file on disk couldn't be used, if it couldn't.
    private(set) var fileError: String?
    let url: URL
    /// The demo reads your config but never writes it.
    let readOnly: Bool
    /// Called after every change, from the UI or the file: (old, new).
    @ObservationIgnored var onChange: ((Config, Config) -> Void)?

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: FileWatcher?
    @ObservationIgnored private var lastWritten: Data?
    private static let log = Logger(subsystem: "com.gavinfancher.post", category: "config")

    init(readOnly: Bool, url: URL = ConfigFile.url) {
        self.url = url
        self.readOnly = readOnly
        do {
            config = try ConfigFile.load(from: url)
        } catch {
            config = Config()
            fileError = error.localizedDescription
        }
        // Write the defaults on first run, so there's a file to find and edit.
        if !readOnly, !FileManager.default.fileExists(atPath: url.path) {
            try? ConfigFile.save(config, to: url)
            lastWritten = ConfigFile.encode(config)
        }
        watcher = FileWatcher(url: url) { [weak self] in
            Task { @MainActor in self?.reloadFromDisk() }
        }
    }

    /// Changes settings. Numbers are clamped, and the file is written 300 ms after the last change.
    func update(_ change: (inout Config) -> Void) {
        var c = config
        change(&c)
        c = c.clamped()
        guard c != config else { return }
        let old = config
        config = c
        onChange?(old, c)
        scheduleSave()
    }

    private func scheduleSave() {
        guard !readOnly else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.saveNow()
        }
    }

    func saveNow() {
        guard !readOnly else { return }
        saveTask?.cancel()
        let data = ConfigFile.encode(config)
        guard data != lastWritten || !FileManager.default.fileExists(atPath: url.path) else { return }
        // A typo in the file must not cost you the rest of it (accounts, rules).
        if ConfigFile.isUnreadable(at: url) {
            fileError = "config.json has a mistake in it, so post left it alone and isn't saving settings. Fix it (post config check says where) or move it away."
            return
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            lastWritten = data
            fileError = nil
        } catch {
            fileError = "Couldn't save \(url.path): \(error.localizedDescription)"
        }
    }

    private func reloadFromDisk() {
        guard let data = try? Data(contentsOf: url) else { return }
        if data == lastWritten { return } // our own write coming back
        do {
            var c = try ConfigFile.parse(data)
            if readOnly { c.accounts = config.accounts } // the demo's made-up accounts stay put
            fileError = nil
            lastWritten = data
            guard c != config else { return }
            Self.log.info("config.json changed on disk; applying")
            let old = config
            config = c
            onChange?(old, c)
        } catch {
            fileError = error.localizedDescription
        }
    }

    func revealFile() -> URL { url }

    // MARK: bindings for Settings

    var loadRemoteContent: Bool { get { config.privacy.loadRemoteContent } set { update { $0.privacy.loadRemoteContent = newValue } } }
    var blockTrackers: Bool { get { config.privacy.blockTrackers } set { update { $0.privacy.blockTrackers = newValue } } }
    var cleanLinks: Bool { get { config.privacy.cleanLinks } set { update { $0.privacy.cleanLinks = newValue } } }
    var confirmLinks: LinkConfirm { get { config.privacy.confirmLinks } set { update { $0.privacy.confirmLinks = newValue } } }
    var trustedSenders: [String] { get { config.privacy.trustedSenders } set { update { $0.privacy.trustedSenders = newValue } } }
    var darkMail: Config.DarkMail { get { config.reading.darkMail } set { update { $0.reading.darkMail = newValue } } }
    var markReadOnOpen: Bool { get { config.reading.markReadOnOpen } set { update { $0.reading.markReadOnOpen = newValue } } }
    var showSnippets: Bool { get { config.reading.showSnippets } set { update { $0.reading.showSnippets = newValue } } }
    var hideQuotedText: Bool { get { config.reading.hideQuotedText } set { update { $0.reading.hideQuotedText = newValue } } }
    var sidebar: Config.Sidebar { get { config.sidebar } set { update { $0.sidebar = newValue } } }
    var conversations: Bool { get { config.reading.conversations } set { update { $0.reading.conversations = newValue } } }
    var newestFirst: Bool { get { config.reading.newestFirst } set { update { $0.reading.newestFirst = newValue } } }
    var expandThreads: Bool { get { config.reading.expandThreads } set { update { $0.reading.expandThreads = newValue } } }
    var undoSendSeconds: Int { get { config.sending.undoSendSeconds } set { update { $0.sending.undoSendSeconds = newValue } } }
    var pollSeconds: Int { get { config.sync.pollSeconds } set { update { $0.sync.pollSeconds = newValue } } }
    var pageSize: Int { get { config.sync.pageSize } set { update { $0.sync.pageSize = newValue } } }
    var concurrency: Int { get { config.sync.concurrency } set { update { $0.sync.concurrency = newValue } } }
    var notifications: Bool { get { config.notifications.enabled } set { update { $0.notifications.enabled = newValue } } }
    var notificationDetail: NotificationDetail { get { config.notifications.detail } set { update { $0.notifications.detail = newValue } } }
    var dockBadge: Bool { get { config.notifications.dockBadge } set { update { $0.notifications.dockBadge = newValue } } }
    var menuBarExtra: Bool { get { config.notifications.menuBarExtra } set { update { $0.notifications.menuBarExtra = newValue } } }
    var singleKeyShortcuts: Bool { get { config.keys.singleKey } set { update { $0.keys.singleKey = newValue } } }
    var cacheEnabled: Bool { get { config.cache.enabled } set { update { $0.cache.enabled = newValue } } }
    var cacheEncrypt: Bool { get { config.cache.encrypt } set { update { $0.cache.encrypt = newValue } } }
    var cacheMaxSizeMB: Int { get { config.cache.maxSizeMB } set { update { $0.cache.maxSizeMB = newValue } } }
    var cacheAttachments: Bool { get { config.cache.attachments } set { update { $0.cache.attachments = newValue } } }
    var cacheLoadDays: Int { get { config.cache.loadDays } set { update { $0.cache.loadDays = newValue } } }
    var cachePrefetch: Int { get { config.cache.prefetch } set { update { $0.cache.prefetch = newValue } } }

    /// How to show mail from this address: its own setting, else the one for everyone.
    func darkMail(for email: String) -> Config.DarkMail { config.reading.darkMailSenders[email.lowercased()] ?? darkMail }

    func hasOwnDarkMail(_ email: String) -> Bool { config.reading.darkMailSenders[email.lowercased()] != nil }

    /// nil: back to the setting for everyone.
    func setDarkMail(_ mode: Config.DarkMail?, for email: String) {
        update { $0.reading.darkMailSenders[email.lowercased()] = mode }
    }

    /// Flips how one sender's mail is shown, from an email of theirs. Flipping back to what everyone gets
    /// forgets the sender, so the list keeps only real exceptions.
    func flipDarkMail(for email: String, designed: Bool) {
        let want = !darkMail(for: email).showsDark(designed: designed)
        setDarkMail(darkMail.showsDark(designed: designed) == want ? nil : want ? .always : .off, for: email)
    }

    func isTrusted(_ email: String) -> Bool {
        config.privacy.trustedSenders.contains { $0.caseInsensitiveCompare(email) == .orderedSame }
    }

    func trust(_ email: String) {
        guard !isTrusted(email) else { return }
        update {
            $0.privacy.trustedSenders.append(email.lowercased())
            $0.privacy.trustedSenders.sort()
        }
    }

    func untrust(_ email: String) {
        update { $0.privacy.trustedSenders.removeAll { $0.caseInsensitiveCompare(email) == .orderedSame } }
    }
}

/// Watches a file for changes with kqueue (no polling). It watches the folder too, because editors and
/// `post config set` save by writing a new file and renaming it over the old one.
final class FileWatcher: @unchecked Sendable {
    private let url: URL
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "post.config.watch")
    private var dirSource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    init(url: URL, onChange: @escaping @Sendable () -> Void) {
        self.url = url
        self.onChange = onChange
        queue.async { self.start() }
    }

    deinit {
        dirSource?.cancel()
        fileSource?.cancel()
    }

    private func start() {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write], queue: queue)
        src.setEventHandler { [weak self] in self?.armFile(); self?.fire() }
        src.setCancelHandler { close(fd) }
        src.resume()
        dirSource = src
        armFile()
    }

    private func armFile() {
        fileSource?.cancel()
        fileSource = nil
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: queue)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            if src.data.contains(.delete) || src.data.contains(.rename) { self.armFile() }
            self.fire()
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        fileSource = src
    }

    /// Editors often write in several steps; wait for them to settle.
    private func fire() {
        pending?.cancel()
        let work = DispatchWorkItem { [onChange] in onChange() }
        pending = work
        queue.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
}
