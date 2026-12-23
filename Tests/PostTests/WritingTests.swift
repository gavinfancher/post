import Foundation
import Testing
@testable import Post
@testable import PostKit

@MainActor @Suite struct WritingTests {
    private func letter(_ m: AppModel, _ subject: String) -> ComposeModel {
        let c = m.compose(to: "sam@x.example", subject: subject, body: "Hello")!
        c.edited = true
        c.revision += 1
        return c
    }
    private func found(_ s: StandIn, _ label: String, _ subject: String) async -> Int {
        let ids = (try? await s.base.listMessages(labelIds: [label], query: nil, pageToken: nil, max: 500))?.messages ?? []
        var n = 0
        for i in ids where (try? await s.base.message(id: i.id, full: true))?.payload?.header("Subject") == subject { n += 1 }
        return n
    }

    @Test func undoInTimeSendsNothing() async throws {
        let s = StandIn(), m = try await app(s) { $0.sending.undoSendSeconds = 5 }, c = letter(m, "undo")
        m.send(c)
        m.undoLast()
        #expect(!c.sending && !c.closed)
        #expect(!s.calls.contains("send"))
    }

    @Test func undoTooLateSendsOnce() async throws {
        let s = StandIn(), m = try await app(s), c = letter(m, "late")
        s.before { call, _ in if call == "send" { await pause(0.3) } }
        m.send(c)
        await until("it's on its way") { s.calls.contains("send") }
        m.undoLast()
        await until("it's sent") { c.sent }
        #expect(await found(s, Gmail.sent, "late") == 1)
    }

    @Test func aFailedSendComesBack() async throws {
        let s = StandIn(), m = try await app(s), c = letter(m, "fail")
        s.before { call, _ in if call == "send" { throw GmailError.unconfirmed } }
        m.send(c)
        await until("it comes back") { if case .failed = c.status { return true }; return false }
        guard case .failed(let why) = c.status else { return }
        #expect(why.contains("Look in Sent"))
        #expect(!c.closed && !c.sending && m.hasUnfinishedMail)
    }

    @Test func savingTwiceMakesOneDraft() async throws {
        let s = StandIn(), m = try await app(s), c = letter(m, "draft")
        s.before { call, _ in if call == "saveDraft" { await pause(0.1) } }
        async let a: Void = m.saveDraft(c)
        async let b: Void = m.saveDraft(c)
        _ = await (a, b)
        #expect(await found(s, Gmail.draft, "draft") == 1)
        #expect(!m.hasUnfinishedMail)
    }

    @Test func discardingWhileSavingLeavesNothing() async throws {
        let s = StandIn(), m = try await app(s), c = letter(m, "gone")
        s.before { call, _ in if call == "saveDraft" { await pause(0.2) } }
        let t = Task { await m.saveDraft(c) }
        await pause(0.05)
        await m.discard(c)
        await t.value
        #expect(await found(s, Gmail.draft, "gone") == 0)
    }

    @Test func changingFromMovesTheDraft() async throws {
        let one = StandIn(), two = StandIn("work@x.example", seed: .work), m = try await app(one, two)
        let c = m.compose(account: "me@x.example", to: "sam@x.example", subject: "move", body: "Hi")!
        await m.saveDraft(c)
        c.sendFrom("work@x.example")
        await m.saveDraft(c)
        #expect(await found(one, Gmail.draft, "move") == 0)
        #expect(await found(two, Gmail.draft, "move") == 1)
    }

    @Test func quittingSendsAndSaves() async throws {
        let s = StandIn(), m = try await app(s) { $0.sending.undoSendSeconds = 20 }
        let a = letter(m, "sending"), b = letter(m, "writing")
        m.send(a)
        #expect(m.hasUnfinishedMail)
        #expect(await m.finishMail())
        #expect(await found(s, Gmail.sent, "sending") == 1)
        #expect(await found(s, Gmail.draft, "writing") == 1)
        #expect(!b.sending)
    }

    @Test func quittingOfflineSaysSo() async throws {
        let s = StandIn(), m = try await app(s), c = letter(m, "stuck")
        s.before { call, _ in if call == "saveDraft" { throw offline } }
        #expect(await !m.finishMail())
        #expect(m.hasUnfinishedMail && !c.sent)
    }
}
