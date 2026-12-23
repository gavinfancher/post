import Foundation
import Testing
@testable import PostKit

@Suite struct RuleTests {
    let me = "me@example.com"
    let doordash = Config.Rule(name: "DoorDash", when: .init(from: "doordash.com"), then: .init(markRead: true))

    @Test func ruleBecomesTheFilterYoudExpect() {
        let f = RuleSync.filter(for: doordash, folders: [:])!
        #expect(f.criteria.from == "doordash.com")
        #expect(f.action.addLabelIds == nil)
        #expect(Set(f.action.removeLabelIds ?? []) == ["INBOX", "UNREAD"])
        // Every rule files mail away: the folder's label goes on and the inbox comes off.
        let ci = Config.Rule(when: .init(from: "notifications@github.com", subject: "Run failed"), then: .init(folder: "org/homelab/ghaction"))
        let g = RuleSync.filter(for: ci, folders: ["org/homelab/ghaction": "Label_5"])!
        #expect(g.action.addLabelIds == ["Label_5"])
        #expect(g.action.removeLabelIds == ["INBOX"])
        #expect(RuleSync.filter(for: ci, folders: [:]) == nil) // no such folder yet
        #expect(RuleSync.filter(for: Config.Rule(when: .init(from: "x")), folders: [:])?.action.removeLabelIds == ["INBOX"]) // just Archive
        #expect(RuleSync.filter(for: Config.Rule(then: .init(star: true)), folders: [:]) == nil) // which mail?
    }

    @Test func describesItselfInParts() {
        let r = Config.Rule(when: .init(from: "doordash.com", subject: "Your order"), then: .init(folder: "Food", markRead: true))
        #expect(r.conditions == ["from doordash.com", "subject “Your order”"])
        #expect(r.actions == ["move to Food", "mark read"]) // where it goes comes first
        #expect(r.summary == "from doordash.com, subject “Your order” → move to Food, mark read")
        #expect(Config.Rule().conditions.isEmpty)
        #expect(Config.Rule().summary == "(which mail?) → Archive")
    }

