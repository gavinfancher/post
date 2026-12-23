import Foundation

/// Turns the Gmail API's message JSON into `MailMessage` and `ThreadSummary`.
public enum MessageParser {
    public static func parse(_ m: GmailMessage, accountId: String) -> MailMessage {
        let p = m.payload ?? GmailMessagePart()
        var walker = Walker(messageId: m.id)
        walker.walk(p)

        let from = p.header("From").flatMap { MailAddress.parseList($0).first }
            ?? MailAddress(email: "unknown@unknown")
        var parsed = MailMessage(
            id: m.id,
            threadId: m.threadId,
            accountId: accountId,
            from: from,
            to: MailAddress.parseList(p.header("To")),
            cc: MailAddress.parseList(p.header("Cc")),
            bcc: MailAddress.parseList(p.header("Bcc")),
            replyTo: MailAddress.parseList(p.header("Reply-To")),
            subject: HeaderCoding.oneLine(HeaderCoding.decode(p.header("Subject") ?? "")).trimmed,
            date: date(of: m),
            snippet: HTMLText.decodeEntities(m.snippet ?? ""),
            labelIds: Set(m.labelIds ?? []),
            html: walker.html,
            text: walker.text,
            attachments: walker.attachments,
            inlineParts: walker.inline,
            messageIdHeader: p.header("Message-ID") ?? p.header("Message-Id"),
            references: p.header("References"),
            listUnsubscribe: p.header("List-Unsubscribe"),
            listUnsubscribePost: p.header("List-Unsubscribe-Post"),
            auth: AuthResults.parse(headers: p.headers("Authentication-Results"), from: from.domain),
            sizeEstimate: m.sizeEstimate ?? 0
        )
        parsed.conversationId = m.conversationId
        return parsed
    }

    /// A list row from a thread fetched with `format=metadata` (or `full`).
    public static func summary(_ t: GmailThread, accountId: String) -> ThreadSummary? {
        guard let msgs = t.messages, !msgs.isEmpty else { return nil }
        var senders: [MailAddress] = []
        var labels = Set<String>()
        var attachments = false
        var draft = false
        for m in msgs {
            let ids = m.labelIds ?? []
            labels.formUnion(ids)
            if ids.contains(Gmail.draft) { draft = true; continue }
            if let f = m.payload?.header("From").flatMap({ MailAddress.parseList($0).first }),
               !senders.contains(where: { $0.id == f.id }) {
                senders.append(f)
            }
            let ct = (m.payload?.header("Content-Type") ?? m.payload?.mimeType ?? "").lowercased()
            if ct.contains("multipart/mixed") { attachments = true }
            if m.payload?.parts?.contains(where: { !($0.filename ?? "").isEmpty }) == true { attachments = true }
        }
        // Thread-level labels: a thread is unread if any message is, and so on.
        let real = msgs.filter { !($0.labelIds ?? []).contains(Gmail.draft) }
        let last = real.last ?? msgs.last!
        let first = msgs.first!
        let subject = HeaderCoding.oneLine(HeaderCoding.decode(first.payload?.header("Subject") ?? last.payload?.header("Subject") ?? "")).trimmed
        if senders.isEmpty, let f = last.payload?.header("From").flatMap({ MailAddress.parseList($0).first }) {
            senders.append(f)
        }
        return ThreadSummary(
            key: ThreadKey(accountId: accountId, threadId: t.id),
            subject: subject,
            snippet: HTMLText.decodeEntities(last.snippet ?? t.snippet ?? ""),
            date: date(of: last),
            senders: senders,
            recipients: MailAddress.parseList(last.payload?.header("To")),
            messageCount: real.isEmpty ? msgs.count : real.count,
            labelIds: labels,
            hasAttachments: attachments,
            hasDraft: draft
        )
    }

    public static func date(of m: GmailMessage) -> Date {
        if let ms = m.internalDate.flatMap(Double.init) { return Date(timeIntervalSince1970: ms / 1000) }
        if let d = m.payload?.header("Date"), let parsed = parseRFC2822(d) { return parsed }
        return .distantPast
    }

    private static let rfc2822: [DateFormatter] = ["EEE, d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm Z"].map {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = $0
        return f
    }

    static func parseRFC2822(_ s: String) -> Date? {
        let clean = s.replacingOccurrences(of: "\\s*\\(.*\\)\\s*$", with: "", options: .regularExpression).trimmed
        for f in rfc2822 { if let d = f.date(from: clean) { return d } }
        return nil
    }

    private static let charsetParam = NSRegularExpression("(?:^|;)\\s*charset\\s*=\\s*(\"([^\"]*)\"|([^;\\s]+))")

    static func param(_ name: String, in header: String?) -> String? {
        guard let header else { return nil }
        let rx = name == "charset" ? charsetParam : NSRegularExpression("(?:^|;)\\s*\(name)\\s*=\\s*(\"([^\"]*)\"|([^;\\s]+))")
        guard let m = rx.first(in: header) else { return nil }
        let ns = header as NSString
        return m.group(2, in: ns) ?? m.group(3, in: ns)
    }

    /// Walks the MIME tree: the first text/html and text/plain bodies, then every file.
    struct Walker {
        let messageId: String
        var html: String?
        var text: String?
        var attachments: [MailAttachment] = []
        var inline: [MailAttachment] = []

        mutating func walk(_ part: GmailMessagePart) {
            let mime = (part.mimeType ?? "text/plain").lowercased()
            if mime.hasPrefix("multipart/") {
                for p in part.parts ?? [] { walk(p) }
                return
            }
            let disposition = (part.header("Content-Disposition") ?? "").lowercased()
            let filename = HeaderCoding.decode(part.filename ?? "").trimmed
            let isFile = !filename.isEmpty || disposition.hasPrefix("attachment")
            let charset = MessageParser.param("charset", in: part.header("Content-Type"))

            if !isFile, mime == "text/html" || mime == "text/plain" {
                guard let data = part.body?.data.flatMap({ Data(base64URLEncoded: $0) }) else { return }
                let body = TextDecoding.decode(data, charset: charset)
                if mime == "text/html" { html = html.map { $0 + body } ?? body }
                else if text == nil { text = body }
                return
            }
            if mime == "message/rfc822" && part.parts != nil {
                for p in part.parts ?? [] { walk(p) }
                return
            }
            guard part.body?.attachmentId != nil || part.body?.data != nil else { return }
            let cid = part.header("Content-ID")?.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            let att = MailAttachment(
                id: part.partId ?? UUID().uuidString,
                messageId: messageId,
                attachmentId: part.body?.attachmentId,
                filename: filename.isEmpty ? defaultName(mime) : filename,
                mimeType: mime,
                size: part.body?.size ?? 0,
                contentId: cid,
                data: part.body?.data.flatMap { Data(base64URLEncoded: $0) }
            )
            if cid != nil, mime.hasPrefix("image/"), !disposition.hasPrefix("attachment") {
                inline.append(att)
            } else {
                attachments.append(att)
            }
        }

        func defaultName(_ mime: String) -> String {
            let ext = mime.split(separator: "/").last.map(String.init) ?? "bin"
            return "attachment.\(ext == "octet-stream" ? "bin" : ext)"
        }
    }
}
