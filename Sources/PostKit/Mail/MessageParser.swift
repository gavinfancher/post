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

    private static let cidUse = NSRegularExpression("cid:([^\"'\\s<>)]+)", [.caseInsensitive])

    /// The Content-IDs the HTML shows, as written and with their escapes undone.
    static func usedImages(_ html: String) -> Set<String> {
        let ns = html as NSString
        var ids = Set<String>()
        for m in cidUse.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            guard let raw = m.group(1, in: ns) else { continue }
            let id = HTMLText.decodeEntities(raw)
            ids.insert(id)
            if let plain = id.removingPercentEncoding { ids.insert(plain) }
        }
        return ids
    }

    /// Walks the MIME tree. Everything in the mail ends up somewhere you can see it: in the body, or as an
    /// attachment.
    struct Walker {
        /// One stretch of the body: as HTML, as text, or as both (alternatives of each other).
        struct Body { var html: String?; var text: String? }

        let messageId: String
        private var bodies: [Body] = []
        private var files: [MailAttachment] = []
        private var images: [MailAttachment] = []

        init(messageId: String) { self.messageId = messageId }

        /// The whole body as HTML, if any of it is; stretches that are only text are kept as they were typed.
        var html: String? {
            guard bodies.contains(where: { $0.html != nil }) else { return nil }
            return bodies.map { b in
                b.html ?? "<div style=\"white-space:pre-wrap\">\(HTMLText.escape(b.text ?? ""))</div>"
            }.joined()
        }
        /// The whole body as text, if any of it came as text.
        var text: String? {
            guard bodies.contains(where: { $0.text != nil }) else { return nil }
            return bodies.map { $0.text ?? HTMLText.toPlainText($0.html ?? "") }.joined(separator: "\n\n")
        }
        /// Embedded images the body shows. The rest are attachments.
        var inline: [MailAttachment] { split.inline }
        var attachments: [MailAttachment] { split.attachments }

        private var split: (inline: [MailAttachment], attachments: [MailAttachment]) {
            guard !images.isEmpty else { return ([], files) }
            let used = html.map(MessageParser.usedImages) ?? []
            func shown(_ a: MailAttachment) -> Bool { a.contentId.map(used.contains) ?? false }
            return (images.filter(shown), images.filter { !shown($0) } + files)
        }

        mutating func walk(_ part: GmailMessagePart) {
            let mime = (part.mimeType ?? "text/plain").lowercased()
            if mime == "multipart/alternative" {
                // The same thing in several forms: one body, not one after another.
                var both = Body()
                for p in part.parts ?? [] {
                    var w = Walker(messageId: messageId)
                    w.walk(p)
                    if let h = w.html { both.html = h }
                    if both.text == nil || (w.html == nil && w.text != nil && both.html != nil) { both.text = w.text ?? both.text }
                    files += w.files
                    images += w.images
                }
                if both.html != nil || both.text != nil { bodies.append(both) }
                return
            }
            if mime.hasPrefix("multipart/") {
                for p in part.parts ?? [] { walk(p) }
                return
            }
            let disposition = (part.header("Content-Disposition") ?? "").lowercased()
            let filename = HeaderCoding.oneLine(HeaderCoding.decode(part.filename ?? "")).trimmed
            let isFile = !filename.isEmpty || disposition.hasPrefix("attachment")
            let charset = MessageParser.param("charset", in: part.header("Content-Type"))

            if !isFile, mime == "text/html" || mime == "text/plain",
               let data = part.body?.data.flatMap({ Data(base64URLEncoded: $0) }) {
                let body = TextDecoding.decode(data, charset: charset)
                bodies.append(mime == "text/html" ? Body(html: body) : Body(text: body))
                return
            }
            guard part.body?.attachmentId != nil || part.body?.data != nil else {
                // An email inside this one is a file like any other, never part of what this sender wrote.
                // When Gmail gives no file for it (some bounces), it's shown under a heading of its own.
                if mime == "message/rfc822", let inner = part.parts, !inner.isEmpty {
                    bodies.append(Body(text: "---------- Attached message ---------"))
                    for p in inner { walk(p) }
                }
                return
            }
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
                images.append(att)
            } else {
                files.append(att)
            }
        }

        func defaultName(_ mime: String) -> String {
            switch mime {
            case "text/calendar": return "invite.ics"
            case "text/plain": return "message.txt"
            case "text/html": return "message.html"
            case "message/rfc822": return "message.eml"
            default: break
            }
            let ext = mime.split(separator: "/").last.map(String.init) ?? "bin"
            return "attachment.\(ext == "octet-stream" ? "bin" : ext)"
        }
    }
}
