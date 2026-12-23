import Foundation

/// Made-up mail in memory, shaped exactly like the Gmail API's JSON so the real parser and sanitizer run
/// on it. Every person, company and address here is fictional. Used by `post --demo` and the tests.
public actor DemoMailService: MailService {
    public nonisolated let email: String
    var messages: [String: GmailMessage] = [:]       // id → message
    var order: [String] = []                          // message ids, oldest first
    var labelList: [GmailLabel]
    var attachments: [String: Data] = [:]
    var draftIds: [String: String] = [:]              // draft id → message id
    var history = 1000
    var counter = 0

    public init(email: String, seed: Seed) {
        self.email = email
        labelList = DemoMailService.systemLabels
        let b = Builder(me: email)
        let built = seed == .personal ? b.personal() : b.work()
        for l in built.labels { labelList.append(l) }
        for m in built.messages {
            messages[m.id] = m
            order.append(m.id)
        }
        attachments = built.attachments
        for (d, m) in built.drafts { draftIds[d] = m }
    }

    public enum Seed: Sendable { case personal, work }

    static let systemLabels: [GmailLabel] = ["INBOX", "SENT", "DRAFT", "STARRED", "IMPORTANT", "SPAM", "TRASH", "UNREAD",
                                              "CATEGORY_PERSONAL", "CATEGORY_UPDATES", "CATEGORY_PROMOTIONS"].map {
        GmailLabel(id: $0, name: $0, type: "system")
    }

    // MARK: MailService

    public func profile() async throws -> GmailProfile {
        GmailProfile(emailAddress: email, messagesTotal: messages.count, threadsTotal: nil, historyId: String(history))
    }

    public func labelList() async throws -> [GmailLabel] {
        labelList.map { GmailLabel(id: $0.id, name: $0.name, type: $0.type, labelListVisibility: $0.labelListVisibility, color: $0.color) }
    }

    public func label(id: String) async throws -> GmailLabel {
        guard var l = labelList.first(where: { $0.id == id }) else { throw GmailError.http(404, "") }
        let threads = Dictionary(grouping: messages.values.filter { ($0.labelIds ?? []).contains(l.id) }, by: \.threadId)
        l.threadsTotal = threads.count
        l.messagesTotal = threads.values.reduce(0) { $0 + $1.count }
        l.threadsUnread = threads.values.filter { $0.contains { ($0.labelIds ?? []).contains(Gmail.unread) } }.count
        l.messagesUnread = messages.values.filter { ($0.labelIds ?? []).contains(l.id) && ($0.labelIds ?? []).contains(Gmail.unread) }.count
        return l
    }

    public func createLabel(name: String) async throws -> GmailLabel {
        let l = GmailLabel(id: "Label_\(labelList.count + 1)", name: name, type: "user", labelListVisibility: "labelShow",
                           color: GmailLabelColor(textColor: "#ffffff", backgroundColor: "#8e63ce"))
        labelList.append(l)
        return l
    }

    private var filterList: [GmailFilter] = []

    public func filters() async throws -> [GmailFilter] { filterList }

    public func createFilter(_ filter: GmailFilter) async throws -> GmailFilter {
        var f = filter
        f.id = "f\(filterList.count + 1)-\(UUID().uuidString.prefix(6))"
        filterList.append(f)
        return f
    }

    public func deleteFilter(id: String) async throws {
        guard filterList.contains(where: { $0.id == id }) else { throw GmailError.http(404, "No filter \(id)") }
        filterList.removeAll { $0.id == id }
    }

    public func deleteLabel(id: String) async throws {
        guard labelList.contains(where: { $0.id == id }) else { throw GmailError.http(404, "No label \(id)") }
        bump()
        labelList.removeAll { $0.id == id }
        for (mid, var m) in messages where (m.labelIds ?? []).contains(id) {
            m.labelIds?.removeAll { $0 == id }
            messages[mid] = m
            touched.insert(m.threadId)
            touchedMessageIds.insert(mid)
        }
    }

    public func renameLabel(id: String, name: String) async throws -> GmailLabel {
        guard let i = labelList.firstIndex(where: { $0.id == id }) else { throw GmailError.http(404, "No label \(id)") }
        labelList[i].name = name
        return labelList[i]
    }

    public func listThreads(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailThreadList {
        var threads: [String: [GmailMessage]] = [:]
        for id in order { if let m = messages[id] { threads[m.threadId, default: []].append(m) } }
        let terms = (query ?? "").lowercased().split(separator: " ").map(String.init)
        let matching = threads.filter { _, msgs in
            let labels = Set(msgs.flatMap { $0.labelIds ?? [] })
            if !labelIds.allSatisfy(labels.contains) { return false }
            // Like Gmail, spam and trash only show up when asked for.
            if labelIds.isEmpty, (labels.contains(Gmail.spam) || labels.contains(Gmail.trash)), !terms.contains("in:trash"), !terms.contains("in:spam") {
                if msgs.allSatisfy({ ($0.labelIds ?? []).contains(Gmail.spam) || ($0.labelIds ?? []).contains(Gmail.trash) }) { return false }
            }
            return terms.allSatisfy { t in Self.matches(t, msgs, labels) }
        }
        let sorted = matching.sorted { MessageParser.date(of: $0.value.last!) > MessageParser.date(of: $1.value.last!) }
        let start = Int(pageToken ?? "0") ?? 0
        let page = sorted.dropFirst(start).prefix(max)
        let next = start + max < sorted.count ? String(start + max) : nil
        return GmailThreadList(threads: page.map { GmailThreadRef(id: $0.key, snippet: nil, historyId: Self.threadHistory($0.value)) },
                               nextPageToken: next, resultSizeEstimate: sorted.count)
    }

    public func listMessages(labelIds: [String], query: String?, pageToken: String?, max: Int) async throws -> GmailMessageList {
        let terms = (query ?? "").lowercased().split(separator: " ").map(String.init)
        let matching = order.compactMap { messages[$0] }.filter { m in
            let labels = Set(m.labelIds ?? [])
            if !labelIds.allSatisfy(labels.contains) { return false }
            if labelIds.isEmpty, labels.contains(Gmail.spam) || labels.contains(Gmail.trash),
               !terms.contains("in:trash"), !terms.contains("in:spam") { return false }
            return terms.allSatisfy { t in Self.matches(t, [m], labels) }
        }
        let sorted = matching.sorted { MessageParser.date(of: $0) > MessageParser.date(of: $1) }
        let start = Int(pageToken ?? "0") ?? 0
        let page = sorted.dropFirst(start).prefix(max)
        let next = start + max < sorted.count ? String(start + max) : nil
        return GmailMessageList(messages: page.map { .init(id: $0.id, threadId: $0.threadId) },
                                nextPageToken: next, resultSizeEstimate: sorted.count)
    }

    public func modifyMessage(id: String, add: [String], remove: [String]) async throws {
        guard var m = messages[id] else { throw GmailError.http(404, "") }
        bump()
        var l = Set(m.labelIds ?? [])
        l.formUnion(add)
        l.subtract(remove)
        m.labelIds = Array(l)
        m.historyId = String(history)
        messages[id] = m
        touched.insert(m.threadId)
        touchedMessageIds.insert(id)
        touchedLabels.formUnion(add + remove + (m.labelIds ?? []))
    }

    public func trashMessage(id: String) async throws { try await modifyMessage(id: id, add: [Gmail.trash], remove: [Gmail.inbox]) }
    public func untrashMessage(id: String) async throws { try await modifyMessage(id: id, add: [Gmail.inbox], remove: [Gmail.trash]) }

    var touchedMessageIds: Set<String> = []

    static func matches(_ term: String, _ msgs: [GmailMessage], _ labels: Set<String>) -> Bool {
        // Like Gmail: `-term` negates; in:sent and in:drafts are about single messages, the rest about the thread.
        let perMessage = ["in:sent": Gmail.sent, "in:drafts": Gmail.draft, "in:chats": "CHAT"]
        if term.hasPrefix("-"), term.count > 1 {
            let t = String(term.dropFirst())
            if let id = perMessage[t] { return msgs.contains { !($0.labelIds ?? []).contains(id) } }
            return !matches(t, msgs, labels)
        }
        if let id = perMessage[term] { return msgs.contains { ($0.labelIds ?? []).contains(id) } }
        if term.hasPrefix("after:"), let t = Double(term.dropFirst(6)) {
            return msgs.contains { MessageParser.date(of: $0).timeIntervalSince1970 > t }
        }
        switch term {
        case "in:inbox": return labels.contains(Gmail.inbox)
        case "is:unread": return labels.contains(Gmail.unread)
        case "is:starred": return labels.contains(Gmail.starred)
        case "is:read": return !labels.contains(Gmail.unread)
        case "has:attachment": return msgs.contains { $0.payload?.mimeType == "multipart/mixed" }
        case "in:trash": return labels.contains(Gmail.trash)
        case "in:spam": return labels.contains(Gmail.spam)
        case "in:anywhere": return true
        default: break
        }
        let hay = msgs.map { m in
            let p = m.payload
            return [p?.header("From"), p?.header("To"), p?.header("Subject"), m.snippet].compactMap { $0 }.joined(separator: " ")
        }.joined(separator: " ").lowercased()
        for prefix in ["from:", "to:", "subject:"] where term.hasPrefix(prefix) {
            return hay.contains(term.dropFirst(prefix.count))
        }
        return hay.contains(term)
    }

    /// Gmail's thread historyId is the newest of its messages' history ids.
    static func threadHistory(_ msgs: [GmailMessage]) -> String {
        String(msgs.compactMap { Int($0.historyId ?? "0") }.max() ?? 0)
    }

    public func thread(id: String, format: ThreadFormat) async throws -> GmailThread {
        reads += 1
        var msgs = order.compactMap { messages[$0] }.filter { $0.threadId == id }
        guard !msgs.isEmpty else { throw GmailError.http(404, "") }
        if format == .minimal {
            msgs = msgs.map { GmailMessage(id: $0.id, threadId: $0.threadId, labelIds: $0.labelIds, historyId: $0.historyId, internalDate: $0.internalDate) }
        }
        return GmailThread(id: id, snippet: msgs.last?.snippet, historyId: Self.threadHistory(msgs), messages: msgs)
    }

    /// How many thread fetches the demo has served (the cache tests count these).
    public private(set) var reads = 0

    public func message(id: String, full: Bool) async throws -> GmailMessage {
        guard let m = messages[id] else { throw GmailError.http(404, "") }
        return m
    }

    public func rawMessage(id: String) async throws -> Data {
        guard let m = messages[id], let p = m.payload else { throw GmailError.http(404, "") }
        var out = (p.headers ?? []).map { "\($0.name): \($0.value)" }.joined(separator: "\r\n")
        out += "\r\n\r\n"
        func body(_ part: GmailMessagePart) {
            if let parts = part.parts { parts.forEach(body); return }
            if let d = part.body?.data.flatMap({ Data(base64URLEncoded: $0) }) {
                out += "--- part \(part.partId ?? "") (\(part.mimeType ?? ""))\r\n"
                out += String(decoding: d, as: UTF8.self) + "\r\n"
            }
        }
        body(p)
        return Data(out.utf8)
    }

    public func modifyThread(id: String, add: [String], remove: [String]) async throws {
        bump()
        for (mid, var m) in messages where m.threadId == id {
            var l = Set(m.labelIds ?? [])
            l.formUnion(add)
            l.subtract(remove)
            m.labelIds = Array(l)
            m.historyId = String(history)
            messages[mid] = m
            touched.insert(id)
            touchedLabels.formUnion(add + remove + (m.labelIds ?? []))
        }
    }

    var touched: Set<String> = []
    var touchedLabels: Set<String> = []

    public func trashThread(id: String) async throws { try await modifyThread(id: id, add: [Gmail.trash], remove: [Gmail.inbox]) }
    public func untrashThread(id: String) async throws { try await modifyThread(id: id, add: [Gmail.inbox], remove: [Gmail.trash]) }

    public func send(raw: Data, threadId: String?) async throws -> GmailMessage {
        bump()
        var m = Self.parseRaw(raw, id: nextId("sent"), threadId: threadId ?? nextId("t"), labels: [Gmail.sent])
        m.historyId = String(history)
        touched.insert(m.threadId)
        touchedLabels.insert(Gmail.sent)
        messages[m.id] = m
        order.append(m.id)
        return m
    }

    public func drafts() async throws -> [GmailDraft] {
        draftIds.compactMap { d, mid in messages[mid].map { GmailDraft(id: d, message: GmailMessage(id: $0.id, threadId: $0.threadId)) } }
    }

    public func saveDraft(id: String?, raw: Data, threadId: String?) async throws -> GmailDraft {
        bump()
        let draftId = id ?? nextId("draft")
        if let old = draftIds[draftId] {
            messages[old] = nil
            order.removeAll { $0 == old }
        }
        var m = Self.parseRaw(raw, id: nextId("dm"), threadId: threadId ?? nextId("t"), labels: [Gmail.draft])
        m.historyId = String(history)
        touchedLabels.insert(Gmail.draft)
        messages[m.id] = m
        order.append(m.id)
        draftIds[draftId] = m.id
        return GmailDraft(id: draftId, message: GmailMessage(id: m.id, threadId: m.threadId))
    }

    public func deleteDraft(id: String) async throws {
        bump()
        if let mid = draftIds.removeValue(forKey: id) {
            messages[mid] = nil
            order.removeAll { $0 == mid }
        }
    }

    public func attachment(messageId: String, id: String) async throws -> Data {
        guard let d = attachments[id] else { throw GmailError.http(404, "") }
        return d
    }

    public func history(since: String) async throws -> HistoryDelta {
        defer { touched = []; touchedLabels = []; touchedMessageIds = [] }
        var d = HistoryDelta(historyId: String(history), changed: String(history) != since,
                             touchedLabels: touchedLabels, touchedThreads: touched)
        d.touchedMessages = touchedMessageIds.union(messages.values.filter { touched.contains($0.threadId) }.map(\.id))
        return d
    }

    // MARK: helpers

    func bump() { history += 1 }

    /// A message deleted for good outside post (tests use this; post itself can only trash).
    func purge(messageId: String) {
        bump()
        guard let m = messages.removeValue(forKey: messageId) else { return }
        order.removeAll { $0 == messageId }
        touched.insert(m.threadId)
    }
    func nextId(_ p: String) -> String { counter += 1; return "\(p)\(counter)\(Int(Date().timeIntervalSince1970))" }

    /// Enough of an RFC 5322 reader to file what post itself sends: headers and a text body.
    static func parseRaw(_ raw: Data, id: String, threadId: String, labels: [String]) -> GmailMessage {
        let s = String(decoding: raw, as: UTF8.self)
        let split = s.range(of: "\r\n\r\n")
        let head = split.map { String(s[..<$0.lowerBound]) } ?? s
        var headers: [GmailHeader] = []
        for line in head.components(separatedBy: "\r\n") {
            if line.first == " " || line.first == "\t", var last = headers.popLast() {
                last.value += " " + line.trimmed
                headers.append(last)
            } else if let c = line.firstIndex(of: ":") {
                headers.append(GmailHeader(String(line[..<c]), String(line[line.index(after: c)...]).trimmed))
            }
        }
        // The first base64 block after the headers is the text part.
        var text = ""
        if let split {
            let rest = String(s[split.upperBound...])
            let blocks = rest.components(separatedBy: "\r\n\r\n")
            let candidate = (headers.first { $0.name == "Content-Type" }?.value.contains("multipart") ?? false) ? (blocks.count > 1 ? blocks[1] : "") : blocks[0]
            let b64 = candidate.components(separatedBy: "\r\n--").first ?? candidate
            text = Data(base64Encoded: b64.replacingOccurrences(of: "\r\n", with: "")).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        let payload = GmailMessagePart(partId: "", mimeType: "text/plain", filename: "", headers: headers,
                                       body: GmailPartBody(size: text.utf8.count, data: Data(text.utf8).base64URLEncodedString()))
        return GmailMessage(id: id, threadId: threadId, labelIds: labels, snippet: String(text.prefix(140)).replacingOccurrences(of: "\n", with: " "),
                            historyId: nil, internalDate: String(Int(Date().timeIntervalSince1970 * 1000)), payload: payload,
                            sizeEstimate: raw.count)
    }
}
