import Foundation
import Testing
@testable import PostKit

private func part(_ mime: String, _ body: String? = nil, name: String? = nil, headers: [String: String] = [:], id: String = "1",
                  attachment: String? = nil, parts: [[String: Any]]? = nil) -> [String: Any] {
    var p: [String: Any] = ["mimeType": mime, "partId": id, "filename": name ?? "",
                            "headers": ([("Content-Type", mime)] + headers.map { ($0.key, $0.value) }).map { ["name": $0.0, "value": $0.1] }]
    var b: [String: Any] = ["size": body?.utf8.count ?? 100]
    if let body { b["data"] = Data(body.utf8).base64URLEncodedString() }
    if let attachment { b["attachmentId"] = attachment }
    p["body"] = b
    if let parts { p["parts"] = parts }
    return p
}
private func parse(_ payload: [String: Any]) throws -> MailMessage {
    let o: [String: Any] = ["id": "m", "threadId": "m", "payload": payload]
    return MessageParser.parse(try JSONDecoder().decode(GmailMessage.self, from: JSONSerialization.data(withJSONObject: o)), accountId: "me@x.example")
}

/// Mail has to show all of itself: whatever isn't in the body has to be in the attachments.
@Suite struct NothingHiddenTests {
    @Test func aPictureTheTextDoesntUseIsAnAttachment() throws {
        let photo = part("image/jpeg", name: "beach.jpg", headers: ["Content-ID": "<p1>", "Content-Disposition": "inline"], id: "2", attachment: "a1")
        let unused = try parse(part("multipart/mixed", parts: [part("text/html", "<p>From my phone</p>"), photo]))
        #expect(unused.attachments.map(\.filename) == ["beach.jpg"])
        let used = try parse(part("multipart/related", parts: [part("text/html", "<img src=\"cid:p1\">"), photo]))
        #expect(used.attachments.isEmpty)
        #expect(used.inlineParts.count == 1)
        let plain = try parse(part("multipart/mixed", parts: [part("text/plain", "hi"), photo]))
        #expect(plain.attachments.count == 1)
    }

    @Test func textAfterAnAttachmentShows() throws {
        let m = try parse(part("multipart/mixed", parts: [part("text/plain", "Before"), part("application/pdf", name: "a.pdf", attachment: "x"), part("text/plain", "After")]))
        #expect(m.plainBody.contains("Before") && m.plainBody.contains("After"))
        #expect(m.attachments.count == 1)
    }

    @Test func aFooterInHTMLDoesntReplaceThePlainText() throws {
        let m = try parse(part("multipart/mixed", parts: [part("text/plain", "Lunch <at> noon?"), part("text/html", "<p>Scanned by IT</p>")]))
        #expect(m.html?.contains("Lunch &lt;at&gt; noon?") == true)
        #expect(m.html?.contains("Scanned by IT") == true)
        #expect(m.plainBody.contains("Lunch <at> noon?"))
    }

    @Test func alternativesAreStillOneBody() throws {
        let m = try parse(part("multipart/alternative", parts: [part("text/plain", "hello plain"), part("text/html", "<b>hello</b>")]))
        #expect(m.html == "<b>hello</b>")
        #expect(m.text == "hello plain")
    }

    @Test func anAttachedEmailStaysAnAttachment() throws {
        let eml = part("message/rfc822", name: "phish.eml", id: "2", attachment: "e", parts: [part("text/html", "<p>Your bank</p>", id: "2.1")])
        let m = try parse(part("multipart/mixed", parts: [part("text/html", "<p>Look at this</p>"), eml]))
        #expect(m.html?.contains("Your bank") == false)
        #expect(m.attachments.map(\.filename) == ["phish.eml"])
    }

    @Test func aBodyGmailLeavesOutIsAnAttachment() throws {
        #expect(try parse(part("text/html", attachment: "big")).attachments.count == 1)
    }

    @Test func calendarInvitesOpen() throws {
        #expect(try parse(part("multipart/mixed", parts: [part("text/calendar", "BEGIN:VCALENDAR")])).attachments.first?.filename == "invite.ics")
    }
}

@Suite struct ReplyTests {
    @Test func everyLineIsQuoted() throws {
        let r = ReplyBuilder.make(.reply, to: try parse(part("text/plain", "one\r\ntwo\r\n\r\nthree", headers: ["From": "a@x.example"])), me: "me@x.example")
        #expect(r.body.contains("> one\n> two\n>\n> three"))
    }

    @Test func aReplyAlwaysGoesToSomeone() throws {
        let m = try parse(part("text/plain", "x", headers: ["From": "form@x.example", "Reply-To": "me@x.example", "To": "me@x.example"]))
        #expect(ReplyBuilder.make(.reply, to: m, me: "me@x.example").to.map(\.email) == ["form@x.example"])
    }

    @Test func longThreadsKeepShortHeaderLines() {
        let refs = (0..<60).map { "<message-number-\($0)@mail.example.com>" }.joined(separator: " ")
        let raw = String(decoding: MessageBuilder.build(OutgoingMessage(from: MailAddress(email: "a@x.example"), to: [MailAddress(email: "b@x.example")],
                                                                        subject: String(repeating: "word ", count: 300), body: "x", references: refs)), as: UTF8.self)
        #expect(raw.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 998 })
        #expect(raw.replacingOccurrences(of: "\r\n ", with: " ").contains("References: " + refs))
    }
}

