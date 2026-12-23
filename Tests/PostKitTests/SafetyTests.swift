import Foundation
import Network
import Testing
@testable import PostKit

// Each of these was a real hole or bug (audit, December 2026).

/// Answers every request with one status, and counts them.
private final class StubServer: URLProtocol {
    nonisolated(unsafe) static var hits = 0
    nonisolated(unsafe) static var status = 503
    nonisolated(unsafe) static var body = "{}"
    nonisolated(unsafe) static var drops = false
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func startLoading() {
        Self.hits += 1
        if Self.drops { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return }
        let r = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: ["Retry-After": "0"])!
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func message(_ headers: [String: String]) throws -> MailMessage {
    let o: [String: Any] = ["id": "m", "threadId": "m", "payload": ["mimeType": "text/plain", "headers": headers.map { ["name": $0.key, "value": $0.value] }]]
    return MessageParser.parse(try JSONDecoder().decode(GmailMessage.self, from: JSONSerialization.data(withJSONObject: o)), accountId: "me@x.example")
}

/// The headers post would send in a reply, by way of the To field, as the app does it.
private func replyHeaders(to headers: [String: String]) throws -> [String] {
    let r = ReplyBuilder.make(.reply, to: try message(headers), me: "me@x.example")
    let out = OutgoingMessage(from: MailAddress(email: "me@x.example"), to: MailAddress.parseList(r.to.map(\.typed).joined(separator: ", ")),
                              subject: r.subject, body: "hi", inReplyTo: r.inReplyTo, references: r.references)
    return String(decoding: MessageBuilder.build(out), as: UTF8.self).components(separatedBy: "\r\n\r\n")[0].components(separatedBy: "\r\n")
}

@Suite struct LinkSafetyTests {
    @Test(arguments: ["file:///System/Applications/Calculator.app", "smb://evil.example/share", "ssh://evil.example", "javascript:alert(1)"])
    func redirectsOnlyLeadToWebPages(target: String) {
        for wrapper in ["https://www.google.com/url?q=", "https://l.facebook.com/l.php?u=", "https://href.li/?"] {
            let link = HTMLSanitizer.sanitize("<a href=\"\(wrapper)\(target)\">Read more</a>").links.first?.url
            #expect(link == nil || link?.scheme == "https", "\(wrapper)\(target) → \(link?.absoluteString ?? "")")
        }
        let plain = PlainText.render("see https://www.google.com/url?q=\(target) ok", cleanLinks: true)
        #expect(plain.links.values.allSatisfy { $0.url?.scheme == "https" })
    }

    @Test func webRedirectsAreStillUnwrapped() {
        let l = HTMLSanitizer.sanitize("<a href=\"https://www.google.com/url?q=https://shop.example/a\">x</a>").links
        #expect(l.first?.url?.absoluteString == "https://shop.example/a")
    }
}

@Suite struct HeaderSafetyTests {
    @Test func hiddenLineBreaksCantAddHeaders() throws {
        for h in [["From": "Eve <eve@evil.example>", "Subject": "=?utf-8?Q?Lunch=3F=0D=0ABcc:_spy@evil.example?="],
                  ["From": "=?utf-8?Q?Eve=0D=0ABcc:_spy=40evil.example=0D=0AX:_y?= <eve@evil.example>", "Subject": "hi"],
                  ["From": "Eve <eve@evil.example>", "Subject": "=?utf-8?Q?a=0ABcc:_spy@evil.example=E2=80=A8?="],
                  ["From": "Eve <eve@evil.example>", "Subject": "hi", "Message-ID": "<a@b>\r\nBcc: spy@evil.example"]] {
            let names = try replyHeaders(to: h).map { $0.lowercased() }
            #expect(!names.contains { $0.hasPrefix("bcc:") || $0.hasPrefix("x:") }, "\(names)")
        }
    }

    @Test func unsubscribeLinksCantAddHeaders() {
        let p = UnsubscribeOptions.mailtoParts(URL(string: "mailto:l@evil.example?subject=x%0D%0ABcc:%20victim@corp.example")!)
        let raw = MessageBuilder.build(OutgoingMessage(from: MailAddress(email: "me@x.example"), to: MailAddress.parseList(p.to), subject: p.subject, body: "b"))
        #expect(!String(decoding: raw, as: UTF8.self).contains("\r\nBcc:"))
    }

