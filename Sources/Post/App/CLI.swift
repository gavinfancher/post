import Foundation
import PostKit

/// The `post` command line. Everything here works with the app open or closed: config edits are
/// written atomically and the app reloads them live; a cleared cache is noticed on next read.
enum CLI {
    static let usage = """
    post: a private Gmail client for macOS

    usage:
      post                          open the app
      post --demo                   open with made-up accounts

      post config path              where the config file is
      post config show              the whole config, with defaults filled in
      post config get <key>         one value, e.g. sync.pollSeconds or accounts.0.email
      post config set <key> <value> change one value (JSON: true, 30, "text", [..])
      post config reset [<key>]     back to the default (one key, or everything)
      post config edit              open it in $EDITOR (or the default app)
      post config check             validate the file; exit 1 if post can't use it

      post cache path               where the cache is
      post cache stats              size and counts
      post cache clear              delete everything cached (your mail stays in Gmail)

    mail
      unread                 the unread email the Dock badge counts (outside Spam and Trash), and where it is

    client
      client status          which Google client post signs in with
      client bundle [path]   build your keychain client into post (Resources/oauth-client.json)

    environment:
      POST_CONFIG      use this config file
      XDG_CONFIG_HOME  config goes in $XDG_CONFIG_HOME/post/config.json
      POST_CACHE_DIR   keep the cache here
      POST_DEMO=1      same as --demo
    """