@Suite struct HeaderReadingTests {
    @Test func aLetterSplitAcrossEncodedWordsSurvives() {
        let b = Array("Zoë 你好".utf8)
        for cut in 1..<b.count {
            let w = [b[..<cut], b[cut...]].map { "=?UTF-8?B?\(Data($0).base64EncodedString())?=" }
            #expect(HeaderCoding.decode(w.joined(separator: " ")) == "Zoë 你好")
            #expect(HeaderCoding.decode(w.joined(separator: "\r\n ")) == "Zoë 你好")
        }
        #expect(HeaderCoding.decode("=?utf-8?Q?a?= =?iso-8859-1?Q?=E9?= b") == "aé b")
    }

    @Test func groupsReadAsTheirMembers() {
        #expect(MailAddress.parseList("Team: a@x.example, Bo <b@x.example>;").map(\.email) == ["a@x.example", "b@x.example"])
        #expect(MailAddress.parseList("undisclosed-recipients:;").isEmpty)
    }
}

/// Random and mangled input: nothing may crash, hang, or let a header or a script through. The seed is
/// fixed, so a failure can be run again.
@Suite struct FuzzTests {
    struct RNG: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
    }
    static func soup(_ bits: [String], _ n: Int, _ r: inout RNG) -> String { (0..<Int.random(in: 0...n, using: &r)).map { _ in bits.randomElement(using: &r)! }.joined() }

    @Test(arguments: 0..<8) func headers(seed: Int) {
        var r = RNG(s: UInt64(seed))
        let bits = ["\"", "\\", "(", ")", "<", ">", ",", ";", ":", "@", "=?utf-8?Q?", "=?UTF-8?B?", "?=", "=0D=0A", "\r\n", "\n", " ", "a", "ceo@bank.example", "Bcc: x@y.z", "=", "é", "👩‍👩‍👧‍👦", "\u{2028}", "\0", "==", "_"]
        for _ in 0..<1500 {
            let s = Self.soup(bits, 14, &r)
            let list = MailAddress.parseList(s)
            for a in list {
                #expect(MailAddress.parseList(a.typed).count <= 1 || !a.isValid, "\(s.debugDescription)")
            }
            let raw = String(decoding: MessageBuilder.build(OutgoingMessage(
                from: MailAddress(name: s, email: "me@x.example"), to: list, subject: s, body: "", inReplyTo: s, references: s,
                attachments: [.init(filename: s, mimeType: s, data: Data())])), as: UTF8.self)
            let head = raw.components(separatedBy: "\r\n\r\n")[0]
            #expect(!head.contains("\0"))
            for line in head.split(whereSeparator: \.isNewline).map(String.init) {
                #expect(line.first == " " || ["From", "To", "Subject", "Date", "In-Reply-To", "References", "MIME-Version", "Content-Type"].contains(String(line.prefix { $0 != ":" })), "\(s.debugDescription) → \(line)")
            }
            _ = AuthResults.parse(headers: ["mx.google.com; " + s], from: s)
            _ = UnsubscribeOptions.parse(header: s, post: s)
        }
    }

    @Test(arguments: 0..<8) func mailBodies(seed: Int) {
        var r = RNG(s: UInt64(seed) + 100)
        let bits = ["<", ">", "</", "/>", "<script>", "</script>", "<img ", "src=", "\"", "'", "onerror=alert(1) ", "style=", "url(", "https://x.example/a", "javascript:", "<style>", "</style>", "@import ", "<!--", "-->", "<![CDATA[", "&#x6a;", "&colon;", "expression(", "\\75 rl(", "<svg>", "<a href=", "<table bgcolor=red>", "é", "\0", "\n", " ", "x", "{", "}", ":", ";", "background:", "#fff", "<base href=", "<title>", "<textarea>", "cid:p"]
        for i in 0..<400 {
            let s = Self.soup(bits, 40, &r)
            for dark in [Config.DarkMail.off, .always] {
                let d = EmailDocument.render(html: s, text: nil, options: .init(sanitize: SanitizeOptions(), dark: dark)).info.html.lowercased()
                #expect(!d.contains("<script") && !d.contains("<base") && !d.contains("<svg"), "\(i): \(s.debugDescription)")
                let tz = HTMLTokenizer(d)
                for case .start(let name, let attrs, _) in tz.tokens() {
                    #expect(!attrs.contains { $0.name.hasPrefix("on") }, "\(name) in \(s.debugDescription)")
                }
            }
            _ = HTMLText.toPlainText(s)
            _ = PlainText.render(s, cleanLinks: true)
        }
    }

    @Test func hugeAndDeepMailIsQuick() {
        let start = Date()
        for s in [String(repeating: "<div>", count: 100_000), String(repeating: "<", count: 300_000), String(repeating: "<a href='", count: 50_000),
                  String(repeating: "((((", count: 50_000), String(repeating: "&#", count: 200_000), String(repeating: "/*", count: 100_000)] {
            _ = EmailDocument.render(html: s, text: nil, options: .init(sanitize: SanitizeOptions(), dark: .always))
            _ = EmailDocument.render(html: "<style>\(s)</style>", text: nil, options: .init(sanitize: SanitizeOptions(), dark: .always))
            _ = MailAddress.parseList(String(s.prefix(100_000)))
            _ = HeaderCoding.decode("=?" + s.prefix(100_000))
        }
        #expect(Date().timeIntervalSince(start) < 25)
    }

    @Test(arguments: 0..<4) func settings(seed: Int) throws {
        var r = RNG(s: UInt64(seed) + 200)
        let good = ConfigFile.encode(Config())
        for _ in 0..<400 {
            var d = good
            for _ in 0..<Int.random(in: 1...6, using: &r) { d[Int.random(in: 0..<d.count, using: &r)] = UInt8.random(in: 0...255, using: &r) }
            if let c = try? ConfigFile.parse(d) { #expect(try ConfigFile.parse(ConfigFile.encode(c)) == c) }
        }
    }
}