    @Test func aNameCantAddARecipient() throws {
        let to = try replyHeaders(to: ["From": "\"spy@evil.example, Boss\" <boss@corp.example>", "Subject": "hi"]).first { $0.hasPrefix("To:") }!
        #expect(MailAddress.parseList(String(to.dropFirst(3))).map(\.email) == ["boss@corp.example"])
    }

    @Test(arguments: ["Rivera, Sam", "Sam \"Ace\" Rivera", "a\\b", "Zoë, Q", "plain", "Sam (work)", "x <y@z.example>"])
    func namesSurviveTheAddressField(name: String) {
        let a = MailAddress(name: name, email: "sam@x.example")
        #expect(MailAddress.parseList(a.typed + ", " + a.typed) == [a, a])
        #expect(MailAddress.parseList(a.formatted).map(\.email) == ["sam@x.example"])
    }
}

@Suite struct SenderTests {
    @Test(arguments: ["evil@evil.example (=?utf-8?Q?=3Cceo=40bank.example=3E?=)", "<evil@evil.example> (<ceo@bank.example>)",
                      "\"Bank <ceo@bank.example>\" <evil@evil.example>", "=?utf-8?Q?Bank_=3Cceo=40bank.example=3E?= <evil@evil.example>",
                      "\"a\\\" <ceo@bank.example>\" <evil@evil.example>", "(a (<ceo@bank.example>) b) <evil@evil.example>"])
    func theAddressIsTheRealOne(from: String) throws {
        #expect(try message(["From": from]).from.email == "evil@evil.example")
    }

    @Test func ordinaryAddressesStillRead() {
        #expect(MailAddress.parse("Sam :( <sam@x.example>")?.email == "sam@x.example")
        #expect(MailAddress.parse("5\" Pipes <a@x.example>")?.email == "a@x.example")
        #expect(MailAddress.parse("sam@x.example (Sam Rivera)") == MailAddress(name: "Sam Rivera", email: "sam@x.example"))
        #expect(MailAddress.parse("=?utf-8?Q?Zo=C3=AB?= <z@x.example>")?.name == "Zoë")
        #expect(MailAddress.parse("\"=?utf-8?Q?Zo=C3=AB?=\" <z@x.example>")?.name == "Zoë")
    }

    private func verdict(_ h: String, from: String = "bank.example") -> AuthResults.Verdict {
        AuthResults.parse(headers: ["mx.google.com; " + h], from: from).verdict
    }

    @Test func aForgedReturnAddressEarnsNothing() {
        #expect(verdict("spf=pass (google.com: domain of dmarc=pass@evil.example designates 192.0.2.1 as permitted sender) smtp.mailfrom=\"dmarc=pass\"@evil.example; dmarc=fail (p=NONE) header.from=bank.example") == .fail)
        #expect(verdict("spf=pass smtp.mailfrom=\"x; dmarc=pass header.from=bank.example\"@evil.example") != .pass)
        #expect(verdict("spf=pass (a \\) ; dmarc=pass header.from=bank.example) smtp.mailfrom=a@evil.example") != .pass)
        #expect(verdict("spf=pass (a (b) ; dmarc=pass header.from=bank.example) smtp.mailfrom=a@evil.example") != .pass)
    }

    @Test func thePassHasToBeForTheSendersDomain() {
        #expect(verdict("dkim=pass header.i=@evil.example header.s=s; spf=pass smtp.mailfrom=x@evil.example") == .unknown)
        #expect(verdict("dkim=pass header.i=@evil.example; dkim=pass header.i=@bank.example") == .pass)
        #expect(verdict("spf=pass (google.com: ok) smtp.mailfrom=bounce@mail.bank.example") == .pass)
        #expect(verdict("dkim=pass header.i=@a.github.io", from: "b.github.io") == .unknown)
        #expect(verdict("dkim=pass header.i=@bank.example; spf=pass smtp.mailfrom=x@bank.example; dmarc=pass (p=REJECT) header.from=bank.example") == .pass)
        #expect(verdict("spf=softfail smtp.mailfrom=x@evil.example; dmarc=fail header.from=bank.example") == .fail)
        #expect(verdict("dkim=neutral; spf=softfail smtp.mailfrom=x@evil.example") == .fail)
    }

