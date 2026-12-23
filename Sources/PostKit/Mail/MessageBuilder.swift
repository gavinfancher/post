import Foundation

public struct OutgoingAttachment: Hashable, Sendable, Identifiable {
    public var id = UUID()
    public var filename: String
    public var mimeType: String
    public var data: Data
    public init(filename: String, mimeType: String, data: Data) {
        self.filename = filename; self.mimeType = mimeType; self.data = data
    }
}

public struct OutgoingMessage: Sendable {
    public var from: MailAddress
    public var to: [MailAddress]
    public var cc: [MailAddress]
    public var bcc: [MailAddress]
    public var subject: String
    public var body: String
    public var inReplyTo: String?
    public var references: String?
    public var attachments: [OutgoingAttachment]

    public init(from: MailAddress, to: [MailAddress], cc: [MailAddress] = [], bcc: [MailAddress] = [], subject: String,
                body: String, inReplyTo: String? = nil, references: String? = nil, attachments: [OutgoingAttachment] = []) {
        self.from = from; self.to = to; self.cc = cc; self.bcc = bcc; self.subject = subject; self.body = body
        self.inReplyTo = inReplyTo; self.references = references; self.attachments = attachments
    }
}

/// Builds an RFC 5322 message for `messages.send` and `drafts.create`. Messages are sent as plain text
/// (UTF-8, base64), with any files as a multipart/mixed: nothing in them can phone home.
public enum MessageBuilder {
    public static func build(_ m: OutgoingMessage, date: Date = Date(), boundary: String = "post-" + UUID().uuidString) -> Data {
        var h: [String] = []
        h.append("From: \(m.from.formatted)")
        if !m.to.isEmpty { h.append("To: \(addressList(m.to))") }
        if !m.cc.isEmpty { h.append("Cc: \(addressList(m.cc))") }
        // Gmail reads Bcc from the message, delivers to it and removes it before sending.
        if !m.bcc.isEmpty { h.append("Bcc: \(addressList(m.bcc))") }
        h.append("Subject: \(HeaderCoding.encode(m.subject))")
        h.append("Date: \(rfc2822(date))")
        if let r = m.inReplyTo?.nonEmpty { h.append("In-Reply-To: \(HeaderCoding.ids(r))") }
        if let r = m.references?.nonEmpty { h.append("References: \(HeaderCoding.ids(r))") }
        h.append("MIME-Version: 1.0")

        var out = ""
        let text = base64Lines(Data(normalizeNewlines(m.body).utf8))
        if m.attachments.isEmpty {
            h.append("Content-Type: text/plain; charset=\"UTF-8\"")
            h.append("Content-Transfer-Encoding: base64")
            out = h.joined(separator: "\r\n") + "\r\n\r\n" + text
        } else {
            h.append("Content-Type: multipart/mixed; boundary=\"\(boundary)\"")
            var parts = [String]()
            parts.append("Content-Type: text/plain; charset=\"UTF-8\"\r\nContent-Transfer-Encoding: base64\r\n\r\n" + text)
            for a in m.attachments {
                let name = filenameParam(a.filename)
                parts.append(
                    "Content-Type: \(HeaderCoding.oneLine(a.mimeType)); name=\(name)\r\n" +
                    "Content-Disposition: attachment; filename=\(name)\r\n" +
                    "Content-Transfer-Encoding: base64\r\n\r\n" + base64Lines(a.data)
                )
            }
            out = h.joined(separator: "\r\n") + "\r\n\r\n"
            for p in parts { out += "--\(boundary)\r\n\(p)\r\n" }
            out += "--\(boundary)--\r\n"
        }
        return Data(out.utf8)
    }

    static func addressList(_ list: [MailAddress]) -> String {
        let joined = list.map(\.formatted).joined(separator: ", ")
        return joined.count > 900 ? list.map(\.formatted).joined(separator: ",\r\n ") : joined
    }

    static func filenameParam(_ name: String) -> String {
        let safe = HeaderCoding.oneLine(name).replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\\", with: "_")
        if safe.unicodeScalars.contains(where: { !$0.isASCII }) {
            return "\"\(HeaderCoding.encode(safe).replacingOccurrences(of: "\r\n ", with: ""))\""
        }
        return "\"\(safe)\""
    }

    static func base64Lines(_ data: Data) -> String {
        data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
    }

    static func normalizeNewlines(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        return f
    }()

    static func rfc2822(_ d: Date) -> String { dateFormatter.string(from: d) }
}

/// Who a reply goes to, its subject and the quoted text, worked out the way most clients do.
public enum ReplyBuilder {
    public enum Mode: Sendable { case reply, replyAll, forward }

    public struct Draft: Sendable {
        public var to: [MailAddress]
        public var cc: [MailAddress]
        public var subject: String
        public var body: String
        public var inReplyTo: String?
        public var references: String?
    }

    public static func make(_ mode: Mode, to m: MailMessage, me: String, signature: String? = nil) -> Draft {
        let mine = me.lowercased()
        var to: [MailAddress] = []
        var cc: [MailAddress] = []
        var subject = m.subject

        switch mode {
        case .reply, .replyAll:
            subject = prefixed(subject, "Re:")
            let fromMe = m.from.email.lowercased() == mine
            let asked = m.replyTo.filter { $0.id != mine }
            // A form that names you as its own Reply-To still gets its answer.
            to = fromMe ? m.to : (asked.isEmpty ? [m.from] : asked)
            if mode == .replyAll {
                var seen = Set(to.map(\.id))
                seen.insert(mine)
                for a in (fromMe ? [] : m.to) + m.cc where !seen.contains(a.id) {
                    seen.insert(a.id)
                    cc.append(a)
                }
            }
        case .forward:
            subject = prefixed(subject, "Fwd:")
        }

        let sig = signature?.nonEmpty.map { "\n\n-- \n\($0)" } ?? ""
        let body: String
        switch mode {
        case .reply, .replyAll:
            // "\r\n" is one Character in Swift, so it has to go before splitting on "\n".
            let quoted = m.plainBody.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
            body = "\n\(sig)\n\nOn \(longDate(m.date)), \(m.from.readable) wrote:\n\(quoted)\n"
        case .forward:
            var lines = ["---------- Forwarded message ---------",
                         "From: \(m.from.readable)",
                         "Date: \(longDate(m.date))",
                         "Subject: \(m.subject)",
                         "To: \(m.to.map(\.readable).joined(separator: ", "))"]
            if !m.cc.isEmpty { lines.append("Cc: \(m.cc.map(\.readable).joined(separator: ", "))") }
            body = "\n\(sig)\n\n" + lines.joined(separator: "\n") + "\n\n" + m.plainBody + "\n"
        }

        let refs = [m.references, m.messageIdHeader].compactMap { $0?.nonEmpty }.joined(separator: " ")
        return Draft(
            to: to, cc: cc, subject: subject, body: body,
            inReplyTo: mode == .forward ? nil : m.messageIdHeader,
            references: mode == .forward ? nil : refs.nonEmpty
        )
    }

    /// "Re: Re: hi" stays "Re: hi"; "RE: hi" isn't prefixed again.
    public static func prefixed(_ subject: String, _ prefix: String) -> String {
        let s = subject.trimmed
        if s.lowercased().hasPrefix(prefix.lowercased()) { return s }
        if prefix == "Fwd:", s.lowercased().hasPrefix("fw:") { return s }
        return s.isEmpty ? prefix : "\(prefix) \(s)"
    }

    private static let longFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, MMM d, yyyy 'at' h:mm a"
        return f
    }()

    static func longDate(_ d: Date) -> String { longFormatter.string(from: d) }
}