    @Test func fileFormatIsJustWhatYouSet() throws {
        let data = try JSONEncoder().encode(doordash)
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains("\"markRead\":true"))
        #expect(!json.contains("star"))        // unset things aren't written
        #expect(!json.contains("enabled"))     // nor the default
        let back = try ConfigFile.parse(Data(#"{"rules": [{"name": "DoorDash", "when": {"from": "doordash.com"}, "then": {"markRead": true}}]}"#.utf8))
        #expect(back.rules == [doordash])
    }

    @Test func applyMakesGmailMatchAndThenLeavesItAlone() async throws {
        let demo = DemoMailService(email: me, seed: .personal)
        let gmail = CountingService(demo)
        var plan = try await RuleSync.apply(rules: [doordash], account: me, service: gmail)
        #expect(plan.inStep == 1 && plan.isEmpty)
        #expect(await gmail.counter.calls["filters.create"] == 1)
        plan = try await RuleSync.apply(rules: [doordash], account: me, service: gmail)
        #expect(plan.inStep == 1)
        #expect(await gmail.counter.calls["filters.create"] == 1) // already there: nothing made twice
    }

    @Test func editingARuleReplacesItsFilter() async throws {
        let demo = DemoMailService(email: me, seed: .personal)
        try await RuleSync.apply(rules: [doordash], account: me, service: demo)
        // A filter someone made in Gmail on the web: post must not touch it.
        _ = try await demo.createFilter(GmailFilter(criteria: .init(from: "boss@work.com"), action: .init(addLabelIds: ["STARRED"])))
        var edited = doordash
        edited.then.star = true
        let plan = try await RuleSync.apply(rules: [edited], previous: [doordash], account: me, service: demo)
        let filters = try await demo.filters()
        #expect(filters.count == 2)
        #expect(filters.contains { $0.criteria.from == "doordash.com" && $0.action.addLabelIds == ["STARRED"] })
        #expect(plan.unknown.count == 1 && plan.unknown[0].criteria.from == "boss@work.com")
        // Turned off: out of Gmail, still in the config.
        var off = edited
        off.enabled = false
        try await RuleSync.apply(rules: [off], previous: [edited], account: me, service: demo)
        #expect(try await demo.filters().count == 1)
    }

    @Test func missingFoldersAreMadeWithTheirParents() async throws {
        let demo = DemoMailService(email: me, seed: .personal)
        let rule = Config.Rule(when: .init(from: "github.com"), then: .init(folder: "dev/ci/runs"))
        let plan = try await RuleSync.apply(rules: [rule], account: me, service: demo)
        let names = Set(try await demo.labelList().map(\.name))
        #expect(names.isSuperset(of: ["dev", "dev/ci", "dev/ci/runs"]))
        #expect(plan.inStep == 1 && plan.isEmpty)
    }

    @Test func rulesForOtherAccountsStayOut() async throws {
        let demo = DemoMailService(email: me, seed: .personal)
        var r = doordash
        r.account = "work@example.org"
        let plan = try await RuleSync.apply(rules: [r], account: me, service: demo)
        #expect(plan.inStep == 0)
        #expect(try await demo.filters().isEmpty)
    }

    @Test func gmailFiltersComeBackAsTheSameRules() {
        let ci = Config.Rule(name: "x", account: me, when: .init(from: "github.com", words: "\"ci run\""), then: .init(folder: "org/ci", markRead: true))
        for r in [doordash, ci] {
            var rule = r
            rule.account = me
            let f = RuleSync.filter(for: rule, folders: ["org/ci": "L1"])!
            let back = RuleSync.rule(from: f, folders: ["L1": "org/ci"], account: me)!
            #expect(back.when == rule.when)
            #expect(back.then == rule.then)
        }
        // Things post can't say aren't turned into something else.
        let sized = GmailFilter(criteria: .init(from: "a", size: 1000, sizeComparison: "larger"), action: .init(removeLabelIds: ["INBOX"]))
        #expect(RuleSync.rule(from: sized, folders: [:], account: me) == nil)
        // A filter that leaves mail in the inbox comes back as a rule that keeps it there, and round-trips.
        let staysInInbox = GmailFilter(criteria: .init(from: "a"), action: .init(addLabelIds: ["L1", "STARRED"]))
        let kept = RuleSync.rule(from: staysInInbox, folders: ["L1": "ast"], account: me)
        #expect(kept?.then.keepInInbox == true && kept?.then.folder == "ast" && kept?.then.star == true)
        #expect(kept.flatMap { RuleSync.filter(for: $0, folders: ["ast": "L1"]) }.map { RuleSync.key($0) } == RuleSync.key(staysInInbox))
        let twoLabels = GmailFilter(criteria: .init(from: "a"), action: .init(addLabelIds: ["L1", "L2"], removeLabelIds: ["INBOX"]))
        #expect(RuleSync.rule(from: twoLabels, folders: ["L1": "a", "L2": "b"], account: me) == nil)
    }

    @Test func searchForExistingMail() {
        let r = Config.Rule(when: .init(from: "doordash.com", subject: "your order", without: "receipt", hasAttachment: true))
        #expect(RuleSync.query(for: r) == "from:doordash.com subject:(your order) -receipt has:attachment")
    }
}

@Suite struct OAuthClientTests {
    @Test func pastedClientIdsAreTidied() {
        let id = "123456789012-a9sbr0abc.apps.googleusercontent.com"
        for pasted in ["https://\(id)", " \(id)/ ", "\"\(id)\"", "http://\(id)\n"] {
            let c = OAuthClientConfig(clientId: pasted, clientSecret: " GOCSPX-abc ")
            #expect(c.clientId == id)
            #expect(c.clientSecret == "GOCSPX-abc")
            #expect(c.looksValid)
        }
        #expect(!OAuthClientConfig(clientId: "my-client", clientSecret: "x").looksValid)
        #expect(!OAuthClientConfig(clientId: id, clientSecret: "").looksValid)
    }
}

@Suite struct DarkMailTests {
    let text = ##"<div style="font-family:Arial;color:#000000;background-color:#ffffff"><p>Gavin,</p><p style="color:rgb(0,0,0)">Thanks for your interest.</p></div>"##
    let newsletter = ##"<table bgcolor="#0b2545" width="600"><tr><td style="background-color:#13315c;color:#fff">Big sale</td></tr></table>"##