    @Test func demoMailIsStillVerified() async throws {
        let demo = DemoMailService(email: "me@example.com", seed: .personal)
        let v = try await demo.thread(id: "tp3", format: .full).messages!.map { MessageParser.parse($0, accountId: "me@example.com").auth.verdict }
        #expect(v.allSatisfy { $0 == .pass })
    }
}

@Suite(.serialized) struct SendingTests {
    private func client() -> GmailClient {
        let t = OAuthTokens(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture, scope: nil)
        StubServer.hits = 0; StubServer.body = "{}"; StubServer.drops = false
        return GmailClient(tokens: TokenManager(config: OAuthClientConfig(clientId: "x", clientSecret: "y"), email: "me", tokens: t), protocols: [StubServer.self])
    }
    private func isUnconfirmed(_ e: Error?) -> Bool { if case GmailError.unconfirmed? = e { return true }; return false }

    @Test func aMessageIsNeverSentTwice() async {
        for status in [500, 503] {
            let c = client()
            StubServer.status = status
            var error: Error?
            do { _ = try await c.send(raw: Data("x".utf8), threadId: nil) } catch let e { error = e }
            #expect(StubServer.hits == 1)
            #expect(isUnconfirmed(error))
        }
        let c = client()
        StubServer.drops = true
        var error: Error?
        do { _ = try await c.send(raw: Data("x".utf8), threadId: nil) } catch let e { error = e }
        #expect(StubServer.hits == 1)
        #expect(isUnconfirmed(error))
    }

    @Test func newDraftsArentDoubled() async {
        let c = client()
        StubServer.status = 503
        _ = try? await c.saveDraft(id: nil, raw: Data("x".utf8), threadId: nil)
        #expect(StubServer.hits == 1)
    }

    @Test func safeRequestsStillRetry() async {
        let c = client()
        StubServer.status = 503
        try? await c.trashThread(id: "t")
        #expect(StubServer.hits == 4)
    }

    @Test func slowDownIsRetriedAndRefusalIsNot() async {
        var c = client()
        StubServer.status = 403
        StubServer.body = #"{"error":{"message":"slow","errors":[{"reason":"userRateLimitExceeded"}]}}"#
        _ = try? await c.labelList()
        #expect(StubServer.hits == 4)
        c = client()
        StubServer.body = #"{"error":{"message":"no","errors":[{"reason":"insufficientPermissions"}]}}"#
        _ = try? await c.labelList()
        #expect(StubServer.hits == 1)
    }

