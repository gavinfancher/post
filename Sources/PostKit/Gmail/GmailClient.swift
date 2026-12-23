import Foundation
import os

/// Everything the app needs from a mailbox. `GmailClient` talks to Google; `DemoMailService` is made-up
/// mail kept in memory, for trying post out and for working on the UI.
public protocol MailService: Sendable {
    func profile() async throws -> GmailProfile
    /// Every label, without counts (one request).
    func labelList() async throws -> [GmailLabel]
    /// One label with its counts.
    func label(id: String) async throws -> GmailLabel
    func createLabel(name: String) async throws -> GmailLabel
    /// Renames one label. Gmail doesn't carry nested labels along: rename those one by one too.
    func renameLabel(id: String, name: String) async throws -> GmailLabel
    /// Deletes one label. Its mail stays (in All Mail, and any other labels it has); only the label goes.
    func deleteLabel(id: String) async throws
    /// Gmail's filters (settings scope). Gmail can't edit one: delete and make it again.
    func filters() async throws -> [GmailFilter]
    func createFilter(_ filter: GmailFilter) async throws -> GmailFilter
    func deleteFilter(id: String) async throws
    func listThreads(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailThreadList
    func thread(id: String, format: ThreadFormat) async throws -> GmailThread
    func message(id: String, full: Bool) async throws -> GmailMessage
    /// The message exactly as it arrived (RFC 5322), for "Show original" and saving as .eml.
    func rawMessage(id: String) async throws -> Data
    func modifyThread(id: String, add: [String], remove: [String]) async throws
    func trashThread(id: String) async throws
    func untrashThread(id: String) async throws
    func send(raw: Data, threadId: String?) async throws -> GmailMessage
    func drafts() async throws -> [GmailDraft]
    func saveDraft(id: String?, raw: Data, threadId: String?) async throws -> GmailDraft
    func deleteDraft(id: String) async throws
    func attachment(messageId: String, id: String) async throws -> Data
    func history(since: String) async throws -> HistoryDelta
    // Single messages, for one-email-per-row mode (MessageModeService).
    func listMessages(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailMessageList
    func modifyMessage(id: String, add: [String], remove: [String]) async throws
    func trashMessage(id: String) async throws
    func untrashMessage(id: String) async throws
}

extension MailService {
    /// Labels with counts: the list, then each label, `concurrency` at a time. Pass `only` to refresh just
    /// some (the ones a change touched) and keep the rest from `previous`.
    public func labels(only: Set<String>? = nil, previous: [GmailLabel] = [], concurrency: Int = 6) async throws -> [GmailLabel] {
        // Just a few counts to update, and the labels themselves are known: skip the list request.
        if let only, !previous.isEmpty {
            let known = Set(previous.map(\.id))
            let need = only.filter(known.contains).sorted()
            let fresh = await boundedMap(need, limit: concurrency) { id in try? await self.label(id: id) }
            var got = [String: GmailLabel]()
            for case let l? in fresh { got[l.id] = l }
            return previous.map { got[$0.id] ?? $0 }
        }
        let list = try await labelList()
        let byId = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let need = list.filter { l in only.map { $0.contains(l.id) } ?? true || byId[l.id] == nil }
        let fresh = await boundedMap(need, limit: concurrency) { l in try? await self.label(id: l.id) }
        var got = [String: GmailLabel]()
        for case let l? in fresh { got[l.id] = l }
        return list.map { got[$0.id] ?? byId[$0.id] ?? $0 }
    }
}

public struct TimedOut: LocalizedError {
    public let seconds: Int
    public var errorDescription: String? { "Gmail didn't confirm it within \(seconds) seconds, so post put it back." }
}

/// Runs `op`, or throws `TimedOut` if it hasn't finished in `seconds` (the request itself is cancelled).
public func withTimeout<T: Sendable>(_ seconds: Int, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { g in
        g.addTask { try await op() }
        g.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            throw TimedOut(seconds: seconds)
        }
        defer { g.cancelAll() }
        return try await g.next()!
    }
}

/// Runs `f` over `items`, at most `limit` at a time, keeping their order.
public func boundedMap<T: Sendable, R: Sendable>(_ items: [T], limit: Int, _ f: @escaping @Sendable (T) async -> R) async -> [R] {
    guard !items.isEmpty else { return [] }
    return await withTaskGroup(of: (Int, R).self) { g in
        var out = [R?](repeating: nil, count: items.count)
        var next = 0
        while next < min(max(1, limit), items.count) {
            let i = next
            g.addTask { (i, await f(items[i])) }
            next += 1
        }
        while let (i, r) = await g.next() {
            out[i] = r
            if next < items.count {
                let j = next
                g.addTask { (j, await f(items[j])) }
                next += 1
            }
        }
        return out.map { $0! }
    }
}

public enum GmailError: LocalizedError {
    case http(Int, String)
    case badResponse
    case offline
    /// The connection or Gmail failed after something was sent that must not be sent twice.
    case unconfirmed

