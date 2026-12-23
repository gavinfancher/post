import CryptoKit
import Foundation
import os

/// post's local cache: what makes lists and messages open instantly and work offline.
///
///   where:   ~/Library/Caches/com.gavinfancher.post/mail.sqlite  ($POST_CACHE_DIR overrides the folder)
///   what:    thread rows (keyed by Gmail's per-thread historyId, so an unchanged thread is never
///            fetched twice), the first page of each mailbox, full messages, labels, and attachments
///   how:     SQLite (WAL), each payload JSON → LZFSE → AES-GCM with a 256-bit key in the keychain
///   size:    trimmed least-recently-used past `cache.maxSizeMB`
///
/// Messages are immutable in Gmail; only their labels change, and post always takes labels from the
/// server's cheap `format=minimal` answer, never from the cache. So nothing here can go stale in a way
/// you'd see; at worst it's a miss.
public actor MailCache {
    public struct Stats: Sendable {
        public var bytes: Int64
        public var threads: Int
        public var messages: Int
        public var files: Int
        public var path: String
    }

    static let log = Logger(subsystem: "com.gavinfancher.post", category: "cache")

    private let db: SQLite
    private var key: SymmetricKey?
    private let maxBytes: Int64
    private let maxFileBytes: Int
    private let keepFiles: Bool
    public nonisolated let url: URL
    private var lastTrim = Date.distantPast

    public static func defaultDirectory() -> URL {
        if let d = ProcessInfo.processInfo.environment["POST_CACHE_DIR"], !d.isEmpty {
            return URL(fileURLWithPath: (d as NSString).expandingTildeInPath)
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("com.gavinfancher.post")
    }

    /// `messages`: the one-email-per-row cache, kept apart because its rows are emails, not conversations.
    public static func defaultURL(demo: Bool = false, messages: Bool = false, in directory: URL? = nil) -> URL {
        (directory ?? defaultDirectory()).appendingPathComponent((demo ? "demo" : "mail") + (messages ? "-messages" : "") + ".sqlite")
    }

    private let ephemeral: Bool

    /// Opens (or makes) the cache. A cache written with the other encryption setting is emptied first.
    /// `ephemeralKey` keeps the key in memory only (the demo, whose cache is thrown away each launch).
    public init(url: URL = MailCache.defaultURL(), config: Config.Cache, ephemeralKey: Bool = false) throws {
        ephemeral = ephemeralKey
        self.url = url
        maxBytes = Int64(config.maxSizeMB) * 1_048_576
        maxFileBytes = config.attachments ? config.maxAttachmentMB * 1_048_576 : 0
        keepFiles = config.attachments
        // The folder is private (0700): the -wal and -shm files SQLite makes next to the database hold
        // mail too, and they're created with the default umask.
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        db = try SQLite(path: url.path)
        try Self.prepareSchema(db)
        let mode = Self.mode(config.encrypt)
        let stored = try db.query("SELECT value FROM meta WHERE key='mode'").first?.first?.text
        let k = config.encrypt ? (ephemeralKey ? nil : Self.loadKey()) : nil
        if stored != nil && stored != mode || (config.encrypt && k == nil) {
            try Self.wipe(db) // no key that opens it: nothing in it is readable anyway
        }
        key = config.encrypt ? (k ?? (ephemeralKey ? SymmetricKey(size: .bits256) : Self.newKey())) : nil
        try db.query("INSERT OR REPLACE INTO meta(key, value) VALUES('mode', ?)", [.text(mode)])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func prepareSchema(_ db: SQLite) throws {
        try db.exec("""
        PRAGMA auto_vacuum = INCREMENTAL;
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        PRAGMA secure_delete = FAST;
        PRAGMA temp_store = MEMORY;
        CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS threads(account TEXT, id TEXT, history TEXT, data BLOB, PRIMARY KEY(account, id)) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS lists(account TEXT, key TEXT, ids TEXT, PRIMARY KEY(account, key)) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS messages(account TEXT, id TEXT, thread TEXT, data BLOB, size INTEGER, used INTEGER, PRIMARY KEY(account, id));
        CREATE INDEX IF NOT EXISTS messages_thread ON messages(account, thread);
        CREATE INDEX IF NOT EXISTS messages_used ON messages(used);
        CREATE TABLE IF NOT EXISTS labels(account TEXT PRIMARY KEY, data BLOB) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS files(account TEXT, message TEXT, part TEXT, data BLOB, size INTEGER, used INTEGER, PRIMARY KEY(account, message, part));
        CREATE INDEX IF NOT EXISTS files_used ON files(used);
        """)
    }

    // MARK: thread rows

    /// Cached rows for these threads, with the historyId each was cached at.
    public func summaries(account: String, ids: [String]) -> [String: (history: String?, summary: ThreadSummary)] {
        guard !ids.isEmpty else { return [:] }
        var out: [String: (String?, ThreadSummary)] = [:]
        for chunk in ids.chunked(500) {
            let sql = "SELECT id, history, data FROM threads WHERE account = ? AND id IN (\(placeholders(chunk.count)))"
            let rows = (try? db.query(sql, [.text(account)] + chunk.map { .text($0) })) ?? []
            for r in rows {
                guard let id = r[0].text, let d = r[2].blob, let s: ThreadSummary = open(d) else { continue }
                out[id] = (r[1].text, s)
            }
        }
        return out
    }

    public func putSummaries(account: String, _ items: [(ThreadSummary, String?)]) {
        guard accepts(account), !items.isEmpty else { return }
        _ = try? db.transaction {
            for (s, h) in items {
                guard let d = seal(s) else { continue }
                try db.query("INSERT OR REPLACE INTO threads(account, id, history, data) VALUES(?, ?, ?, ?)",
                             [.text(account), .text(s.key.threadId), h.map { .text($0) } ?? .null, .blob(d)])
            }
        }
    }

    // MARK: mailbox first pages

    public func list(account: String, key: String) -> [String]? {
        guard let ids = (try? db.query("SELECT ids FROM lists WHERE account = ? AND key = ?", [.text(account), .text(key)]))?.first?.first?.text
        else { return nil }
        return ids.isEmpty ? [] : ids.split(separator: ",").map(String.init)
    }

    public func putList(account: String, key: String, ids: [String]) {
        guard accepts(account) else { return }
        _ = try? db.query("INSERT OR REPLACE INTO lists(account, key, ids) VALUES(?, ?, ?)",
                      [.text(account), .text(key), .text(ids.joined(separator: ","))])
    }

    /// A cached first page, ready to show: the rows in the order Gmail last gave them.
    public func cachedPage(account: String, key: String) -> [ThreadSummary]? {
        guard let ids = list(account: account, key: key) else { return nil }
        let rows = summaries(account: account, ids: ids)
        return ids.compactMap { rows[$0]?.summary }
    }

    // MARK: messages

    public func messages(account: String, ids: [String]) -> [String: GmailMessage] {
        guard !ids.isEmpty else { return [:] }
        var out: [String: GmailMessage] = [:]
        for chunk in ids.chunked(500) {
            let sql = "SELECT id, data FROM messages WHERE account = ? AND id IN (\(placeholders(chunk.count)))"
            for r in (try? db.query(sql, [.text(account)] + chunk.map { .text($0) })) ?? [] {
                if let id = r[0].text, let d = r[1].blob, let m: GmailMessage = open(d) { out[id] = m }
            }
        }
        touch("messages", account: account, ids: Array(out.keys))
        return out
    }

    public func messages(account: String, thread: String) -> [GmailMessage] {
        let rows = (try? db.query("SELECT id, data FROM messages WHERE account = ? AND thread = ?", [.text(account), .text(thread)])) ?? []
        let msgs: [GmailMessage] = rows.compactMap { r in r[1].blob.flatMap { open($0) } }
        touch("messages", account: account, ids: msgs.map(\.id))
        return msgs.sorted { (Double($0.internalDate ?? "0") ?? 0) < (Double($1.internalDate ?? "0") ?? 0) }
    }

    /// Which of these threads have messages here. Doesn't count as using them.
    public func withMessages(account: String, threads: [String]) -> Set<String> {
        var out = Set<String>()
        for chunk in threads.chunked(500) {
            let sql = "SELECT DISTINCT thread FROM messages WHERE account = ? AND thread IN (\(placeholders(chunk.count)))"
            for r in (try? db.query(sql, [.text(account)] + chunk.map { .text($0) })) ?? [] { if let t = r[0].text { out.insert(t) } }
        }
        return out
    }

    /// The history id each of these threads was cached at, without opening the rows.
    func histories(account: String, ids: [String]) -> [String: String] {
        var out: [String: String] = [:]
        for chunk in ids.chunked(500) {
            let sql = "SELECT id, history FROM threads WHERE account = ? AND id IN (\(placeholders(chunk.count)))"
            for r in (try? db.query(sql, [.text(account)] + chunk.map { .text($0) })) ?? [] {
                if let id = r[0].text, let h = r[1].text { out[id] = h }
            }
        }
        return out
    }

    /// Close enough to the limit that loading more ahead would only push other mail out.
    public func isNearlyFull() -> Bool { Self.diskBytes(url) > maxBytes / 100 * 85 }

    /// `asOld`: mail loaded ahead rather than opened. It counts as last used when it was sent, so when the
    /// cache fills up the oldest goes first, and never before something you've read lately.
    public func putMessages(account: String, _ msgs: [GmailMessage], asOld: Bool = false) {
        guard accepts(account), !msgs.isEmpty else { return }
        let now = Int64(Date().timeIntervalSince1970)
        _ = try? db.transaction {
            for m in msgs {
                guard let d = seal(m) else { continue }
                try db.query("INSERT OR REPLACE INTO messages(account, id, thread, data, size, used) VALUES(?, ?, ?, ?, ?, ?)",
                             [.text(account), .text(m.id), .text(m.threadId), .blob(d), .int(Int64(d.count)),
                              .int(asOld ? min(now, (m.internalDate.flatMap(Int64.init) ?? 0) / 1000) : now)])
            }
        }
        trimSoon()
    }

    public func removeMessages(account: String, ids: [String]) {
        for chunk in ids.chunked(500) {
            _ = try? db.query("DELETE FROM messages WHERE account = ? AND id IN (\(placeholders(chunk.count)))", [.text(account)] + chunk.map { .text($0) })
        }
    }

    // MARK: labels

    public func labels(account: String) -> [GmailLabel]? {
        guard let d = (try? db.query("SELECT data FROM labels WHERE account = ?", [.text(account)]))?.first?.first?.blob else { return nil }
        return open(d)
    }

    public func putLabels(account: String, _ labels: [GmailLabel]) {
        guard accepts(account), let d = seal(labels) else { return }
        _ = try? db.query("INSERT OR REPLACE INTO labels(account, data) VALUES(?, ?)", [.text(account), .blob(d)])
    }

    // MARK: meta (per-account history ids, so a launch resumes where the last one stopped)

    public func meta(_ key: String) -> String? {
        (try? db.query("SELECT value FROM meta WHERE key = ?", [.text(key)]))?.first?.first?.text
    }

    public func setMeta(_ key: String, _ value: String?) {
        if value != nil, let account = key.split(separator: ":", maxSplits: 1).last, !accepts(String(account)) { return }
        if let value { _ = try? db.query("INSERT OR REPLACE INTO meta(key, value) VALUES(?, ?)", [.text(key), .text(value)]) }
        else { _ = try? db.query("DELETE FROM meta WHERE key = ?", [.text(key)]) }
    }

    // MARK: attachments

    public func file(account: String, message: String, part: String) -> Data? {
        guard keepFiles,
              let d = (try? db.query("SELECT data FROM files WHERE account = ? AND message = ? AND part = ?",
                                     [.text(account), .text(message), .text(part)]))?.first?.first?.blob else { return nil }
        touchFile(account: account, message: message, part: part)
        return openRaw(d)
    }

    public func putFile(account: String, message: String, part: String, data: Data) {
        guard accepts(account), keepFiles, data.count <= maxFileBytes, let d = sealRaw(data) else { return }
        _ = try? db.query("INSERT OR REPLACE INTO files(account, message, part, data, size, used) VALUES(?, ?, ?, ?, ?, ?)",
                      [.text(account), .text(message), .text(part), .blob(d), .int(Int64(d.count)), .int(Int64(Date().timeIntervalSince1970))])
        trimSoon()
    }

    // MARK: housekeeping

    public func stats() -> Stats {
        func count(_ t: String) -> Int { Int((try? db.query("SELECT count(*) FROM \(t)"))?.first?.first?.int ?? 0) }
        return Stats(bytes: Self.diskBytes(url), threads: count("threads"), messages: count("messages"), files: count("files"), path: url.path)
    }

    /// Empties the cache and makes a new encryption key, so nothing written before can be read again.
    public func clear() {
        try? Self.wipe(db)
        if key != nil {
            if ephemeral { key = SymmetricKey(size: .bits256) }
            else {
                Keychain.delete(Self.keyName)
                key = Self.newKey()
            }
        }
        _ = try? db.query("INSERT OR REPLACE INTO meta(key, value) VALUES('mode', ?)", [.text(Self.mode(key != nil))])
    }

    /// Accounts taken out of post: a download still finishing for one mustn't put its mail back.
    private var removed: Set<String> = []

    private var closed = false

    /// Whether mail for this account may still be written.
    private func accepts(_ account: String) -> Bool { !closed && !removed.contains(account) }

    /// The cache was turned off: whatever is still finishing can't write to it.
    public func close() { closed = true }

    public func forget(account: String) {
        removed.insert(account)
        Self.forget(account, in: db)
    }

    /// The account is (back) in post.
    public func welcome(account: String) { removed.remove(account) }

    private static func forget(_ account: String, in db: SQLite) {
        for t in ["threads", "lists", "messages", "labels", "files"] {
            _ = try? db.query("DELETE FROM \(t) WHERE account = ?", [.text(account)])
        }
        for k in ["history", "loaded", "unread"] { _ = try? db.query("DELETE FROM meta WHERE key = ?", [.text("\(k):\(account)")]) }
        try? db.exec("PRAGMA incremental_vacuum; PRAGMA wal_checkpoint(TRUNCATE);")
    }

    // post keeps one cache per list mode (emails, conversations). These look after the one that isn't open.

    public static func forget(account: String, at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path), let db = try? SQLite(path: url.path) else { return }
        forget(account, in: db)
    }

    /// Empties a cache written with the other encryption setting, so turning encryption on leaves nothing readable behind.
    public static func clear(at url: URL, unlessEncrypted encrypt: Bool) {
        guard FileManager.default.fileExists(atPath: url.path), let db = try? SQLite(path: url.path),
              let mode = (try? db.query("SELECT value FROM meta WHERE key='mode'"))?.first?.first?.text,
              mode != Self.mode(encrypt) else { return }
        try? wipe(db)
    }

    private static func mode(_ encrypt: Bool) -> String { encrypt ? "aesgcm-lzfse" : "lzfse" }

    /// Housekeeping that doesn't need the key: for `post cache clear` while the app may be running.
    public static func clear(at url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let db = try SQLite(path: url.path)
        try wipe(db)
    }

    public static func stats(at url: URL) -> Stats? {
        guard FileManager.default.fileExists(atPath: url.path), let db = try? SQLite(path: url.path) else { return nil }
        func count(_ t: String) -> Int { Int((try? db.query("SELECT count(*) FROM \(t)"))?.first?.first?.int ?? 0) }
        return Stats(bytes: diskBytes(url), threads: count("threads"), messages: count("messages"), files: count("files"), path: url.path)
    }

    static func wipe(_ db: SQLite) throws {
        try db.exec("""
        DELETE FROM threads; DELETE FROM lists; DELETE FROM messages; DELETE FROM labels; DELETE FROM files;
        DELETE FROM meta WHERE key != 'mode';
        """)
        try db.exec("PRAGMA wal_checkpoint(TRUNCATE); VACUUM;")
    }

    static func diskBytes(_ url: URL) -> Int64 {
        [url.path, url.path + "-wal", url.path + "-shm"].reduce(0) { sum, p in
            sum + ((try? FileManager.default.attributesOfItem(atPath: p)[.size] as? Int64) ?? 0)
        }
    }

    private func trimSoon() {
        guard Date().timeIntervalSince(lastTrim) > 20 else { return }
        lastTrim = Date()
        trim()
    }

    /// Drops the least recently used messages and files until the cache is under 90% of its limit.
    func trim() {
        var size = Self.diskBytes(url)
        guard size > maxBytes else { return }
        let target = maxBytes * 9 / 10
        var rounds = 0
        while size > target && rounds < 50 {
            rounds += 1
            try? db.exec("""
            DELETE FROM files WHERE rowid IN (SELECT rowid FROM files ORDER BY used LIMIT 50);
            DELETE FROM messages WHERE rowid IN (SELECT rowid FROM messages ORDER BY used LIMIT 200);
            PRAGMA incremental_vacuum;
            PRAGMA wal_checkpoint(TRUNCATE);
            """)
            let next = Self.diskBytes(url)
            if next >= size { break }
            size = next
        }
        Self.log.debug("trimmed cache to \(size) bytes")
    }

    private func touch(_ table: String, account: String, ids: [String]) {
        guard !ids.isEmpty else { return }
        let now = Int64(Date().timeIntervalSince1970)
        for chunk in ids.chunked(500) {
            _ = try? db.query("UPDATE \(table) SET used = ? WHERE account = ? AND id IN (\(placeholders(chunk.count)))",
                          [.int(now), .text(account)] + chunk.map { .text($0) })
        }
    }

    private func touchFile(account: String, message: String, part: String) {
        _ = try? db.query("UPDATE files SET used = ? WHERE account = ? AND message = ? AND part = ?",
                      [.int(Int64(Date().timeIntervalSince1970)), .text(account), .text(message), .text(part)])
    }

    // MARK: sealing

    private func seal<T: Encodable>(_ value: T) -> Data? {
        guard let json = try? JSONEncoder().encode(value) else { return nil }
        return sealRaw(json)
    }

    private func open<T: Decodable>(_ data: Data) -> T? {
        guard let raw = openRaw(data) else { return nil }
        return try? JSONDecoder().decode(T.self, from: raw)
    }

    private func sealRaw(_ data: Data) -> Data? {
        guard let packed = try? (data as NSData).compressed(using: .lzfse) as Data else { return nil }
        guard let key else { return packed }
        return try? AES.GCM.seal(packed, using: key).combined
    }

    /// A row that won't open (written with an old key) is just a miss.
    private func openRaw(_ data: Data) -> Data? {
        var packed = data
        if let key {
            guard let box = try? AES.GCM.SealedBox(combined: data), let plain = try? AES.GCM.open(box, using: key) else { return nil }
            packed = plain
        }
        return try? (packed as NSData).decompressed(using: .lzfse) as Data
    }

    static let keyName = "cache-key"

    static func loadKey() -> SymmetricKey? {
        Keychain.get(keyName).flatMap { $0.count == 32 ? SymmetricKey(data: $0) : nil }
    }

    static func newKey() -> SymmetricKey {
        let k = SymmetricKey(size: .bits256)
        try? Keychain.set(k.withUnsafeBytes { Data($0) }, for: keyName)
        return k
    }

    private func placeholders(_ n: Int) -> String { Array(repeating: "?", count: n).joined(separator: ",") }
}

extension Array {
    func chunked(_ size: Int) -> [ArraySlice<Element>] {
        stride(from: 0, to: count, by: size).map { self[$0..<Swift.min($0 + size, count)] }
    }
}
