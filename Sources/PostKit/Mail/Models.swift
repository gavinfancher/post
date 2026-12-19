import Foundation

/// A conversation is named by its account and Gmail's thread id (ids are only unique within an account).
public struct ThreadKey: Hashable, Codable, Sendable, CustomStringConvertible {
    public var accountId: String
    public var threadId: String
    public init(accountId: String, threadId: String) { self.accountId = accountId; self.threadId = threadId }
    public var description: String { "\(accountId)/\(threadId)" }
}

/// One row of a mailbox list.
public struct ThreadSummary: Identifiable, Hashable, Sendable, Codable {
    public var key: ThreadKey
    public var subject: String
    public var snippet: String
    public var date: Date
    /// Everyone who wrote in the thread, oldest first, each once.
    public var senders: [MailAddress]
    /// The last message's recipients (what Sent shows).
    public var recipients: [MailAddress]
    public var messageCount: Int
    public var labelIds: Set<String>
    public var hasAttachments: Bool
    public var hasDraft: Bool

    public var id: ThreadKey { key }
    public var isUnread: Bool { labelIds.contains(Gmail.unread) }
    public var isStarred: Bool { labelIds.contains(Gmail.starred) }
    public var isImportant: Bool { labelIds.contains(Gmail.important) }

    public init(key: ThreadKey, subject: String, snippet: String, date: Date, senders: [MailAddress],
                recipients: [MailAddress], messageCount: Int, labelIds: Set<String>, hasAttachments: Bool, hasDraft: Bool) {
        self.key = key; self.subject = subject; self.snippet = snippet; self.date = date
        self.senders = senders; self.recipients = recipients; self.messageCount = messageCount
        self.labelIds = labelIds; self.hasAttachments = hasAttachments; self.hasDraft = hasDraft
    }
}

/// Gmail's system label ids.
public enum Gmail {
    public static let inbox = "INBOX"
    public static let unread = "UNREAD"
    public static let starred = "STARRED"
    public static let important = "IMPORTANT"
    public static let sent = "SENT"
    public static let draft = "DRAFT"
    public static let spam = "SPAM"
    public static let trash = "TRASH"
    public static let categories = ["CATEGORY_PERSONAL", "CATEGORY_SOCIAL", "CATEGORY_PROMOTIONS", "CATEGORY_UPDATES", "CATEGORY_FORUMS"]
}

public struct MailAttachment: Identifiable, Hashable, Sendable {
    public var id: String          // the part id, unique within the message
    public var messageId: String
    public var attachmentId: String?
    public var filename: String
    public var mimeType: String
    public var size: Int
    public var contentId: String?
    /// Small parts arrive inline in the message instead of by attachment id.
    public var data: Data?

    public init(id: String, messageId: String, attachmentId: String?, filename: String, mimeType: String,
                size: Int, contentId: String? = nil, data: Data? = nil) {
        self.id = id; self.messageId = messageId; self.attachmentId = attachmentId; self.filename = filename
        self.mimeType = mimeType; self.size = size; self.contentId = contentId; self.data = data
    }
}

/// What Gmail's own servers concluded about where a message came from.
public struct AuthResults: Hashable, Sendable {
    public var spf: String?
    public var dkim: String?
    public var dmarc: String?

    public enum Verdict: Sendable { case pass, fail, unknown }

    public var verdict: Verdict {
        let all = [spf, dkim, dmarc].compactMap { $0?.lowercased() }
        if all.isEmpty { return .unknown }
        if dmarc?.lowercased() == "fail" || (spf?.lowercased() == "fail" && dkim?.lowercased() != "pass") { return .fail }
        if dmarc?.lowercased() == "pass" || dkim?.lowercased() == "pass" { return .pass }
        if all.contains(where: { ["fail", "softfail", "permerror"].contains($0) }) { return .fail }
        return .unknown
    }

    private static let field = NSRegularExpression("\\b(spf|dkim|dmarc)=([a-z]+)", [.caseInsensitive])

    /// Read the Authentication-Results header Gmail itself added. Others can be forged by the sender, so only
    /// the topmost one from mx.google.com counts.
    public static func parse(headers: [String]) -> AuthResults {
        var r = AuthResults()
        guard let h = headers.first(where: { $0.trimmed.lowercased().hasPrefix("mx.google.com") }) else { return r }
        for m in field.all(in: h) {
            let ns = h as NSString
            let key = m.group(1, in: ns)?.lowercased()
            let val = m.group(2, in: ns)?.lowercased()
            switch key {
            case "spf": if r.spf == nil { r.spf = val }
            case "dkim": if r.dkim == nil { r.dkim = val }
            case "dmarc": if r.dmarc == nil { r.dmarc = val }
            default: break
            }
        }
        return r
    }
}

/// One message, parsed for reading.
public struct MailMessage: Identifiable, Hashable, Sendable {
    public var id: String
    public var threadId: String
    /// Gmail's conversation id, when `threadId` is the message's own (one email per row). Replies use it.
    public var conversationId: String?
    public var replyThreadId: String { conversationId ?? threadId }
    public var accountId: String
    public var from: MailAddress
    public var to: [MailAddress]
    public var cc: [MailAddress]
    public var bcc: [MailAddress]
    public var replyTo: [MailAddress]
    public var subject: String
    public var date: Date
    public var snippet: String
    public var labelIds: Set<String>
    public var html: String?
    public var text: String?
    public var attachments: [MailAttachment]
    /// Images the HTML refers to by `cid:`.
    public var inlineParts: [MailAttachment]
    public var messageIdHeader: String?
    public var references: String?
    public var listUnsubscribe: String?
    public var listUnsubscribePost: String?
    public var auth: AuthResults
    public var sizeEstimate: Int

    public var isUnread: Bool { labelIds.contains(Gmail.unread) }
    public var isDraft: Bool { labelIds.contains(Gmail.draft) }
    public var isSent: Bool { labelIds.contains(Gmail.sent) }

    /// The body as plain text, whichever form the message came in.
    public var plainBody: String {
        if let t = text?.nonEmpty { return t }
        if let h = html { return HTMLText.toPlainText(h) }
        return ""
    }
}