    public var errorDescription: String? {
        switch self {
        case .http(let code, let msg):
            switch code {
            case 400 where msg.contains("invalid_grant"), 401:
                return "Google ended post's sign-in for this account. Sign in again."
            case 403: return msg.isEmpty ? "Google refused that request (403)." : msg
            case 404: return "That isn't in Gmail any more."
            case 429: return "Gmail asked post to slow down. Try again in a minute."
            default: return msg.isEmpty ? "Gmail returned an error (\(code))." : msg
            }
        case .badResponse: return "Gmail sent back something post couldn't read."
        case .offline: return "You're offline. Showing what's cached."
        case .unconfirmed: return "Gmail didn't confirm that, so it may or may not have gone through."
        }
    }

    public var status: Int? { if case .http(let c, _) = self { return c }; return nil }

    /// Google no longer accepts the account's sign-in (expired, revoked, or the password changed).
    public static func isSignInEnded(_ e: Error) -> Bool {
        guard case .http(let code, let msg)? = e as? GmailError else { return false }
        return code == 401 || (code == 400 && msg.contains("invalid_grant"))
    }

    /// post stopped the request itself (a newer one replaced it): not a failure, never shown.
    public static func isCancelled(_ e: Error) -> Bool {
        if e is CancellationError { return true }
        let ns = e as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    public static func isOffline(_ e: Error) -> Bool {
        if case GmailError.offline = e { return true }
        let ns = e as NSError
        return ns.domain == NSURLErrorDomain && [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                                                 NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
                                                 NSURLErrorDNSLookupFailed].contains(ns.code)
    }
}

/// The Gmail REST API, over an ephemeral URLSession: no cookies, no HTTP cache on disk, HTTP/2 so
/// parallel requests share one connection. Every request asks for only the fields post reads.
public final class GmailClient: MailService, @unchecked Sendable {
    let tokens: TokenManager
    let session: URLSession
    static let base = "https://gmail.googleapis.com/gmail/v1/users/me/"
    static let uploadBase = "https://gmail.googleapis.com/upload/gmail/v1/users/me/"
    static let log = Logger(subsystem: "com.gavinfancher.post", category: "gmail")

    // Partial responses: only what post reads.
    static let listFields = "threads(id,historyId),nextPageToken"
    static let metaFields = "id,historyId,messages(id,threadId,labelIds,snippet,internalDate,payload(mimeType,headers))"
    static let minimalFields = "id,historyId,messages(id,threadId,labelIds,historyId,internalDate)"
    static let labelFields = "id,name,type,labelListVisibility,messageListVisibility,threadsTotal,threadsUnread,messagesTotal,messagesUnread,color"
    static let historyFields = "history(id,messagesAdded(message(id,threadId,labelIds)),messagesDeleted(message(id,threadId)),labelsAdded(labelIds,message(id,threadId,labelIds)),labelsRemoved(labelIds,message(id,threadId,labelIds))),historyId,nextPageToken"

    public convenience init(tokens: TokenManager) { self.init(tokens: tokens, protocols: nil) }

    /// `protocols`: stand-ins for the network, for tests.
    init(tokens: TokenManager, protocols: [AnyClass]?) {
        self.tokens = tokens
        let c = URLSessionConfiguration.ephemeral
        if let protocols { c.protocolClasses = protocols }
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpMaximumConnectionsPerHost = 4
        c.timeoutIntervalForRequest = 45
        c.waitsForConnectivity = false
        // Google only gzips API responses for clients whose User-Agent says "gzip".
        c.httpAdditionalHeaders = ["User-Agent": "post/0.2 (gzip)"]
        session = URLSession(configuration: c)
    }

