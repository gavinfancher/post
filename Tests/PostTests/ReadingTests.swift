import Foundation
import Testing
@testable import Post
@testable import PostKit

@MainActor @Suite struct ReadingTests {
    @Test func openingOneUnreadEmailReadsOnlyThatOne() async throws {
        let s = StandIn(), m = try await app(s)
        let before = await s.unread()
        #expect(before > 2)
        m.select(.system(.unread))
        await until("the Unread box loads") { !m.loading && m.threads.count == before }
        let key = m.threads[0].key
        m.click(key, command: false, shift: false)
        await until("it's marked read") { await s.unread() < before }
        await pause(0.5)
        #expect(await s.unread() == before - 1)
        #expect(m.detail?.key == key)
        #expect(m.threads.contains { $0.key == key }) // it stays until the list is next refreshed
    }

    @Test func anEmailStillLoadingDoesntOpenInAnotherBox() async throws {
        let s = StandIn(), m = try await app(s)
        s.before { call, _ in if call == "get" { await pause(0.3) } }
        m.click(m.threads[0].key, command: false, shift: false)
        await pause(0.05)
        m.select(.system(.sent))
        await pause(0.8)
        #expect(m.detail == nil)
    }

    @Test func goingBackToTheOpenEmailKeepsIt() async throws {
        let s = StandIn(), m = try await app(s)
        let a = m.threads[0].key, b = m.threads[6].key // not a neighbor: those are loaded ahead
        m.click(a, command: false, shift: false)
        await until("the first opens") { m.detail?.key == a && !m.detailLoading }
        s.before { call, _ in if call == "get" { await pause(0.3) } }
        m.click(b, command: false, shift: false)
        await pause(0.05)
        m.click(a, command: false, shift: false)
        await pause(0.8)
        #expect(m.selection == [a])
        #expect(m.detail?.key == a)
        #expect(!m.detailLoading)
    }

    @Test func selectingSeveralClosesTheOneThatWasOpen() async throws {
        let m = try await app(StandIn())
        m.click(m.threads[0].key, command: false, shift: false)
        await until("it opens") { m.detail != nil }
        m.click(m.threads[2].key, command: true, shift: false)
        #expect(m.selection.count == 2)
        #expect(m.detail == nil)
    }

    @Test func shiftArrowsGrowAndShrinkTheSelection() async throws {
        let m = try await app(StandIn())
        let k = m.threads.map(\.key)
        m.click(k[1], command: false, shift: false)
        m.moveSelection(1, extend: true)
        m.moveSelection(1, extend: true)
        #expect(m.selection == [k[1], k[2], k[3]])
        m.moveSelection(-1, extend: true)
        #expect(m.selection == [k[1], k[2]])
        m.moveSelection(-1, extend: true)
        m.moveSelection(-1, extend: true)
        #expect(m.selection == [k[0], k[1]])
        m.moveSelection(1)
        #expect(m.selection == [k[1]])
        m.click(k[3], command: false, shift: true)
        m.click(k[2], command: false, shift: true)
        #expect(m.selection == [k[1], k[2]])
    }

    @Test func embeddedPicturesComeBackOnceOnline() async throws {
        let s = StandIn(), m = try await app(s)
        let msg = MailMessage(id: "x", threadId: "x", accountId: "me@x.example", from: MailAddress(email: "a@x.example"), to: [], cc: [], bcc: [], replyTo: [],
                              subject: "", date: Date(), snippet: "", labelIds: [], html: "<img src='cid:p'>", text: nil, attachments: [],
                              inlineParts: [MailAttachment(id: "2", messageId: "x", attachmentId: "att", filename: "p.png", mimeType: "image/png", size: 3, contentId: "p")],
                              messageIdHeader: nil, references: nil, listUnsubscribe: nil, listUnsubscribePost: nil, auth: AuthResults(), sizeEstimate: 0)
        s.before { call, _ in if call == "attachment" { throw offline } }
        #expect(await m.inlineMap(msg).isEmpty)
        s.works()
        await s.base.put("att", Data([1, 2, 3]))
        #expect(await m.inlineMap(msg)["p"] == "data:image/png;base64,AQID")
        // Gmail gives the same picture another id each time; it isn't fetched again for that.
        var again = msg
        again.inlineParts[0].attachmentId = "another"
        m.inlineMaps = [:]
        #expect(await m.inlineMap(again)["p"] == "data:image/png;base64,AQID")
    }
}

extension DemoMailService { func put(_ id: String, _ d: Data) { attachments[id] = d } }
