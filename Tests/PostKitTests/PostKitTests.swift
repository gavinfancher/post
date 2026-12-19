import Foundation
import Testing
@testable import PostKit

@Suite struct AddressTests {
    @Test func parsesLists() {
        let list = MailAddress.parseList(#""Rivera, Sam" <sam@example.net>, jordan@example.org; Priya Shah <priya@work.example.org>"#)
        #expect(list.count == 3)
        #expect(list[0].name == "Rivera, Sam")
        #expect(list[0].email == "sam@example.net")
        #expect(list[0].shortName == "Sam")
        #expect(list[1].name == nil)
        #expect(list[2].displayName == "Priya Shah")
    }

    @Test func formatsForHeaders() {
        #expect(MailAddress(name: "Sam Rivera", email: "s@x.io").formatted == "Sam Rivera <s@x.io>")
        #expect(MailAddress(name: "Rivera, Sam", email: "s@x.io").formatted == #""Rivera, Sam" <s@x.io>"#)
        #expect(MailAddress(name: "Zoë", email: "z@x.io").formatted.hasPrefix("=?UTF-8?B?"))
    }

    @Test func spotsNamesThatHideAnotherAddress() {
        let a = MailAddress.parse(#""security@yourbank.example" <alerts@evil.example>"#)!
        #expect(a.nameHidesOtherAddress)
        #expect(!MailAddress(name: "Sam", email: "s@x.io").nameHidesOtherAddress)
    }
}

@Suite struct HeaderTests {
    @Test func decodesEncodedWords() {
        #expect(HeaderCoding.decode("=?UTF-8?B?Wm/Dqw==?= says hi") == "Zoë says hi")
        #expect(HeaderCoding.decode("=?ISO-8859-1?Q?caf=E9_au_lait?=") == "café au lait")
        #expect(HeaderCoding.decode("=?UTF-8?Q?a?= =?UTF-8?Q?b?=") == "ab")
    }

    @Test func roundTrips() {
        let s = "Ünïcødé subject that is long enough to need more than one encoded word, really"
        #expect(HeaderCoding.decode(HeaderCoding.encode(s).replacingOccurrences(of: "\r\n", with: "")) == s)
        #expect(HeaderCoding.encode("plain") == "plain")
    }
}

@Suite struct BuilderTests {
    @Test func buildsPlainMessage() {
        let m = OutgoingMessage(from: MailAddress(name: "Alex", email: "a@x.io"), to: [MailAddress(email: "b@y.io")],
                                bcc: [MailAddress(email: "c@z.io")], subject: "Hi", body: "line one\nline two",
                                inReplyTo: "<1@x>", references: "<0@x> <1@x>")
        let raw = String(decoding: MessageBuilder.build(m), as: UTF8.self)
        #expect(raw.contains("From: Alex <a@x.io>\r\n"))
        #expect(raw.contains("Bcc: c@z.io\r\n"))
        #expect(raw.contains("In-Reply-To: <1@x>\r\n"))
        #expect(raw.contains("Content-Type: text/plain; charset=\"UTF-8\""))
        let body = raw.components(separatedBy: "\r\n\r\n")[1].replacingOccurrences(of: "\r\n", with: "")
        #expect(String(decoding: Data(base64Encoded: body)!, as: UTF8.self) == "line one\r\nline two")
    }

    @Test func buildsAttachments() {
        let m = OutgoingMessage(from: MailAddress(email: "a@x.io"), to: [MailAddress(email: "b@y.io")], subject: "f", body: "see attached",
                                attachments: [OutgoingAttachment(filename: "notes.txt", mimeType: "text/plain", data: Data("hello".utf8))])
        let raw = String(decoding: MessageBuilder.build(m, boundary: "BOUND"), as: UTF8.self)
        #expect(raw.contains("multipart/mixed; boundary=\"BOUND\""))
        #expect(raw.contains("Content-Disposition: attachment; filename=\"notes.txt\""))
        #expect(raw.contains(Data("hello".utf8).base64EncodedString()))
        #expect(raw.hasSuffix("--BOUND--\r\n"))
    }

    @Test func repliesToTheRightPeople() {
        var msg = sampleMessage()
        msg.cc = [MailAddress(email: "me@x.io"), MailAddress(email: "c@x.io")]
        let r = ReplyBuilder.make(.replyAll, to: msg, me: "me@x.io")
        #expect(r.to.map(\.email) == ["sam@x.io"])
        #expect(Set(r.cc.map(\.email)) == ["b@x.io", "c@x.io"])
        #expect(r.subject == "Re: Plans")
        #expect(r.inReplyTo == "<m1@x>")
        #expect(r.body.contains("> hello there"))
        #expect(ReplyBuilder.make(.forward, to: msg, me: "me@x.io").subject == "Fwd: Plans")
        #expect(ReplyBuilder.prefixed("RE: Plans", "Re:") == "RE: Plans")
    }

    func sampleMessage() -> MailMessage {
        MailMessage(id: "1", threadId: "t", accountId: "me@x.io", from: MailAddress(name: "Sam", email: "sam@x.io"),
                    to: [MailAddress(email: "me@x.io"), MailAddress(email: "b@x.io")], cc: [], bcc: [], replyTo: [],
                    subject: "Plans", date: Date(), snippet: "", labelIds: [], html: nil, text: "hello there",
                    attachments: [], inlineParts: [], messageIdHeader: "<m1@x>", references: nil,
                    listUnsubscribe: nil, listUnsubscribePost: nil, auth: AuthResults(), sizeEstimate: 0)
    }
}

@Suite struct PrivacyTests {
    @Test func blocksRemoteImagesAndDropsTrackers() {
        let html = """
        <p>Hi</p><img src="https://cdn.example.com/hero.png" width="600">
        <img src="https://x.list-manage.com/track/open.php?u=1" width="1" height="1">
        <div style="background:url('https://cdn.example.com/bg.png')">x</div>
        <script>alert(1)</script><img src=x onerror="alert(2)">
        """
        let r = HTMLSanitizer.sanitize(html)
        #expect(!r.html.contains("cdn.example.com"))
        #expect(!r.html.contains("list-manage"))
        #expect(!r.html.contains("<script"))
        #expect(!r.html.contains("onerror"))
        #expect(r.trackers.count == 1)
        #expect(r.blockedRemote == 2)
    }

    @Test func allowsRemoteButStillDropsTrackers() {
        let html = #"<img src="https://cdn.example.com/hero.png"><img src="https://t.example/p.gif" style="display:none">"#
        let r = HTMLSanitizer.sanitize(html, options: SanitizeOptions(allowRemote: true))
        #expect(r.html.contains("cdn.example.com/hero.png"))
        #expect(!r.html.contains("t.example"))
        #expect(r.trackers.count == 1)
    }

    @Test func rewritesLinksAndFlagsMismatches() {
        let html = #"<a href="http://evil.example/login">https://www.mybank.example/verify</a> <a href="https://good.example/a?utm_source=x&amp;id=7">read</a>"#
        let r = HTMLSanitizer.sanitize(html)
        #expect(r.links.count == 2)
        #expect(r.links[0].claimedHost == "mybank.example")
        #expect(r.links[1].claimedHost == nil)
        #expect(r.links[1].url?.absoluteString == "https://good.example/a?id=7")
        #expect(r.html.contains(#"href="post-link:0""#))
        #expect(r.html.contains(#"title="https://good.example/a?id=7""#))
    }

    @Test func inlinesCidImages() {
        let r = HTMLSanitizer.sanitize(#"<img src="cid:logo@x">"#, options: SanitizeOptions(inlineImages: ["logo@x": "data:image/png;base64,AAAA"]))
        #expect(r.html.contains("data:image/png;base64,AAAA"))
    }

    @Test func cleansAndUnwrapsLinks() {
        let u = URL(string: "https://www.google.com/url?q=https://site.example/page?utm_medium=email%26x%3D1&sa=D")!
        #expect(LinkCleaner.clean(u).absoluteString == "https://site.example/page?x=1")
        #expect(LinkCleaner.clean(URL(string: "https://a.example/?fbclid=1&gclid=2")!).absoluteString == "https://a.example/")
        #expect(LinkCleaner.site("mail.bbc.co.uk") == "bbc.co.uk")
        #expect(LinkCleaner.claimedHostMismatch(text: "docs.example.com", url: URL(string: "https://www.example.com/x")!) == nil)
    }

    @Test func documentHasStrictPolicy() {
        let r = EmailDocument.render(html: "<html><head><style>p{color:red}</style></head><body><p>hi</p></body></html>", text: nil,
                                     options: .init(sanitize: SanitizeOptions()))
        #expect(r.html.contains("default-src 'none'"))
        #expect(r.html.contains("p{color:red}"))
        #expect(!r.html.contains("https: http:"))
    }

    @Test func foldsPlainTextQuotes() {
        let r = EmailDocument.render(html: nil, text: "Sounds good.\n\nOn Tue, Sam wrote:\n> want to go?\n> ok", options: .init(sanitize: SanitizeOptions()))
        #expect(r.hasQuotedText)
        #expect(r.html.contains("gmail_quote"))
    }

    @Test func parsesUnsubscribe() {
        let u = UnsubscribeOptions.parse(header: "<mailto:u@list.example?subject=unsubscribe>, <https://list.example/u/1>", post: "List-Unsubscribe=One-Click")!
        #expect(u.oneClick)
        #expect(u.web?.host == "list.example")
        #expect(UnsubscribeOptions.mailtoParts(u.mailto!).subject == "unsubscribe")
    }

    @Test func readsOnlyGmailsAuthResults() {
        let a = AuthResults.parse(headers: ["mx.google.com; dkim=pass header.i=@x; spf=pass; dmarc=pass", "evil; dmarc=fail"])
        #expect(a.verdict == .pass)
        #expect(AuthResults.parse(headers: ["evil.example; dmarc=pass"]).verdict == .unknown)
        #expect(AuthResults.parse(headers: ["mx.google.com; spf=fail; dmarc=fail"]).verdict == .fail)
    }
}

@Suite struct DemoTests {
    @Test func demoParsesEndToEnd() async throws {
        let demo = DemoMailService(email: "me@example.com", seed: .personal)
        let inbox = try await demo.listThreads(labelIds: ["INBOX"], query: nil, pageToken: nil, max: 50)
        #expect((inbox.threads ?? []).count >= 6)
        let t = try await demo.thread(id: "tp3", format: .full)
        let msgs = t.messages!.map { MessageParser.parse($0, accountId: "me@example.com") }
        #expect(msgs.count == 3)
        #expect(msgs[0].from.name == "Sam Rivera")
        #expect(msgs[2].text?.contains("creek crossing") == true)
        let summary = MessageParser.summary(t, accountId: "me@example.com")!
        #expect(summary.isUnread && summary.isStarred)
        #expect(summary.senders.count == 3)

        let receipt = MessageParser.parse(try await demo.message(id: "p4", full: true), accountId: "me@example.com")
        #expect(receipt.attachments.first?.filename == "receipt-48213.csv")
        #expect(receipt.html != nil)

        let unread = try await demo.listThreads(labelIds: [], query: "is:unread", pageToken: nil, max: 50)
        #expect((unread.threads ?? []).allSatisfy { $0.id != "tp11" }) // spam stays out of searches
    }

    @Test func demoSendsAndDrafts() async throws {
        let demo = DemoMailService(email: "me@example.com", seed: .work)
        let raw = MessageBuilder.build(OutgoingMessage(from: MailAddress(email: "me@example.com"), to: [MailAddress(email: "x@y.io")], subject: "Yo", body: "hey there"))
        let sent = try await demo.send(raw: raw, threadId: nil)
        let parsed = MessageParser.parse(sent, accountId: "me@example.com")
        #expect(parsed.subject == "Yo")
        #expect(parsed.text == "hey there")
        let d = try await demo.saveDraft(id: nil, raw: raw, threadId: nil)
        #expect(try await demo.drafts().count == 1)
        try await demo.deleteDraft(id: d.id)
        #expect(try await demo.drafts().isEmpty)
    }
}
