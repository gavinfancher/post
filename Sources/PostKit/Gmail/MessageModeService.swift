import Foundation

/// One email per row instead of one conversation per row.
///
/// Wraps a `MailService` so that each "thread" it hands out is a single message: listing lists messages,
/// a "thread" id is a message id, and archiving, moving, starring or trashing one changes just that
/// email. Everything above it (the list, the cache, sync, the open view) works unchanged, because to it
/// a one-message thread is still a thread.
///
/// Gmail's real conversation id stays on each message as `conversationId`, so a reply still lands in
/// the right conversation in Gmail.
public final class MessageModeService: MailService, @unchecked Sendable {
    public let base: MailService
    public init(_ base: MailService) { self.base = base }

    // Gmail's message list carries no history id, so without one every reload would fetch every row
    // again. Instead each message gets a version, raised whenever history says it changed; a row whose
    // version matches its cached one isn't fetched. The launch stamp makes the first list of a run
    // fetch everything once, since nothing here was watching while post was closed.
    private let lock = NSLock()
    private var versions: [String: Int] = [:]
    private var generation = String(Int(Date().timeIntervalSince1970))

    private func version(_ id: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return "\(generation).\(versions[id] ?? 0)"
    }

    private func bump(_ ids: some Sequence<String>) {
        lock.lock(); defer { lock.unlock() }
        for id in ids { versions[id, default: 0] += 1 }
    }

    private func bumpAll() {
        lock.lock(); defer { lock.unlock() }
        generation += "+"
    }

    /// The message as a one-message thread of its own.
    static func single(_ m: GmailMessage) -> GmailMessage {
        var m = m
        if m.conversationId == nil { m.conversationId = m.threadId }
        m.threadId = m.id
        return m
    }

    public func profile() async throws -> GmailProfile { try await base.profile() }
    public func labelList() async throws -> [GmailLabel] { try await base.labelList() }
    public func label(id: String) async throws -> GmailLabel { try await base.label(id: id) }
    public func createLabel(name: String) async throws -> GmailLabel { try await base.createLabel(name: name) }
    public func renameLabel(id: String, name: String) async throws -> GmailLabel { try await base.renameLabel(id: id, name: name) }
    public func deleteLabel(id: String) async throws { try await base.deleteLabel(id: id) }
    public func filters() async throws -> [GmailFilter] { try await base.filters() }
    public func createFilter(_ filter: GmailFilter) async throws -> GmailFilter { try await base.createFilter(filter) }
    public func deleteFilter(id: String) async throws { try await base.deleteFilter(id: id) }

    public func listThreads(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailThreadList {
        let l = try await base.listMessages(labelIds: labelIds, query: query, pageToken: pageToken, max: max)
        return GmailThreadList(threads: (l.messages ?? []).map { GmailThreadRef(id: $0.id, historyId: version($0.id)) },
                               nextPageToken: l.nextPageToken, resultSizeEstimate: l.resultSizeEstimate)
    }

    public func thread(id: String, format: ThreadFormat) async throws -> GmailThread {
        let m = Self.single(try await base.message(id: id, full: format == .full))
        return GmailThread(id: id, snippet: m.snippet, historyId: version(id), messages: [m])
    }

    public func message(id: String, full: Bool) async throws -> GmailMessage {
        Self.single(try await base.message(id: id, full: full))
    }

    public func rawMessage(id: String) async throws -> Data { try await base.rawMessage(id: id) }
    public func modifyThread(id: String, add: [String], remove: [String]) async throws {
        try await base.modifyMessage(id: id, add: add, remove: remove); bump([id])
    }
    public func trashThread(id: String) async throws { try await base.trashMessage(id: id); bump([id]) }
    public func untrashThread(id: String) async throws { try await base.untrashMessage(id: id); bump([id]) }

    // Sending and drafts keep Gmail's real conversation ids: replies thread by them.
    public func send(raw: Data, threadId: String?) async throws -> GmailMessage { try await base.send(raw: raw, threadId: threadId) }
    public func drafts() async throws -> [GmailDraft] { try await base.drafts() }
    public func saveDraft(id: String?, raw: Data, threadId: String?) async throws -> GmailDraft { try await base.saveDraft(id: id, raw: raw, threadId: threadId) }
    public func deleteDraft(id: String) async throws { try await base.deleteDraft(id: id) }
    public func attachment(messageId: String, id: String) async throws -> Data { try await base.attachment(messageId: messageId, id: id) }

    public func history(since: String) async throws -> HistoryDelta {
        var d = try await base.history(since: since)
        d.touchedThreads = d.touchedMessages // each message is its own row
        if d.reset { bumpAll() } else { bump(d.touchedMessages) }
        return d
    }

    public func listMessages(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailMessageList {
        try await base.listMessages(labelIds: labelIds, query: query, pageToken: pageToken, max: max)
    }
    public func modifyMessage(id: String, add: [String], remove: [String]) async throws { try await base.modifyMessage(id: id, add: add, remove: remove) }
    public func trashMessage(id: String) async throws { try await base.trashMessage(id: id) }
    public func untrashMessage(id: String) async throws { try await base.untrashMessage(id: id) }
}
