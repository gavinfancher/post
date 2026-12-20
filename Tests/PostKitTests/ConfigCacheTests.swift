import CryptoKit
import Foundation
import Testing
@testable import PostKit

@Suite struct DemoQueryTests {
    @Test func renamingAFolder() async throws {
        let demo = DemoMailService(email: "me@example.com", seed: .personal)
        let l = try await demo.renameLabel(id: "Label_5", name: "org/homelab/ci")
        #expect(l.name == "org/homelab/ci")
        #expect(try await demo.labelList().contains { $0.id == "Label_5" && $0.name == "org/homelab/ci" })
    }

    /// Archive's search, the way Gmail reads it: not in the inbox, and some message that isn't only sent or a draft.
    @Test func archiveQuery() {
        func m(_ labels: [String]) -> GmailMessage { GmailMessage(id: UUID().uuidString, threadId: "t", labelIds: labels) }
        func archived(_ msgs: [GmailMessage]) -> Bool {
            let labels = Set(msgs.flatMap { $0.labelIds ?? [] })
            return "-in:inbox -in:sent -in:drafts -in:chats".split(separator: " ").allSatisfy {
                DemoMailService.matches(String($0), msgs, labels)
            }
        }
        #expect(archived([m(["Label_1"])]))                       // filed in a folder
        #expect(archived([m([]), m(["SENT"])]))                   // archived, with my reply in it
        #expect(!archived([m(["INBOX"])]))                        // still in the inbox
        #expect(!archived([m(["SENT"])]))                         // something I only sent
        #expect(!archived([m(["DRAFT"])]))                        // a lone draft
    }
}

