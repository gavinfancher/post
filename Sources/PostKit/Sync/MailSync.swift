import Foundation

/// The rules for keeping the cache and Gmail in step, with no UI in them, so they can be tested
/// against the demo mailbox with every request counted.
///
/// - A list page costs one `threads.list`, plus one metadata `threads.get` per thread whose
///   historyId moved since it was cached (or that isn't cached).
/// - A cached thread costs one `format=minimal` `threads.get`, plus a `messages.get` per new
///   message (or one full `threads.get` when more than `wholeThreadAfter` are new).
public enum MailSync {
    public struct Page: Sendable {
        public var rows: [ThreadSummary]
        public var nextPageToken: String?
        /// Rows that came from Gmail this time (not the cache).
        public var fetched: [ThreadSummary]
    }

    /// One page of a mailbox for one account. Pass `listKey` to remember it as that box's
    /// first page (its first `keep` rows, when the page is a longer one).
    public static func page(_ s: MailService, cache: MailCache?, account: String, labelIds: [String], query: String?,
                            pageToken: String?, pageSize: Int, concurrency: Int, listKey: String?, keep: Int? = nil) async throws -> Page {
        let list = try await s.listThreads(labelIds: labelIds, query: query, pageToken: pageToken, max: pageSize)
        let refs = list.threads ?? []
        let known = await cache?.summaries(account: account, ids: refs.map(\.id)) ?? [:]
        let stale = refs.filter { r in
            guard let k = known[r.id], let h = r.historyId else { return true }
            return k.history != h
        }
        let fetched = await boundedMap(stale, limit: concurrency) { ref -> (ThreadSummary, String?)? in
            guard let t = try? await s.thread(id: ref.id, format: .metadata),
                  let sum = MessageParser.summary(t, accountId: account) else { return nil }
            return (sum, t.historyId ?? ref.historyId)
        }
        let fresh = fetched.compactMap { $0 }
        let byId = Dictionary(fresh.map { ($0.0.key.threadId, $0.0) }, uniquingKeysWith: { a, _ in a })
        // A thread whose fetch failed keeps its cached row rather than vanishing from the list.
        let rows = refs.compactMap { byId[$0.id] ?? known[$0.id]?.summary }
        if let cache {
            await cache.putSummaries(account: account, fresh)
            if let listKey { await cache.putList(account: account, key: listKey, ids: rows.prefix(keep ?? rows.count).map(\.key.threadId)) }
        }
        return Page(rows: rows, nextPageToken: list.nextPageToken, fetched: fresh.map(\.0))
    }

    public static let wholeThreadAfter = 3

    /// A whole thread, downloaded and cached.
    public static func wholeThread(_ s: MailService, cache: MailCache?, account: String, id: String) async throws -> [GmailMessage] {
        let t = try await s.thread(id: id, format: .full)
        let msgs = t.messages ?? []
        await cache?.putMessages(account: account, msgs)
        return msgs
    }

    /// Cached messages brought up to date: today's labels from a minimal fetch, plus any messages that
    /// arrived (or were cached incompletely) since. Messages deleted in Gmail drop out.
    public static func validate(_ s: MailService, cache: MailCache?, account: String, id: String,
                                cached: [GmailMessage], concurrency: Int) async throws -> [GmailMessage] {
        let t = try await s.thread(id: id, format: .minimal)
        let current = t.messages ?? []
        let have = Dictionary(cached.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let missing = current.filter { have[$0.id] == nil }.map(\.id)
        var got: [String: GmailMessage] = [:]
        if missing.count > wholeThreadAfter {
            for m in try await wholeThread(s, cache: cache, account: account, id: id) { got[m.id] = m }
        } else if !missing.isEmpty {
            let fetched = await boundedMap(missing, limit: concurrency) { mid in try? await s.message(id: mid, full: true) }
            let ok = fetched.compactMap { $0 }
            if ok.count != missing.count { return try await wholeThread(s, cache: cache, account: account, id: id) }
            await cache?.putMessages(account: account, ok)
            for m in ok { got[m.id] = m }
        }
        let gone = Set(have.keys).subtracting(current.map(\.id))
        if !gone.isEmpty { await cache?.removeMessages(account: account, ids: Array(gone)) }
        return current.compactMap { slim in
            guard var m = got[slim.id] ?? have[slim.id] else { return nil }
            m.labelIds = slim.labelIds
            return m
        }
    }

    /// A thread for reading: the cache when it has it (validated), otherwise downloaded.
    public static func thread(_ s: MailService, cache: MailCache?, account: String, id: String, concurrency: Int) async throws -> [GmailMessage] {
        let cached = await cache?.messages(account: account, thread: id) ?? []
        if cached.isEmpty { return try await wholeThread(s, cache: cache, account: account, id: id) }
        return try await validate(s, cache: cache, account: account, id: id, cached: cached, concurrency: concurrency)
    }

    /// Unread emails (or conversations, when grouped) anywhere but Spam and Trash, counted from ids
    /// (Gmail keeps per-folder counts only). Stops at `cap`.
    /// The mail post calls unread: anywhere but Spam and Trash (the Unread box and the Dock badge).
    public static let unreadQuery = "is:unread -in:spam -in:trash"

    public static func unreadCount(_ s: MailService, cap: Int) async throws -> Int {
        var n = 0
        var token: String?
        repeat {
            let page = try await s.listThreads(labelIds: [], query: unreadQuery, pageToken: token, max: 500)
            n += page.threads?.count ?? 0
            token = page.nextPageToken
        } while token != nil && n < cap
        return min(n, cap)
    }
}