    struct Empty: Decodable {}

    /// `once`: sending or making something. After a server error or a dropped connection it may have worked,
    /// so it isn't tried again (that's how one email gets sent twice). Being told to slow down is safe to retry.
    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil,
                         contentType: String? = nil, base: String = GmailClient.base, once: Bool = false) async throws -> Data {
        var comps = URLComponents(string: base + path)!
        if !query.isEmpty { comps.queryItems = query }
        var attempt = 0
        var forceRefresh = false
        while true {
            attempt += 1
            var req = URLRequest(url: comps.url!)
            req.httpMethod = method
            req.httpBody = body
            req.setValue("Bearer \(try await tokens.accessToken(forceRefresh: forceRefresh))", forHTTPHeaderField: "Authorization")
            if let contentType { req.setValue(contentType, forHTTPHeaderField: "Content-Type") }
            let start = DispatchTime.now()
            let data: Data, resp: URLResponse
            do { (data, resp) = try await session.data(for: req) }
            catch {
                if once, [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost].contains((error as NSError).code) { throw GmailError.unconfirmed }
                if GmailError.isOffline(error) { throw GmailError.offline }
                throw error
            }
            guard let http = resp as? HTTPURLResponse else { throw GmailError.badResponse }
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
            Self.log.debug("\(method, privacy: .public) \(path, privacy: .private) → \(http.statusCode) \(data.count)B \(ms, format: .fixed(precision: 0))ms")
            // Gmail also says "slow down" as a 403.
            let status = http.statusCode == 403 && Self.isRateLimit(data) ? 429 : http.statusCode
            switch status {
            case 200..<300:
                return data
            case 401 where attempt == 1:
                forceRefresh = true
                continue
            case 500... where once:
                throw GmailError.unconfirmed
            case 429, 500, 502, 503, 504:
                if attempt < 4 {
                    let retryAfter = (http.value(forHTTPHeaderField: "Retry-After")).flatMap(Double.init)
                    let wait = retryAfter ?? pow(2.0, Double(attempt - 1)) * 0.7 + Double.random(in: 0...0.3)
                    try await Task.sleep(nanoseconds: UInt64(min(wait, 20) * 1_000_000_000))
                    continue
                }
                fallthrough
            default:
                throw GmailError.http(status, Self.message(from: data))
            }
        }
    }

    private func get<T: Decodable>(_ path: String, _ query: [URLQueryItem] = []) async throws -> T {
        try decode(await request("GET", path, query: query))
    }

