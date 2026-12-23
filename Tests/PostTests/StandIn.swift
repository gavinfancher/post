import AppKit
import Foundation
import Testing
@testable import Post
@testable import PostKit

/// A Gmail account made of the demo's mail, that can be told to fail, or to take its time.
final class StandIn: MailService, @unchecked Sendable {
    let base: DemoMailService
    private let lock = NSLock()
    private var plan: @Sendable (_ call: String, _ id: String) async throws -> Void = { _, _ in }
    private var log: [String] = []

    init(_ email: String = "me@x.example", seed: DemoMailService.Seed = .personal) { base = DemoMailService(email: email, seed: seed) }

    /// Runs before every request, with its name and the id it's about. Throw to make the request fail.
    func before(_ plan: @escaping @Sendable (String, String) async throws -> Void) { lock.withLock { self.plan = plan } }
    func works() { before { _, _ in } }
    var calls: [String] { lock.withLock { log } }

    private func ask(_ call: String, _ id: String = "") async throws {
        let p = lock.withLock { log.append(id.isEmpty ? call : "\(call) \(id)"); return plan }
        try await p(call, id)
        try Task.checkCancellation() // like a real request, it stops when what asked for it is cancelled
    }

    func profile() async throws -> GmailProfile { try await ask("profile"); return try await base.profile() }
    func labelList() async throws -> [GmailLabel] { try await ask("labelList"); return try await base.labelList() }
    func label(id: String) async throws -> GmailLabel { try await ask("label", id); return try await base.label(id: id) }
    func createLabel(name: String) async throws -> GmailLabel { try await ask("createLabel", name); return try await base.createLabel(name: name) }
    func renameLabel(id: String, name: String) async throws -> GmailLabel { try await ask("renameLabel", id); return try await base.renameLabel(id: id, name: name) }
    func deleteLabel(id: String) async throws { try await ask("deleteLabel", id); try await base.deleteLabel(id: id) }
    func filters() async throws -> [GmailFilter] { try await ask("filters"); return try await base.filters() }
    func createFilter(_ f: GmailFilter) async throws -> GmailFilter { try await ask("createFilter"); return try await base.createFilter(f) }
    func deleteFilter(id: String) async throws { try await ask("deleteFilter", id); try await base.deleteFilter(id: id) }
    func listThreads(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailThreadList {
        try await ask("list", labelIds.first ?? query ?? ""); return try await base.listThreads(labelIds: labelIds, query: query, pageToken: pageToken, max: max)
    }
    func listMessages(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailMessageList {
        let l = try await base.listMessages(labelIds: labelIds, query: query, pageToken: pageToken, max: max)
        try await ask("list", labelIds.first ?? query ?? ""); return l // the answer is already on its way back
    }
    func thread(id: String, format: ThreadFormat) async throws -> GmailThread { try await ask("get", id); return try await base.thread(id: id, format: format) }
    func message(id: String, full: Bool) async throws -> GmailMessage { try await ask("get", id); return try await base.message(id: id, full: full) }
    func rawMessage(id: String) async throws -> Data { try await ask("raw", id); return try await base.rawMessage(id: id) }
    func modifyThread(id: String, add: [String], remove: [String]) async throws { try await ask("modify", id); try await base.modifyThread(id: id, add: add, remove: remove) }
    func modifyMessage(id: String, add: [String], remove: [String]) async throws { try await ask("modify", id); try await base.modifyMessage(id: id, add: add, remove: remove) }
    func trashThread(id: String) async throws { try await ask("trash", id); try await base.trashThread(id: id) }
    func untrashThread(id: String) async throws { try await ask("untrash", id); try await base.untrashThread(id: id) }
    func trashMessage(id: String) async throws { try await ask("trash", id); try await base.trashMessage(id: id) }
    func untrashMessage(id: String) async throws { try await ask("untrash", id); try await base.untrashMessage(id: id) }
    func send(raw: Data, threadId: String?) async throws -> GmailMessage { try await ask("send"); return try await base.send(raw: raw, threadId: threadId) }
    func drafts() async throws -> [GmailDraft] { try await ask("drafts"); return try await base.drafts() }
    func saveDraft(id: String?, raw: Data, threadId: String?) async throws -> GmailDraft { try await ask("saveDraft"); return try await base.saveDraft(id: id, raw: raw, threadId: threadId) }
    func deleteDraft(id: String) async throws { try await ask("deleteDraft", id); try await base.deleteDraft(id: id) }
    func attachment(messageId: String, id: String) async throws -> Data { try await ask("attachment", id); return try await base.attachment(messageId: messageId, id: id) }
    func history(since: String) async throws -> HistoryDelta { try await ask("history", since); return try await base.history(since: since) }

    func labels(of id: String) async -> Set<String> { Set((try? await base.message(id: id, full: false))?.labelIds ?? []) }
    func unread() async -> Int { (try? await base.listMessages(labelIds: [], query: "is:unread", pageToken: nil, max: 500))?.messages?.count ?? -1 }
}

struct Refused: Error {}
let offline = URLError(.notConnectedToInternet)

func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

/// Waits for something to become true; a few seconds at most.
@MainActor @discardableResult
func until(_ what: String = "", _ done: () async -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(5)
    while Date() < end { if await done() { return true }; await pause(0.02) }
    if !what.isEmpty { Issue.record("never happened: \(what)") }
    return false
}

/// Emptied at the start of each run.
private let scratch: URL = {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("post-tests")
    try? FileManager.default.removeItem(at: u)
    return u
}()

/// The app itself, on stand-in accounts, with settings and a cache of its own in a temporary folder.
/// Nothing here reads your settings, keychain or mail.
@MainActor
func app(_ accounts: StandIn..., settings: (inout Config) -> Void = { _ in }) async throws -> AppModel {
    _ = NSApplication.shared
    let dir = scratch.appendingPathComponent(UUID().uuidString)
    var c = Config()
    c.notifications.enabled = false
    c.notifications.dockBadge = false
    c.cache.loadDays = 0
    c.cache.prefetch = 0
    c.sending.undoSendSeconds = 0
    settings(&c)
    let url = dir.appendingPathComponent("settings/config.json")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try ConfigFile.encode(c).write(to: url)
    let m = AppModel(prefs: Preferences(readOnly: true, url: url), cacheDirectory: dir.appendingPathComponent("cache"))
    await m.start(accounts: accounts.map { s in
        var a = Config.Account(email: s.base.email, color: "coral")
        a.rulesImported = true
        return a
    }, services: accounts)
    return m
}
