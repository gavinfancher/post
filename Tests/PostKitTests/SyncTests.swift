import Foundation
import Testing
@testable import PostKit

/// Wraps a mail service and counts every call, by kind.
actor Counter {
    var calls: [String: Int] = [:]
    func hit(_ k: String) { calls[k, default: 0] += 1 }
    func reset() { calls = [:] }
    func get(_ k: String) -> Int { calls[k] ?? 0 }
    var total: Int { calls.values.reduce(0, +) }
}

final class CountingService: MailService, @unchecked Sendable {
    let inner: MailService
    let counter = Counter()
    init(_ inner: MailService) { self.inner = inner }
    func c(_ k: String) async { await counter.hit(k) }

    func profile() async throws -> GmailProfile { await c("profile"); return try await inner.profile() }
    func labelList() async throws -> [GmailLabel] { await c("labels.list"); return try await inner.labelList() }
    func label(id: String) async throws -> GmailLabel { await c("labels.get"); return try await inner.label(id: id) }
    func createLabel(name: String) async throws -> GmailLabel { await c("labels.create"); return try await inner.createLabel(name: name) }
    func renameLabel(id: String, name: String) async throws -> GmailLabel { await c("labels.patch"); return try await inner.renameLabel(id: id, name: name) }
    func deleteLabel(id: String) async throws { await c("labels.delete"); try await inner.deleteLabel(id: id) }
    func filters() async throws -> [GmailFilter] { await c("filters.list"); return try await inner.filters() }
    func createFilter(_ f: GmailFilter) async throws -> GmailFilter { await c("filters.create"); return try await inner.createFilter(f) }
    func deleteFilter(id: String) async throws { await c("filters.delete"); try await inner.deleteFilter(id: id) }
    func listThreads(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailThreadList {
        await c("threads.list"); return try await inner.listThreads(labelIds: labelIds, query: query, pageToken: pageToken, max: max)
    }
    func thread(id: String, format: ThreadFormat) async throws -> GmailThread {
        await c("threads.get." + format.rawValue); return try await inner.thread(id: id, format: format)
    }
    func message(id: String, full: Bool) async throws -> GmailMessage { await c("messages.get"); return try await inner.message(id: id, full: full) }
    func rawMessage(id: String) async throws -> Data { await c("messages.raw"); return try await inner.rawMessage(id: id) }
    func modifyThread(id: String, add: [String], remove: [String]) async throws { await c("modify"); try await inner.modifyThread(id: id, add: add, remove: remove) }
    func trashThread(id: String) async throws { await c("trash"); try await inner.trashThread(id: id) }
    func untrashThread(id: String) async throws { await c("untrash"); try await inner.untrashThread(id: id) }
    func listMessages(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailMessageList {
        await c("messages.list"); return try await inner.listMessages(labelIds: labelIds, query: query, pageToken: pageToken, max: max)
    }
    func modifyMessage(id: String, add: [String], remove: [String]) async throws { await c("messages.modify"); try await inner.modifyMessage(id: id, add: add, remove: remove) }
    func trashMessage(id: String) async throws { await c("messages.trash"); try await inner.trashMessage(id: id) }
    func untrashMessage(id: String) async throws { await c("messages.untrash"); try await inner.untrashMessage(id: id) }
    func send(raw: Data, threadId: String?) async throws -> GmailMessage { await c("send"); return try await inner.send(raw: raw, threadId: threadId) }
    func drafts() async throws -> [GmailDraft] { await c("drafts.list"); return try await inner.drafts() }
    func saveDraft(id: String?, raw: Data, threadId: String?) async throws -> GmailDraft { await c("drafts.save"); return try await inner.saveDraft(id: id, raw: raw, threadId: threadId) }
    func deleteDraft(id: String) async throws { await c("drafts.delete"); try await inner.deleteDraft(id: id) }
    func attachment(messageId: String, id: String) async throws -> Data { await c("attachment"); return try await inner.attachment(messageId: messageId, id: id) }
    func history(since: String) async throws -> HistoryDelta { await c("history"); return try await inner.history(since: since) }
}

@Suite(.serialized) struct SyncTests {
    let me = "me@example.com"

    func setup() throws -> (DemoMailService, CountingService, MailCache, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("post-sync-\(UUID().uuidString)/mail.sqlite")
        let demo = DemoMailService(email: me, seed: .personal)
        let cache = try MailCache(url: url, config: Config.Cache(), ephemeralKey: true)
        return (demo, CountingService(demo), cache, url)
    }

    func inbox(_ s: MailService, _ cache: MailCache?) async throws -> MailSync.Page {
        try await MailSync.page(s, cache: cache, account: me, labelIds: ["INBOX"], query: nil, pageToken: nil,
                                pageSize: 40, concurrency: 4, listKey: "box:inbox")
    }

    @Test func coldThenWarmList() async throws {
        let (_, s, cache, url) = try setup()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let cold = try await inbox(s, cache)
        let n = cold.rows.count
        #expect(n >= 6)
        #expect(await s.counter.get("threads.get.metadata") == n) // cold: every row fetched once

        await s.counter.reset()
        let warm = try await inbox(s, cache)
        #expect(warm.rows.map(\.key) == cold.rows.map(\.key))
        #expect(await s.counter.total == 1) // warm and unchanged: just the list
        #expect(warm.fetched.isEmpty)

        // The cached first page is there to paint before any request.
        #expect(await cache.cachedPage(account: me, key: "box:inbox")?.map(\.key) == cold.rows.map(\.key))
    }

    func row(_ account: String, daysAgo: Double) -> ThreadSummary {
        ThreadSummary(key: ThreadKey(accountId: account, threadId: "\(account)\(daysAgo)"), subject: "", snippet: "",
                      date: Date(timeIntervalSince1970: 1_800_000_000 - daysAgo * 86_400), senders: [], recipients: [],
                      messageCount: 1, labelIds: [], hasAttachments: false, hasDraft: false)
    }

    @Test func mergedListNeverHasAHoleInIt() {
        // A busy account loaded back 3 days, with more to come; a quiet one back 200, also with more.
        let busy = [0, 1, 2, 3].map { row("busy", daysAgo: $0) }, quiet = [2.5, 90, 200].map { row("quiet", daysAgo: $0) }
        var ends = ["busy": busy.last!.date, "quiet": quiet.last!.date]
        var m = MailSync.merge(quiet + busy, ends: ends)
        #expect(m.shown.map(\.key.threadId) == ["busy0.0", "busy1.0", "busy2.0", "quiet2.5", "busy3.0"])
        #expect(m.waiting.map(\.key.threadId) == ["quiet90.0", "quiet200.0"])
        #expect(MailSync.behind(ends) == ["busy"]) // only the one holding the list back loads next

        ends["busy"] = nil // it has no more: now the quiet one's older mail can follow
        m = MailSync.merge(quiet + busy, ends: ends)
        #expect(m.shown.count == 7 && m.waiting.isEmpty)
        #expect(MailSync.merge(quiet + busy, ends: [:]).waiting.isEmpty)
        #expect(MailSync.behind([:]).isEmpty)
    }

    @Test(arguments: [false, true]) func loadsAheadOnceAndPicksUpWhereItStopped(oneRowPerEmail: Bool) async throws {
        let (_, s, cache, url) = try setup()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service: MailService = oneRowPerEmail ? MessageModeService(s) : s
        let get = oneRowPerEmail ? "messages.get" : "threads.get.full"
        func load(_ since: Date) async throws -> MailSync.Download {
            try await MailSync.download(service, cache: cache, account: me, since: since, concurrency: 3,
                                        rowsNeverChange: oneRowPerEmail) { _ in }
        }
        let recent = try await load(Date().addingTimeInterval(-86_400))
        #expect(recent.complete && recent.done > 0)
        #expect(await s.counter.get(get) == recent.total)

        await s.counter.reset()
        let all = try await load(.distantPast)
        #expect(all.complete && all.total > recent.total)
        #expect(await s.counter.get(get) == all.total - recent.total) // only what wasn't there

        await s.counter.reset()
        #expect(try await load(.distantPast).complete)
        #expect(await s.counter.total == 1) // nothing missing: just the list
        #expect(await cache.stats().threads == all.total)
    }

    @Test func loadingAheadStopsBeforeTheCacheIsFull() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("post-sync-\(UUID().uuidString)/mail.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var cfg = Config.Cache()
        cfg.maxSizeMB = 0
        let cache = try MailCache(url: url, config: cfg, ephemeralKey: true)
        let d = try await MailSync.download(DemoMailService(email: me, seed: .personal), cache: cache, account: me,
                                            since: .distantPast, concurrency: 3, rowsNeverChange: false) { _ in }
        #expect(d.full && !d.complete && d.done == 0)
    }

    @Test func aLongRefreshStillKeepsAShortFirstPage() async throws {
        let (_, s, cache, url) = try setup()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let long = try await MailSync.page(s, cache: cache, account: me, labelIds: ["INBOX"], query: nil, pageToken: nil,
                                           pageSize: 40, concurrency: 4, listKey: "box:inbox", keep: 3)
        #expect(long.rows.count > 3)
        #expect(await cache.cachedPage(account: me, key: "box:inbox")?.map(\.key) == long.rows.prefix(3).map(\.key))
    }

    @Test func onlyChangedThreadsRefetch() async throws {
        let (demo, s, cache, url) = try setup()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let cold = try await inbox(s, cache)
        let target = cold.rows[1].key.threadId
        try await demo.modifyThread(id: target, add: ["STARRED"], remove: [])

        await s.counter.reset()
        let warm = try await inbox(s, cache)
        #expect(await s.counter.get("threads.get.metadata") == 1)
        #expect(warm.fetched.map(\.key.threadId) == [target])
        #expect(warm.rows.first { $0.key.threadId == target }?.isStarred == true)

        // Archiving drops it from the inbox, with no extra fetches for the rest.
        try await demo.modifyThread(id: target, add: [], remove: ["INBOX"])
        await s.counter.reset()
        let after = try await inbox(s, cache)
        #expect(!after.rows.contains { $0.key.threadId == target })
        #expect(await s.counter.total == 1)
    }

    @Test func withoutCacheEveryRowIsFetched() async throws {
        let demo = DemoMailService(email: me, seed: .personal)
        let s = CountingService(demo)
        let a = try await inbox(s, nil)
        _ = try await inbox(s, nil)
        #expect(await s.counter.get("threads.get.metadata") == a.rows.count * 2)
    }

    @Test func threadOpensFromCacheAndFetchesOnlyNewMessages() async throws {
        let (demo, s, cache, url) = try setup()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let first = try await MailSync.thread(s, cache: cache, account: me, id: "tp3", concurrency: 4)
        #expect(first.count == 3)
        #expect(await s.counter.get("threads.get.full") == 1)

        await s.counter.reset()
        let again = try await MailSync.thread(s, cache: cache, account: me, id: "tp3", concurrency: 4)
        #expect(again.map(\.id) == first.map(\.id))
        #expect(await s.counter.calls == ["threads.get.minimal": 1]) // no bodies downloaded again

        // Labels come from Gmail, never from the cache.
        try await demo.modifyThread(id: "tp3", add: [], remove: ["UNREAD"])
        let read = try await MailSync.thread(s, cache: cache, account: me, id: "tp3", concurrency: 4)
        #expect(read.allSatisfy { !($0.labelIds ?? []).contains("UNREAD") })

        // A reply arrives: one message fetched, not the thread.
        let raw = MessageBuilder.build(OutgoingMessage(from: MailAddress(email: me), to: [MailAddress(email: "sam@example.net")],
                                                       subject: "Re: Saturday hike?", body: "see you there"))
        _ = try await demo.send(raw: raw, threadId: "tp3")
        await s.counter.reset()
        let grown = try await MailSync.thread(s, cache: cache, account: me, id: "tp3", concurrency: 4)
        #expect(grown.count == 4)
        #expect(await s.counter.calls == ["threads.get.minimal": 1, "messages.get": 1])
        #expect(grown.last.map { MessageParser.parse($0, accountId: me).text } == "see you there")
    }

    @Test func manyNewMessagesFetchTheWholeThread() async throws {
        let (demo, s, cache, url) = try setup()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        _ = try await MailSync.thread(s, cache: cache, account: me, id: "tp3", concurrency: 4)
        for i in 0..<(MailSync.wholeThreadAfter + 1) {
            let raw = MessageBuilder.build(OutgoingMessage(from: MailAddress(email: me), to: [MailAddress(email: "x@y.z")], subject: "Re", body: "\(i)"))
            _ = try await demo.send(raw: raw, threadId: "tp3")
        }
        await s.counter.reset()
        let t = try await MailSync.thread(s, cache: cache, account: me, id: "tp3", concurrency: 4)
        #expect(t.count == 3 + MailSync.wholeThreadAfter + 1)
        #expect(await s.counter.calls == ["threads.get.minimal": 1, "threads.get.full": 1])
    }

    @Test func messagesDeletedInGmailLeaveTheCache() async throws {
        let (demo, s, cache, url) = try setup()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let first = try await MailSync.thread(s, cache: cache, account: me, id: "tp3", concurrency: 4)
        await demo.purge(messageId: first[0].id)
        let after = try await MailSync.thread(s, cache: cache, account: me, id: "tp3", concurrency: 4)
        #expect(after.count == 2)
        #expect(await cache.messages(account: me, thread: "tp3").count == 2)
        let d = try await demo.history(since: "0")
        #expect(d.touchedThreads.contains("tp3"))
    }

    @Test func clearedCacheIsJustAMiss() async throws {
        let (_, s, cache, url) = try setup()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let cold = try await inbox(s, cache)
        await cache.clear()
        await s.counter.reset()
        let again = try await inbox(s, cache)
        #expect(again.rows.map(\.key) == cold.rows.map(\.key))
        #expect(await s.counter.get("threads.get.metadata") == cold.rows.count)
    }

    @Test func labelRefreshFetchesOnlyWhatsAsked() async throws {
        let demo = DemoMailService(email: me, seed: .personal)
        let s = CountingService(demo)
        let all = try await s.labels(concurrency: 4)
        #expect(await s.counter.get("labels.get") == all.count)
        await s.counter.reset()
        let some = try await s.labels(only: ["INBOX", "UNREAD"], previous: all, concurrency: 4)
        #expect(await s.counter.calls == ["labels.get": 2]) // no list request either
        #expect(some.map(\.id) == all.map(\.id))
        await s.counter.reset()
        _ = try await s.labels(only: ["Label_doesnt_exist"], previous: all, concurrency: 4)
        #expect(await s.counter.total == 0)
    }

    @Test func pagingCoversEverythingOnce() async throws {
        let (_, s, cache, url) = try setup()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var seen: [String] = []
        var token: String?
        var pages = 0
        repeat {
            let p = try await MailSync.page(s, cache: cache, account: me, labelIds: [], query: nil, pageToken: token,
                                            pageSize: 3, concurrency: 2, listKey: token == nil ? "box:all" : nil)
            seen += p.rows.map(\.key.threadId)
            token = p.nextPageToken
            pages += 1
        } while token != nil && pages < 50
        #expect(Set(seen).count == seen.count) // no duplicates across pages
        #expect(seen.count >= 10)
        #expect(await cache.list(account: me, key: "box:all")?.count == 3) // only the first page is remembered
    }
}
