import Foundation
import Testing
@testable import Post
@testable import PostKit

@MainActor @Suite struct ActionTests {
    @Test func archivingShowsAtOnceAndReachesGmail() async throws {
        let s = StandIn(), m = try await app(s)
        let k = m.threads[0].key
        await m.apply(.archive, to: [k])
        #expect(!m.threads.contains { $0.key == k })
        #expect(await !s.labels(of: k.threadId).contains(Gmail.inbox))
        m.undoLast()
        await until("undo puts it back") { m.threads.contains { $0.key == k } }
        #expect(await s.labels(of: k.threadId).contains(Gmail.inbox))
    }

    @Test func undoWaitsForWhatItUndoes() async throws {
        let s = StandIn(), m = try await app(s)
        let k = m.threads[0].key
        s.before { call, _ in if call == "modify" { await pause(0.4) } }
        let t = Task { await m.apply(.archive, to: [k]) }
        await pause(0.1)
        m.undoLast()
        await t.value
        await pause(1)
        #expect(await s.labels(of: k.threadId).contains(Gmail.inbox))
        #expect(m.threads.contains { $0.key == k })
    }

    @Test func whatGmailRefusesGoesBack() async throws {
        let s = StandIn(), m = try await app(s)
        let keys = m.threads.map(\.key)
        s.before { call, id in if call == "modify", id == keys[1].threadId { throw Refused() } }
        await m.apply(.archive, to: Array(keys[0...2]))
        #expect(m.threads.map(\.key).contains(keys[1]))
        #expect(!m.threads.map(\.key).contains(keys[0]))
        #expect(m.toast?.isError == true)
    }

    @Test func aListAskedForEarlierDoesntBringArchivedMailBack() async throws {
        let s = StandIn(), m = try await app(s)
        let k = m.threads[0].key
        s.before { call, _ in if call == "list" { await pause(0.4) } }
        let t = Task { await m.reload(silent: true) }
        await pause(0.1)
        await m.apply(.archive, to: [k])
        await t.value
        #expect(!m.threads.contains { $0.key == k })
        #expect(m.threads.count > 2)
    }

    @Test func undoingSomethingNotInTheListKeepsItsFolders() async throws {
        let s = StandIn(), m = try await app(s)
        let k = m.threads[0].key
        let before = await s.labels(of: k.threadId)
        m.select(.system(.trash))
        await until("Trash loads") { !m.loading && !m.threads.contains { $0.key == k } }
        await m.apply(.star, to: [k])
        await m.apply(.archive, to: [k])
        m.undoLast()
        await until("undo") { await s.labels(of: k.threadId).contains(Gmail.inbox) }
        await pause(0.2)
        #expect(await s.labels(of: k.threadId).isSuperset(of: before))
    }
}

@MainActor @Suite struct FolderTests {
    private func folder(_ m: AppModel) -> String { m.userLabels("me@x.example").first { !$0.name.contains("/") }!.name }

    @Test func rulesFollowARenamedFolder() async throws {
        let s = StandIn(), m = try await app(s), old = folder(m)
        m.prefs.update { $0.rules = [Config.Rule(name: "r", when: .init(from: "a@b.example"), then: .init(folder: old))] }
        await until("the rule is in Gmail") { ((try? await s.base.filters()) ?? []).count == 1 }
        await m.renameFolder(old, to: "Renamed", in: "me@x.example")
        #expect(m.prefs.config.rules.first?.then.folder == "Renamed")
        await pause(1.2)
        let names = try await s.base.labelList().map(\.name)
        #expect(names.contains("Renamed") && !names.contains(old))
        #expect(try await s.base.filters().count == 1)
    }

    @Test func aFolderCanChangeOnlyItsCapitals() async throws {
        let s = StandIn(), m = try await app(s), old = folder(m)
        let new = old == old.uppercased() ? old.lowercased() : old.uppercased()
        await m.renameFolder(old, to: new, in: "me@x.example")
        #expect(try await s.base.labelList().contains { $0.name == new })
        #expect(m.toast?.isError == false)
    }

    @Test func aFailedChangeKeepsSettingsChangedMeanwhile() async throws {
        let s = StandIn(), m = try await app(s), old = folder(m)
        m.prefs.update { $0.sidebar.folderOrder = [old]; $0.rules = [Config.Rule(name: "", when: .init(from: "a@b.example"), then: .init(folder: old))] }
        #expect(m.deletionImpact(old, in: "me@x.example").rules.allSatisfy { !$0.isEmpty })
        s.before { call, _ in if call == "renameLabel" || call == "deleteLabel" { await pause(0.3); throw Refused() } }
        var t = Task { await m.renameFolder(old, to: "Renamed", in: "me@x.example") }
        await pause(0.1)
        m.prefs.update { $0.sidebar.showIcons.toggle() }
        var icons = m.prefs.config.sidebar.showIcons
        await t.value
        #expect(m.prefs.config.sidebar.folderOrder == [old])
        #expect(m.prefs.config.sidebar.showIcons == icons)

        t = Task { await m.deleteFolder(old, in: "me@x.example") }
        await pause(0.1)
        m.prefs.update { $0.sidebar.showIcons.toggle() }
        icons = m.prefs.config.sidebar.showIcons
        await t.value
        #expect(m.prefs.config.sidebar.folderOrder == [old])
        #expect(m.prefs.config.sidebar.showIcons == icons)
        #expect(m.prefs.config.rules.first?.enabled == true)
    }
}

@MainActor @Suite struct CheckingTests {
    @Test func aCheckCutShortIsntForgotten() async throws {
        let s = StandIn(), m = try await app(s)
        let k = m.threads[0].key
        try await s.base.modifyMessage(id: k.threadId, add: [], remove: [Gmail.inbox]) // archived on your phone
        s.before { call, _ in if call == "list" { await pause(0.3) } }
        let lists = s.calls.filter { $0.hasPrefix("list") }.count
        let t = Task { await m.checkForMail() }
        await until("it asks for the list") { s.calls.filter { $0.hasPrefix("list") }.count > lists }
        t.cancel() // the "check every" setting changed
        await t.value
        await m.checkForMail()
        await until("the list catches up") { !m.threads.contains { $0.key == k } }
    }

    @Test func aListThatFailedIsAskedForAgain() async throws {
        let s = StandIn(), m = try await app(s)
        let k = m.threads[0].key
        try await s.base.modifyMessage(id: k.threadId, add: [], remove: [Gmail.inbox])
        s.before { call, _ in if call == "list" { throw offline } }
        await m.checkForMail()
        s.works()
        await m.checkForMail()
        #expect(!m.threads.contains { $0.key == k })
    }

    @Test func twoChecksAtOnceAskOnce() async throws {
        let s = StandIn(), m = try await app(s)
        s.before { call, _ in if call == "history" { await pause(0.2) } }
        async let a: Void = m.checkForMail()
        async let b: Void = m.checkForMail()
        _ = await (a, b)
        #expect(s.calls.filter { $0.hasPrefix("history") }.count == 1)
    }

    @Test func aFailingAccountKeepsItsRows() async throws {
        let one = StandIn(), two = StandIn("work@x.example", seed: .work), m = try await app(one, two)
        let had = m.threads.filter { $0.key.accountId == "work@x.example" }.count
        #expect(had > 0)
        two.before { call, _ in if call == "list" { throw Refused() } }
        await m.reload()
        #expect(m.threads.filter { $0.key.accountId == "work@x.example" }.count == had)
        #expect(m.listError?.contains("work@x.example") == true)
    }
}