    @Test func textMailIsNotDesigned() {
        #expect(!EmailDocument.isDesigned(text))                       // black text on white: just text
        #expect(EmailDocument.isDesigned(newsletter))
        #expect(EmailDocument.isDesigned(##"<div style="background: url(x.png)">"##))
        #expect(!EmailDocument.isDesigned(##"<td style="background:transparent">"##))
    }

    @Test func tablesKeepTheirPaddingAndCorners() {
        for (html, designed) in [(text, false), (newsletter, true)] {
            let page = EmailDocument.render(html: html, text: nil, options: .init(sanitize: SanitizeOptions())).html
            #expect(!page.contains("border-collapse")) // it would switch both off
            #expect(page.contains(EmailDocument.fullWidthCSS) == designed)
        }
    }

    @Test func autoDrawsTextMailDarkAndLeavesNewslettersAlone() {
        func render(_ html: String, _ d: Config.DarkMail) -> EmailDocument.Rendered {
            EmailDocument.render(html: html, text: nil, options: .init(sanitize: SanitizeOptions(), dark: d))
        }
        #expect(render(text, .auto).isDark)
        #expect(render(text, .auto).html.contains("#161817"))
        #expect(!render(newsletter, .auto).isDark)
        #expect(render(newsletter, .auto).html.contains("#13315c"))
        #expect(!render(newsletter, .always).html.contains("filter:")) // pictures are never recolored
        #expect(render(newsletter, .always).isDark)
        #expect(!render(text, .off).isDark)
    }

    @Test func showsDarkAgreesWithWhatIsDrawn() {
        for mode in Config.DarkMail.allCases {
            for html in [text, newsletter] {
                let r = EmailDocument.render(html: html, text: nil, options: .init(sanitize: SanitizeOptions(), dark: mode))
                #expect(r.isDesigned == (html == newsletter))
                #expect(r.isDark == mode.showsDark(designed: r.isDesigned))
            }
        }
    }