@Suite struct ConfigTests {
    @Test func sidebarSettings() throws {
        let c = try ConfigFile.parse(Data(#"""
        {"sidebar": {
          "boxes": ["inbox", "sent", "inbox"],
          "more": ["sent", "trash"],
          "favorites": [{"box": "inbox"}, {"account": "Me@X.io", "folder": "org/homelab"}, {"box": "inbox"}, {"account": "me@x.io"}],
          "hiddenFolders": ["/newsletters/", " "],
          "density": "compact"
        }}
        """#.utf8))
        #expect(c.sidebar.boxes == [.inbox, .sent])
        #expect(c.sidebar.more == [.trash])                      // a box shown already isn't also under More
        #expect(c.sidebar.favorites == [Config.Favorite(box: .inbox), Config.Favorite(account: "me@x.io", folder: "org/homelab")])
        #expect(c.sidebar.hiddenFolders == ["newsletters"])
        #expect(c.sidebar.density == .compact)
        #expect(c.sidebar.allAccounts == Config.Sidebar().allAccounts) // untouched keys keep their defaults

        let d = try ConfigFile.parse(Data(#"{"sidebar": {"sections": ["accounts", "accounts"], "names": {"inbox": "Incoming", "sent": "  "}}}"#.utf8))
        #expect(d.sidebar.sections == [.accounts, .favorites, .allAccounts]) // yours first, the missing ones after
        #expect(d.sidebar.names == ["inbox": "Incoming"])                     // a blank name means the default
    }

    @Test func badSidebarBoxNamesTheChoices() {
        do { _ = try ConfigFile.parse(Data(#"{"sidebar": {"boxes": ["inbox", "outbox"]}}"#.utf8)); Issue.record("should fail") } catch {
            #expect(error.localizedDescription.contains("sidebar.boxes.1"))
            #expect(error.localizedDescription.contains("starred"))
        }
    }

    @Test func emptyAndPartialFilesUseDefaults() throws {
        #expect(try ConfigFile.parse(Data("{}".utf8)) == Config())
        let c = try ConfigFile.parse(Data(#"{"sync": {"pageSize": 20}, "unknownThing": 1}"#.utf8))
        #expect(c.sync.pageSize == 20)
        #expect(c.sync.pollSeconds == Config().sync.pollSeconds) // sibling keys keep their defaults
        #expect(c.privacy == Config().privacy)
    }

    @Test func clampsAndDedupes() throws {
        let c = try ConfigFile.parse(Data(#"{"sync": {"pollSeconds": 1, "concurrency": 999}, "accounts": [{"email":"A@x.io"},{"email":"a@x.io"}]}"#.utf8))
        #expect(c.sync.pollSeconds == 15)
        #expect(c.sync.concurrency == 16)
        #expect(c.accounts.count == 1)
        #expect(c.accounts[0].color == "coral")
    }

    @Test func errorsNameTheKey() {
        #expect(throws: ConfigError.self) { try ConfigFile.parse(Data(#"{"reading": {"markReadOnOpen": 3}}"#.utf8)) }
        do { _ = try ConfigFile.parse(Data(#"{"privacy": {"confirmLinks": "maybe"}}"#.utf8)) } catch {
            #expect(error.localizedDescription.contains("privacy.confirmLinks"))
            #expect(error.localizedDescription.contains("suspicious"))
        }
        #expect(throws: ConfigError.self) { try ConfigFile.parse(Data("[1,2]".utf8)) }
        #expect(throws: ConfigError.self) { try ConfigFile.parse(Data("{ nope".utf8)) }
    }

    @Test func getAndSetByPath() throws {
        var c = Config()
        c.accounts = [Config.Account(email: "me@x.io")]
        #expect(ConfigFile.render(try ConfigFile.get("sync.pollSeconds", in: c)) == "15")
        c = try ConfigFile.set("privacy.loadRemoteContent", raw: "true", in: c)
        #expect(c.privacy.loadRemoteContent)
        c = try ConfigFile.set("accounts.0.signature", raw: "-- me", in: c) // not JSON: taken as a string
        #expect(c.accounts[0].signature == "-- me")
        c = try ConfigFile.set("privacy.trustedSenders", raw: #"["a@b.c"]"#, in: c)
        #expect(c.privacy.trustedSenders == ["a@b.c"])
        #expect(throws: ConfigError.self) { try ConfigFile.set("sync.typo", raw: "1", in: c) }
        #expect(throws: ConfigError.self) { try ConfigFile.set("sync.pageSize", raw: "\"many\"", in: c) }
    }

    @Test func roundTripsThroughDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("post-test-\(UUID().uuidString)/config.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(try ConfigFile.load(from: url) == Config()) // missing file: defaults
        var c = Config()
        c.reading.hideQuotedText = false
        c.accounts = [Config.Account(email: "me@x.io", color: "sky", name: "Me")]
        try ConfigFile.save(c, to: url)
        #expect(try ConfigFile.load(from: url) == c)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("\"hideQuotedText\" : false")) // pretty and diffable
    }
}

@Suite(.serialized) struct CacheTests {
    func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("post-cache-\(UUID().uuidString)/mail.sqlite")
    }

    func summary(_ id: String, labels: Set<String> = ["INBOX"]) -> ThreadSummary {
        ThreadSummary(key: ThreadKey(accountId: "me", threadId: id), subject: "s \(id)", snippet: "", date: Date(timeIntervalSince1970: 1_700_000_000),
                      senders: [MailAddress(email: "a@b.c")], recipients: [], messageCount: 1, labelIds: labels, hasAttachments: false, hasDraft: false)
    }

    @Test func storesAndReadsBack() async throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var cfg = Config.Cache()
        cfg.encrypt = false // keeps the test off the keychain
        let cache = try MailCache(url: url, config: cfg)
        await cache.putSummaries(account: "me", [(summary("t1"), "100"), (summary("t2"), nil)])
        await cache.putList(account: "me", key: "box:inbox", ids: ["t2", "t1"])
        let page = await cache.cachedPage(account: "me", key: "box:inbox")
        #expect(page?.map(\.key.threadId) == ["t2", "t1"])
        let rows = await cache.summaries(account: "me", ids: ["t1", "t2", "t3"])
        #expect(rows["t1"]?.history == "100")
        #expect(rows["t2"]?.history == nil)
        #expect(rows["t3"] == nil)

        let m = GmailMessage(id: "m1", threadId: "t1", labelIds: ["INBOX"], snippet: "hi", historyId: "100", internalDate: "1")
        await cache.putMessages(account: "me", [m])
        #expect(await cache.messages(account: "me", thread: "t1").first?.snippet == "hi")
        #expect(await cache.messages(account: "other", thread: "t1").isEmpty) // accounts don't mix

        await cache.putFile(account: "me", message: "m1", part: "1", data: Data("csv".utf8))
        #expect(await cache.file(account: "me", message: "m1", part: "1") == Data("csv".utf8))

        await cache.setMeta("history:me", "555")
        #expect(await cache.meta("history:me") == "555")

        let s = await cache.stats()
        #expect(s.threads == 2 && s.messages == 1 && s.files == 1)
        await cache.clear()
        let after = await cache.stats()
        #expect(after.threads == 0 && after.messages == 0 && after.files == 0)
        #expect(await cache.meta("history:me") == nil)
    }

    @Test func plaintextModeIsCompressedNotJSONOnDisk() async throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var cfg = Config.Cache()
        cfg.encrypt = false
        let cache = try MailCache(url: url, config: cfg)
        let secret = String(repeating: "launch codes ", count: 50)
        await cache.putMessages(account: "me", [GmailMessage(id: "m1", threadId: "t1", snippet: secret)])
        _ = await cache.stats()
        let bytes = try Data(contentsOf: url) + ((try? Data(contentsOf: URL(fileURLWithPath: url.path + "-wal"))) ?? Data())
        #expect(bytes.range(of: Data(secret.utf8)) == nil)
    }

    @Test func encryptedRowsNeedTheKey() async throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let secret = "the quarterly numbers are fine"
        do {
            let cache = try MailCache(url: url, config: Config.Cache(), ephemeralKey: true)
            await cache.putMessages(account: "me", [GmailMessage(id: "m1", threadId: "t1", snippet: secret)])
            #expect(await cache.messages(account: "me", thread: "t1").first?.snippet == secret)
        }
        // Another key (a cleared or lost one) can't open what's there, so the cache starts over.
        let again = try MailCache(url: url, config: Config.Cache(), ephemeralKey: true)
        #expect(await again.messages(account: "me", thread: "t1").isEmpty)
        // Switching encryption off empties it too, rather than leaving sealed rows behind.
        var plain = Config.Cache()
        plain.encrypt = false
        await again.putMessages(account: "me", [GmailMessage(id: "m2", threadId: "t2", snippet: secret)])
        let off = try MailCache(url: url, config: plain)
        #expect(await off.stats().messages == 0)
    }

    @Test func attachmentsOffKeepsNoFiles() async throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var cfg = Config.Cache()
        cfg.encrypt = false
        cfg.attachments = false
        let cache = try MailCache(url: url, config: cfg)
        await cache.putFile(account: "me", message: "m", part: "1", data: Data([1, 2, 3]))
        #expect(await cache.file(account: "me", message: "m", part: "1") == nil)
    }

    @Test func staticClearWorksWithoutOpening() async throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var cfg = Config.Cache()
        cfg.encrypt = false
        let cache = try MailCache(url: url, config: cfg)
        await cache.putSummaries(account: "me", [(summary("t1"), "1")])
        try MailCache.clear(at: url)
        #expect(MailCache.stats(at: url)?.threads == 0)
    }
}

@Suite struct HistoryTests {
    @Test func historyCollectsTouchedLabelsAndThreads() {
        var d = HistoryDelta(historyId: "1", changed: false)
        let added = GmailHistory(id: "2",
                                 messagesAdded: [GmailHistoryMessage(message: GmailMessage(id: "m1", threadId: "t1", labelIds: ["INBOX", "UNREAD", "Label_9"]))],
                                 messagesDeleted: [GmailHistoryMessage(message: GmailMessage(id: "m0", threadId: "t0"))],
                                 labelsAdded: nil,
                                 labelsRemoved: [GmailHistoryLabels(message: GmailMessage(id: "m5", threadId: "t5", labelIds: ["STARRED"]), labelIds: ["UNREAD"])])
        GmailClient.absorb(added, into: &d)
        #expect(d.changed)
        #expect(d.newInboxMessageIds == ["m1"])
        #expect(d.touchedThreads == ["t1", "t0", "t5"])
        #expect(d.deletedMessages == ["m0"])
        #expect(d.touchedLabels.isSuperset(of: ["INBOX", "UNREAD", "Label_9", "STARRED"]))
    }

    @Test func demoReportsPerThreadHistoryIds() async throws {
        let demo = DemoMailService(email: "me@example.com", seed: .personal)
        let before = try await demo.listThreads(labelIds: ["INBOX"], query: nil, pageToken: nil, max: 50)
        let first = try #require(before.threads?.first)
        #expect(first.historyId != nil)
        try await demo.modifyThread(id: first.id, add: ["STARRED"], remove: [])
        let after = try await demo.listThreads(labelIds: ["INBOX"], query: nil, pageToken: nil, max: 50)
        let changed = after.threads?.first { $0.id == first.id }
        let untouched = zip(before.threads ?? [], after.threads ?? []).filter { $0.0.id != first.id }
        #expect(changed?.historyId != first.historyId) // the changed thread moves
        #expect(untouched.allSatisfy { $0.0.historyId == $0.1.historyId }) // the rest stay put, so they stay cached
        let minimal = try await demo.thread(id: first.id, format: .minimal)
        #expect(minimal.messages?.allSatisfy { $0.payload == nil } == true)
        let d = try await demo.history(since: "0")
        #expect(d.touchedThreads.contains(first.id))
        #expect(d.touchedLabels.contains("STARRED"))
    }
}

@Suite struct AppearanceConfigTests {
    @Test func accentNamesAndHex() {
        #expect(Accent.color("coral") == 0xEF8A73)
        #expect(Accent.color("#1a2b3c") == 0x1A2B3C)
        #expect(Accent.color("#abc") == 0xAABBCC)
        #expect(Accent.color("chartreuse") == nil)
    }

    @Test func unknownAccentFallsBack() throws {
        let c = try ConfigFile.parse(Data(##"{"appearance": {"accent": "nope", "iconColor": "#zzz", "mode": "light"}}"##.utf8))
        #expect(c.appearance.accent == "coral")
        #expect(c.appearance.iconColor == "app")
        #expect(c.appearance.mode == .light)
    }

    @Test func hoverActionsAreUnique() throws {
        let c = try ConfigFile.parse(Data(#"{"reading": {"hoverActions": ["archive", "archive", "star"]}}"#.utf8))
        #expect(c.reading.hoverActions == [.archive, .star])
    }
}