    private func send<T: Decodable>(_ method: String, _ path: String, json: [String: Any]) async throws -> T {
        let body = try JSONSerialization.data(withJSONObject: json)
        return try decode(await request(method, path, body: body, contentType: "application/json", once: method == "POST"))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data.isEmpty ? Data("{}".utf8) : data) }
        catch { throw GmailError.badResponse }
    }

    static func isRateLimit(_ data: Data) -> Bool {
        struct E: Decodable { struct Inner: Decodable { struct Item: Decodable { var reason: String? }; var errors: [Item]? }; var error: Inner? }
        let reasons = (try? JSONDecoder().decode(E.self, from: data))?.error?.errors?.compactMap(\.reason) ?? []
        return reasons.contains { ["rateLimitExceeded", "userRateLimitExceeded"].contains($0) }
    }

    static func message(from data: Data) -> String {
        struct E: Decodable { struct Inner: Decodable { var message: String? }; var error: Inner? }
        return (try? JSONDecoder().decode(E.self, from: data))?.error?.message ?? ""
    }

    private static func fields(_ f: String) -> URLQueryItem { .init(name: "fields", value: f) }

    // MARK: MailService

    public func profile() async throws -> GmailProfile { try await get("profile") }

    public func labelList() async throws -> [GmailLabel] {
        let list: GmailLabelList = try await get("labels")
        return list.labels ?? []
    }

    public func label(id: String) async throws -> GmailLabel {
        try await get("labels/\(id)", [Self.fields(Self.labelFields)])
    }

    public func createLabel(name: String) async throws -> GmailLabel {
        try await send("POST", "labels", json: ["name": name, "labelListVisibility": "labelShow", "messageListVisibility": "show"])
    }

    public func renameLabel(id: String, name: String) async throws -> GmailLabel {
        try await send("PATCH", "labels/\(id)", json: ["name": name])
    }

    public func deleteLabel(id: String) async throws {
        _ = try await request("DELETE", "labels/\(id)")
    }

    public func filters() async throws -> [GmailFilter] {
        let l: GmailFilterList = try await get("settings/filters")
        return l.filter ?? []
    }

    public func createFilter(_ filter: GmailFilter) async throws -> GmailFilter {
        var f = filter
        f.id = nil
        return try decode(await request("POST", "settings/filters", body: try JSONEncoder().encode(f), contentType: "application/json", once: true))
    }

    public func deleteFilter(id: String) async throws {
        _ = try await request("DELETE", "settings/filters/\(id)")
    }

    public func listThreads(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailThreadList {
        var q: [URLQueryItem] = labelIds.map { .init(name: "labelIds", value: $0) }
        if let query, !query.isEmpty { q.append(.init(name: "q", value: query)) }
        if let pageToken { q.append(.init(name: "pageToken", value: pageToken)) }
        q.append(.init(name: "maxResults", value: String(max)))
        q.append(Self.fields(Self.listFields))
        return try await get("threads", q)
    }

    static let listHeaders = ["From", "To", "Subject", "Date", "Content-Type"]

    public func thread(id: String, format: ThreadFormat) async throws -> GmailThread {
        var q: [URLQueryItem] = [.init(name: "format", value: format.rawValue)]
        switch format {
        case .metadata:
            q += Self.listHeaders.map { .init(name: "metadataHeaders", value: $0) }
            q.append(Self.fields(Self.metaFields))
        case .minimal:
            q.append(Self.fields(Self.minimalFields))
        case .full: break
        }
        return try await get("threads/\(id)", q)
    }

    public func message(id: String, full: Bool) async throws -> GmailMessage {
        var q: [URLQueryItem] = [.init(name: "format", value: full ? "full" : "metadata")]
        if !full { q += Self.listHeaders.map { .init(name: "metadataHeaders", value: $0) } }
        return try await get("messages/\(id)", q)
    }

    public func rawMessage(id: String) async throws -> Data {
        let m: GmailMessage = try await get("messages/\(id)", [.init(name: "format", value: "raw"), Self.fields("raw")])
        guard let raw = m.raw, let data = Data(base64URLEncoded: raw) else { throw GmailError.badResponse }
        return data
    }

    public func listMessages(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailMessageList {
        var q: [URLQueryItem] = labelIds.map { .init(name: "labelIds", value: $0) }
        if let query, !query.isEmpty { q.append(.init(name: "q", value: query)) }
        if let pageToken { q.append(.init(name: "pageToken", value: pageToken)) }
        q.append(.init(name: "maxResults", value: String(max)))
        q.append(Self.fields("messages(id,threadId),nextPageToken"))
        return try await get("messages", q)
    }

    public func modifyMessage(id: String, add: [String], remove: [String]) async throws {
        _ = try await request("POST", "messages/\(id)/modify", query: [Self.fields("id")],
                              body: try JSONSerialization.data(withJSONObject: ["addLabelIds": add, "removeLabelIds": remove]),
                              contentType: "application/json")
    }

    public func trashMessage(id: String) async throws {
        _ = try await request("POST", "messages/\(id)/trash", query: [Self.fields("id")])
    }

    public func untrashMessage(id: String) async throws {
        _ = try await request("POST", "messages/\(id)/untrash", query: [Self.fields("id")])
    }

    public func modifyThread(id: String, add: [String], remove: [String]) async throws {
        _ = try await request("POST", "threads/\(id)/modify", query: [Self.fields("id")],
                              body: try JSONSerialization.data(withJSONObject: ["addLabelIds": add, "removeLabelIds": remove]),
                              contentType: "application/json")
    }

    public func trashThread(id: String) async throws {
        _ = try await request("POST", "threads/\(id)/trash", query: [Self.fields("id")])
    }

    public func untrashThread(id: String) async throws {
        _ = try await request("POST", "threads/\(id)/untrash", query: [Self.fields("id")])
    }

    /// Sends through the upload endpoint, so a message with big attachments (up to Gmail's 35 MB) works too.
    public func send(raw: Data, threadId: String?) async throws -> GmailMessage {
        let boundary = "post-upload-" + UUID().uuidString
        var meta: [String: Any] = [:]
        if let threadId { meta["threadId"] = threadId }
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8))
        body.append(try JSONSerialization.data(withJSONObject: meta))
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: message/rfc822\r\n\r\n".utf8))
        body.append(raw)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let data = try await request("POST", "messages/send", query: [.init(name: "uploadType", value: "multipart")],
                                     body: body, contentType: "multipart/related; boundary=\(boundary)", base: Self.uploadBase, once: true)
        return try decode(data)
    }

    public func drafts() async throws -> [GmailDraft] {
        var out: [GmailDraft] = []
        var token: String?
        repeat {
            var q: [URLQueryItem] = [.init(name: "maxResults", value: "500"), Self.fields("drafts(id,message(id,threadId)),nextPageToken")]
            if let token { q.append(.init(name: "pageToken", value: token)) }
            let page: GmailDraftList = try await get("drafts", q)
            out += page.drafts ?? []
            token = page.nextPageToken
        } while token != nil && out.count < 2000
        return out
    }

    public func saveDraft(id: String?, raw: Data, threadId: String?) async throws -> GmailDraft {
        var message: [String: Any] = ["raw": raw.base64URLEncodedString()]
        if let threadId { message["threadId"] = threadId }
        if let id { return try await send("PUT", "drafts/\(id)", json: ["id": id, "message": message]) }
        return try await send("POST", "drafts", json: ["message": message])
    }

    public func deleteDraft(id: String) async throws {
        _ = try await request("DELETE", "drafts/\(id)")
    }

    public func attachment(messageId: String, id: String) async throws -> Data {
        let a: GmailAttachmentBody = try await get("messages/\(messageId)/attachments/\(id)", [Self.fields("data")])
        guard let d = a.data.flatMap({ Data(base64URLEncoded: $0) }) else { throw GmailError.badResponse }
        return d
    }

    public func history(since: String) async throws -> HistoryDelta {
        var delta = HistoryDelta(historyId: since, changed: false)
        var token: String?
        do {
            repeat {
                var q: [URLQueryItem] = [.init(name: "startHistoryId", value: since), .init(name: "maxResults", value: "500"),
                                         Self.fields(Self.historyFields)]
                if let token { q.append(.init(name: "pageToken", value: token)) }
                let page: GmailHistoryList = try await get("history", q)
                if let h = page.historyId { delta.historyId = h }
                for r in page.history ?? [] { Self.absorb(r, into: &delta) }
                token = page.nextPageToken
            } while token != nil
        } catch GmailError.http(404, _) {
            // The history id is too old: start again from now and reload everything.
            let p = try await profile()
            return HistoryDelta(historyId: p.historyId ?? since, changed: true, reset: true)
        }
        delta.changed = delta.changed || delta.historyId != since
        return delta
    }

    static func absorb(_ r: GmailHistory, into d: inout HistoryDelta) {
        for m in r.messagesAdded ?? [] {
            d.changed = true
            d.touchedThreads.insert(m.message.threadId)
            d.touchedMessages.insert(m.message.id)
            let ids = m.message.labelIds ?? []
            d.touchedLabels.formUnion(ids)
            if ids.contains(Gmail.inbox) && ids.contains(Gmail.unread) && !ids.contains(Gmail.draft) && !ids.contains(Gmail.sent) {
                d.newInboxMessageIds.append(m.message.id)
            }
        }
        for m in r.messagesDeleted ?? [] {
            d.changed = true
            d.touchedThreads.insert(m.message.threadId)
            d.touchedMessages.insert(m.message.id)
            d.deletedMessages.append(m.message.id)
            d.touchedLabels.formUnion(m.message.labelIds ?? [])
        }
        for l in (r.labelsAdded ?? []) + (r.labelsRemoved ?? []) {
            d.changed = true
            d.touchedThreads.insert(l.message.threadId)
            d.touchedMessages.insert(l.message.id)
            d.touchedLabels.formUnion(l.labelIds ?? [])
            // Reading or unreading changes the unread count of every label the message carries.
            if (l.labelIds ?? []).contains(Gmail.unread) { d.touchedLabels.formUnion(l.message.labelIds ?? []) }
        }
        // A new message's "unread" also moves its labels' counts.
        if d.touchedLabels.contains(Gmail.unread) { d.touchedLabels.insert(Gmail.inbox) }
    }
}