    @Test func sendersAreReadByAddressInAnyCase() throws {
        let c = try ConfigFile.parse(Data(#"{"reading": {"darkMailSenders": {"News@Example.com": "always", "a@b.c": "off"}}}"#.utf8))
        #expect(c.reading.darkMailSenders == ["news@example.com": .always, "a@b.c": .off])
        #expect(try ConfigFile.parse(ConfigFile.encode(c)) == c)
        #expect(throws: ConfigError.self) { try ConfigFile.parse(Data(#"{"reading": {"darkMailSenders": {"a@b.c": "maybe"}}}"#.utf8)) }
    }
}

@Suite struct MessageModeTests {
    @Test func eachEmailIsItsOwnRow() async throws {
        let demo = DemoMailService(email: "a@example.com", seed: .personal)
        let threads = try await demo.listThreads(labelIds: [], query: nil, pageToken: nil, max: 100)
        let s = MessageModeService(demo)
        let rows = try await s.listThreads(labelIds: [], query: nil, pageToken: nil, max: 100)
        #expect((rows.threads ?? []).count > (threads.threads ?? []).count) // the demo has multi-message threads

        // A row is one email, and keeps its real conversation for replies.
        let id = try #require(rows.threads?.first?.id)
        let t = try await s.thread(id: id, format: .full)
        #expect(t.messages?.count == 1)
        let m = try #require(t.messages?.first)
        #expect(m.threadId == id && m.conversationId != nil)
        #expect(MessageParser.parse(m, accountId: "a").replyThreadId == m.conversationId)
    }

    @Test func archivingOneEmailLeavesTheRestOfItsConversation() async throws {
        let demo = DemoMailService(email: "a@example.com", seed: .personal)
        let s = MessageModeService(demo)
        // A conversation with more than one email in the inbox.
        let inbox = try await demo.listMessages(labelIds: [Gmail.inbox], query: nil, pageToken: nil, max: 100).messages ?? []
        let byThread = Dictionary(grouping: inbox, by: { $0.threadId ?? "" })
        guard let (_, refs) = byThread.first(where: { $0.value.count > 1 }) else { return }
        try await s.modifyThread(id: refs[0].id, add: [], remove: [Gmail.inbox])
        let after = Set((try await demo.listMessages(labelIds: [Gmail.inbox], query: nil, pageToken: nil, max: 100).messages ?? []).map(\.id))
        #expect(!after.contains(refs[0].id))
        #expect(after.contains(refs[1].id))
    }

    @Test func historyTouchesMessagesAndUnchangedRowsAreNotRefetched() async throws {
        let demo = DemoMailService(email: "a@example.com", seed: .personal)
        let s = MessageModeService(demo)
        let first = try await s.listThreads(labelIds: [Gmail.inbox], query: nil, pageToken: nil, max: 50).threads ?? []
        let again = try await s.listThreads(labelIds: [Gmail.inbox], query: nil, pageToken: nil, max: 50).threads ?? []
        #expect(first.map(\.historyId) == again.map(\.historyId)) // nothing changed: same versions
        let h = try await demo.profile().historyId ?? "0"
        try await demo.modifyMessage(id: first[0].id, add: [Gmail.starred], remove: [])
        let d = try await s.history(since: h)
        #expect(d.touchedThreads.contains(first[0].id))
        let third = try await s.listThreads(labelIds: [Gmail.inbox], query: nil, pageToken: nil, max: 50).threads ?? []
        #expect(third[0].historyId != first[0].historyId)
        #expect(third[1].historyId == first[1].historyId)
    }
}

@Suite struct DeleteFolderTests {
    @Test func deletingAFolderKeepsItsMail() async throws {
        let demo = DemoMailService(email: "a@example.com", seed: .personal)
        let label = try #require(try await demo.labelList().first { $0.name == "newsletters" })
        let before = try await demo.listMessages(labelIds: [label.id], query: nil, pageToken: nil, max: 100).messages ?? []
        #expect(!before.isEmpty)
        try await demo.deleteLabel(id: label.id)
        #expect(try await demo.labelList().allSatisfy { $0.id != label.id })
        for r in before {
            let m = try await demo.message(id: r.id, full: false) // still there
            #expect(!(m.labelIds ?? []).contains(label.id))
        }
    }
}

@Suite struct LinkedInLinkTests {
    @Test func linkedInEmailLinksAreCleaned() {
        let raw = URL(string: "https://www.linkedin.com/comm/in/alexis-hardy-ba1862181?lipi=urn%3Ali%3Apage%3Aemail_email_accept_invite_single_01%3BQN8ie&midToken=AQGyklow68gq2Q&midSig=2eIUSrF39xasA1&trk=eml-email&trkEmail=eml-email_accept_invite_single_01&eid=x&otpToken=y")!
        #expect(LinkCleaner.clean(raw).absoluteString == "https://www.linkedin.com/in/alexis-hardy-ba1862181")
    }

    @Test func sizedImagesAreCroppedNotSquashed() {
        let r = EmailDocument.render(html: #"<img src="cid:a" width="72" height="72">"#, text: nil,
                                     options: .init(sanitize: SanitizeOptions(), dark: .off))
        #expect(r.html.contains("img[height]{object-fit:cover;}"))
        // In a table cell, max-width:100% lets the cell squeeze an image narrower than its own width
        // (an avatar comes out oval): sized images there keep their size.
        #expect(r.html.contains("td img[width],th img[width]{max-width:none;}"))
        #expect(!r.html.contains("img{max-width:100%;height:auto;}"))
    }
}

@Suite struct UnreadBadgeTests {
    /// The badge counts unread mail in every folder (archived too), but not in Spam or Trash.
    @Test func countsUnreadEverywhereButSpamAndTrash() async throws {
        let demo = DemoMailService(email: "me@example.com", seed: .personal)
        let unreadRefs = try await demo.listThreads(labelIds: [], query: "is:unread", pageToken: nil, max: 500).threads ?? []
        let before = try await MailSync.unreadCount(demo, cap: 2000)
        #expect(before == unreadRefs.count)
        try #require(unreadRefs.count >= 3)
        // Archived: still counts.
        try await demo.modifyThread(id: unreadRefs[0].id, add: [], remove: [Gmail.inbox])
        #expect(try await MailSync.unreadCount(demo, cap: 2000) == before)
        // Spam and Trash: don't.
        try await demo.modifyThread(id: unreadRefs[1].id, add: [Gmail.spam], remove: [Gmail.inbox])
        try await demo.modifyThread(id: unreadRefs[2].id, add: [Gmail.trash], remove: [Gmail.inbox])
        #expect(try await MailSync.unreadCount(demo, cap: 2000) == before - 2)
        #expect(try await MailSync.unreadCount(demo, cap: 1) == 1)
    }
}