    /// Returns an exit code when the arguments were a command, or nil to start the app.
    static func run(_ args: [String]) -> Int32? {
        guard let first = args.first else { return nil }
        switch first {
        case "config": return wrap { try config(Array(args.dropFirst())) }
        case "cache": return wrap { try cache(Array(args.dropFirst())) }
        case "client": return wrap { try client(Array(args.dropFirst())) }
        case "unread": return wrap { try unread() }
        case "help", "-h", "--help": print(usage); return 0
        case "version", "--version": print("post \(version)"); return 0
        default: return nil // --demo, -NSDocumentRevisionsDebugMode and friends go to the app
        }
    }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }

    private static func wrap(_ body: () throws -> Void) -> Int32 {
        do { try body(); return 0 }
        catch let e as Usage { err(e.message); return 2 }
        catch { err(error.localizedDescription); return 1 }
    }

    struct Usage: Error { let message: String }

    private static func err(_ s: String) {
        FileHandle.standardError.write(Data(("post: " + s + "\n").utf8))
    }

    // MARK: client

    /// `post client bundle [path]`: writes the Google client saved in your keychain to
    /// Resources/oauth-client.json (or `path`), which `make app` builds into post, so signing in needs no
    /// Cloud setup. The file holds the client secret: it's git-ignored; keep it out of version control.
    private static func client(_ args: [String]) throws {
        switch args.first {
        case "bundle":
            guard let c = OAuthClientConfig.load() else {
                throw Usage(message: "no Google client saved in the keychain; paste one in post's setup screen first")
            }
            let path = args.dropFirst().first ?? "Resources/oauth-client.json"
            let url = URL(fileURLWithPath: path)
            let data = try JSONEncoder().encode(c)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            print("wrote \(url.path) (client \(c.clientId.prefix(12))…). make app builds it in.")
        case "status", nil:
            let mine = OAuthClientConfig.load(), built = OAuthClientConfig.bundled()
            print(mine != nil ? "using your own client (keychain)" : built != nil ? "using the built-in client" : "no client: paste one in the setup screen")
        default:
            throw Usage(message: "client: bundle [path] | status")
        }
    }

    // MARK: config

    /// Lists what the Dock badge counts, per account, with where each email sits.
    private static func unread() throws {
        let cfg = try ConfigFile.load(from: ConfigFile.url)
        guard let client = OAuthClientConfig.load() ?? OAuthClientConfig.bundled() else { throw Usage(message: "post has no Google client set up") }
        let names = [Gmail.inbox: "Inbox", Gmail.sent: "Sent", Gmail.draft: "Drafts", Gmail.starred: "Starred",
                     Gmail.important: "Important", "CHAT": "Chats"]
        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        Task.detached {
            defer { done.signal() }
            do {
                for a in cfg.accounts {
                    guard let tokens = OAuthTokens.load(for: a.email) else { print("\(a.email): not signed in"); continue }
                    let s = GmailClient(tokens: TokenManager(config: client, email: a.email, tokens: tokens))
                    let labels = Dictionary(((try? await s.labelList()) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
                    let refs = try await s.listMessages(labelIds: [], query: MailSync.unreadQuery, pageToken: nil, max: 100).messages ?? []
                    print("\(a.email): \(refs.count) unread")
                    for r in refs {
                        let m = try await s.message(id: r.id, full: false)
                        let ids = m.labelIds ?? []
                        var places = ids.compactMap { id -> String? in
                            if let n = names[id] { return n }
                            if let l = labels[id], l.type == "user" { return l.name }
                            return nil
                        }
                        if !ids.contains(Gmail.inbox) && !ids.contains(Gmail.sent) && !ids.contains(Gmail.draft) && places.allSatisfy({ names.values.contains($0) }) {
                            places.insert("Archive (no folder)", at: 0)
                        }
                        let from = m.payload?.header("From") ?? "?", subject = m.payload?.header("Subject") ?? "(no subject)"
                        let date = MessageParser.date(of: m).formatted(date: .abbreviated, time: .shortened)
                        print("  \(date)  \(from)\n    \(subject)\n    in: \(places.joined(separator: ", "))")
                    }
                }
            } catch { failure = error }
        }
        done.wait()
        if let failure { throw failure }
    }

    private static func config(_ args: [String]) throws {
        let url = ConfigFile.url
        switch args.first {
        case "path":
            print(url.path)
        case "show", nil:
            FileHandle.standardOutput.write(ConfigFile.encode(try ConfigFile.load(from: url)))
        case "get":
            guard args.count == 2 else { throw Usage(message: "usage: post config get <key>") }
            print(ConfigFile.render(try ConfigFile.get(args[1], in: try ConfigFile.load(from: url))))
        case "set":
            guard args.count >= 3 else { throw Usage(message: "usage: post config set <key> <value>") }
            let raw = args[2...].joined(separator: " ")
            let c = try ConfigFile.set(args[1], raw: raw, in: try ConfigFile.load(from: url))
            try ConfigFile.save(c, to: url)
            print("\(args[1]) = \(ConfigFile.render(try ConfigFile.get(args[1], in: c)))")
        case "reset":
            var c = try ConfigFile.load(from: url)
            if args.count >= 2 {
                let def = try ConfigFile.get(args[1], in: Config())
                let json = String(decoding: try JSONSerialization.data(withJSONObject: def, options: [.fragmentsAllowed]), as: UTF8.self)
                c = try ConfigFile.set(args[1], raw: json, in: c)
            } else {
                c = Config()
                c.accounts = (try? ConfigFile.load(from: url).accounts) ?? [] // signing in again isn't a setting
            }
            try ConfigFile.save(c, to: url)
            print(args.count >= 2 ? "\(args[1]) reset" : "settings reset (accounts kept)")
        case "edit":
            if !FileManager.default.fileExists(atPath: url.path) { try ConfigFile.save(Config(), to: url) }
            let editor = ProcessInfo.processInfo.environment["VISUAL"] ?? ProcessInfo.processInfo.environment["EDITOR"]
            let p = Process()
            if let editor, !editor.isEmpty {
                p.executableURL = URL(fileURLWithPath: "/bin/sh")
                p.arguments = ["-c", "\(editor) \"$1\"", "sh", url.path]
            } else {
                p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                p.arguments = ["-t", url.path]
            }
            try p.run()
            p.waitUntilExit()
            _ = try ConfigFile.load(from: url) // say so now if the edit broke it
        case "check":
            _ = try ConfigFile.load(from: url)
            print("ok: \(url.path)")
        default:
            throw Usage(message: "unknown config command “\(args[0])”. Try post help.")
        }
    }

    // MARK: cache

    private static func cache(_ args: [String]) throws {
        let urls = [false, true].flatMap { m in [MailCache.defaultURL(messages: m), MailCache.defaultURL(demo: true, messages: m)] }
        switch args.first {
        case "path":
            print(urls[0].path)
        case "stats", nil:
            for u in urls {
                guard let s = MailCache.stats(at: u) else { continue }
                let size = ByteCountFormatter.string(fromByteCount: s.bytes, countStyle: .file)
                print("\(u.lastPathComponent): \(size), \(s.threads) conversations, \(s.messages) messages, \(s.files) attachments")
            }
            if urls.allSatisfy({ !FileManager.default.fileExists(atPath: $0.path) }) { print("nothing cached") }
        case "clear":
            for u in urls { try MailCache.clear(at: u) }
            print("cache cleared")
        default:
            throw Usage(message: "unknown cache command “\(args[0])”. Try post help.")
        }
    }
}