    @Test func anEndedSignInIsRecognized() {
        func error(_ body: String, refresh: String?) -> Error? {
            do { _ = try OAuth.tokens(from: Data(body.utf8), status: 400, previousRefresh: refresh); return nil } catch let e { return e }
        }
        #expect(GmailError.isSignInEnded(error(#"{"error":"invalid_grant","error_description":"Token has been expired or revoked."}"#, refresh: "r")!))
        #expect(!GmailError.isSignInEnded(error(#"{"error":"temporarily_unavailable"}"#, refresh: "r")!))
        #expect(!GmailError.isSignInEnded(error("<html>502</html>", refresh: "r")!))
    }
}

@Suite struct SignInPageTests {
    @Test func onlyGooglesAnswerEndsTheSignIn() async throws {
        let server = try LoopbackServer(state: "right")
        let port = try await server.start()
        defer { server.stop() }
        func get(_ path: String) async throws -> Int {
            let (_, r) = try await URLSession(configuration: .ephemeral).data(from: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            return (r as! HTTPURLResponse).statusCode
        }
        #expect(try await get("/?error=access_denied") == 404)
        #expect(try await get("/?code=x&state=wrong") == 404)
        #expect(try await get("/?code=x&state=right") == 200)
        #expect(try await server.waitForCallback(timeout: 5) == "/?code=x&state=right")
    }
}

@Suite struct StoredMailTests {
    private func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("post-safety-\(UUID().uuidString)") }
    private var plain: Config.Cache { var c = Config.Cache(); c.encrypt = false; return c }
    private func mail(_ id: String) throws -> [GmailMessage] {
        [try JSONDecoder().decode(GmailMessage.self, from: Data(#"{"id":"\#(id)","threadId":"\#(id)"}"#.utf8))]
    }

    @Test func removingAnAccountEmptiesBothCaches() async throws {
        let d = folder()
        defer { try? FileManager.default.removeItem(at: d) }
        let open = try MailCache(url: d.appendingPathComponent("a.sqlite"), config: plain)
        let other = try MailCache(url: d.appendingPathComponent("b.sqlite"), config: plain)
        for c in [open, other] { for a in ["gone", "kept"] { await c.putMessages(account: a, try mail(a)) } }
        await open.forget(account: "gone")
        MailCache.forget(account: "gone", at: other.url)
        #expect(await open.stats().messages == 1)
        #expect(await other.stats().messages == 1)
        // A download still finishing can't put it back, until the account is.
        await open.putMessages(account: "gone", try mail("late"))
        await open.setMeta("loaded:gone", "x")
        #expect(await open.stats().messages == 1)
        #expect(await open.meta("loaded:gone") == nil)
        await open.welcome(account: "gone")
        await open.putMessages(account: "gone", try mail("back"))
        #expect(await open.stats().messages == 2)
        await open.close()
        await open.putMessages(account: "kept", try mail("after"))
        #expect(await open.stats().messages == 2)
    }

    @Test func turningEncryptionOnClearsWhatWasReadable() async throws {
        let d = folder()
        defer { try? FileManager.default.removeItem(at: d) }
        let c = try MailCache(url: d.appendingPathComponent("a.sqlite"), config: plain)
        await c.putMessages(account: "me", try mail("1"))
        MailCache.clear(at: c.url, unlessEncrypted: false)
        #expect(await c.stats().messages == 1)
        MailCache.clear(at: c.url, unlessEncrypted: true)
        #expect(await c.stats().messages == 0)
    }

    @Test func savedAttachmentsAreMarkedAsDownloaded() throws {
        let d = folder()
        defer { try? FileManager.default.removeItem(at: d) }
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let f = d.appendingPathComponent("a.command")
        try Data("x".utf8).write(to: f)
        #expect(getxattr(f.path, "com.apple.quarantine", nil, 0, 0, 0) < 0)
        Quarantine.mark(f)
        #expect(getxattr(f.path, "com.apple.quarantine", nil, 0, 0, 0) > 0)
    }

    @Test func aBrokenConfigIsNoticed() throws {
        let d = folder()
        defer { try? FileManager.default.removeItem(at: d) }
        let f = d.appendingPathComponent("config.json")
        #expect(!ConfigFile.isUnreadable(at: f))
        try ConfigFile.save(Config(), to: f)
        #expect(!ConfigFile.isUnreadable(at: f))
        try Data("{\"rules\": [,}".utf8).write(to: f)
        #expect(ConfigFile.isUnreadable(at: f))
    }
}

@Suite struct ListTests {
    @Test func anEmailIsNeverListedTwice() {
        func row(_ id: String, _ t: Double) -> ThreadSummary {
            ThreadSummary(key: ThreadKey(accountId: "a", threadId: id), subject: "", snippet: "", date: Date(timeIntervalSince1970: t),
                          senders: [], recipients: [], messageCount: 1, labelIds: [], hasAttachments: false, hasDraft: false)
        }
        let r = MailSync.merge([row("1", 3), row("2", 2), row("2", 2), row("3", 1)], ends: [:])
        #expect(r.shown.map(\.key.threadId) == ["1", "2", "3"])
    }

    @Test func mailCantReplaceThePageItself() {
        let html = HTMLSanitizer.sanitize("<img name=\"body\" src=\"data:image/gif;base64,AA==\"><a name='images'>x</a>").html
        #expect(!html.contains("name="))
    }
}
