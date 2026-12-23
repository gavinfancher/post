import Foundation

/// Every setting post has, in one JSON file you can read, edit, diff and script.
///
///   path:  $POST_CONFIG, else $XDG_CONFIG_HOME/post/config.json, else ~/.config/post/config.json
///
/// The file is the source of truth: Settings (⌘,) edits it, and edits to it show up in a running post
/// at once. Missing keys take their defaults, unknown keys are ignored, and out-of-range numbers are
/// clamped, so a hand-written file with three keys in it is fine. Secrets never go here: the OAuth
/// client and tokens are in the keychain.
public struct Config: Codable, Equatable, Sendable {
    public var privacy = Privacy()
    public var reading = Reading()
    public var sending = Sending()
    public var sync = Sync()
    public var notifications = Notifications()
    public var keys = Keys()
    public var cache = Cache()
    public var sidebar = Sidebar()
    public var appearance = Appearance()
    /// Gmail filters, kept here and made in Gmail by post. See `Rule`.
    public var rules: [Rule] = []
    public var accounts: [Account] = []

    public init() {}

    public struct Privacy: Codable, Equatable, Sendable {
        /// Load remote images in every message. Off: they load per message or per trusted sender.
        public var loadRemoteContent = false
        /// Remove tracking pixels even when images load.
        public var blockTrackers = true
        /// Strip utm_*, fbclid and friends from links, and unwrap redirect wrappers.
        public var cleanLinks = true
        /// always | suspicious | never
        public var confirmLinks: LinkConfirm = .suspicious
        /// Senders whose remote images always load (unless Gmail couldn't verify them).
        public var trustedSenders: [String] = []
    }

    public enum LinkConfirm: String, Codable, CaseIterable, Sendable { case always, suspicious, never }

    public struct Reading: Codable, Equatable, Sendable {
        public var markReadOnOpen = true
        public var showSnippets = true
        public var hideQuotedText = true
        /// false: one row per email, each on its own (archive, move, read act on that email only).
        /// true: one row per conversation, Gmail's default.
        public var conversations = false
        /// Newest message at the top of a conversation, like Outlook.
        public var newestFirst = true
        /// Open every message in a conversation, one under another, instead of folding older ones away.
        public var expandThreads = true
        /// How HTML mail is shown. auto: mostly-text mail in post's dark colors, designed mail (its own
        /// backgrounds) as sent. always: designed mail darkened too. off: all mail as sent.
        public var darkMail: DarkMail = .auto
        /// Senders shown their own way instead, by address: `{"news@example.com": "always"}`. The sun and
        /// moon button on an email sets it.
        public var darkMailSenders: [String: DarkMail] = [:]
        /// The buttons that show on an email in the list when the pointer is over it, left to right.
        public var hoverActions: [HoverAction] = [.read, .archive, .trash]
    }

    /// A button on an email in the list. read: mark read or unread, whichever it isn't.
    public enum HoverAction: String, Codable, CaseIterable, Sendable { case read, archive, trash, star, spam, move }

    /// How post looks.
    public struct Appearance: Codable, Equatable, Sendable {
        /// dark | light | system (follow macOS).
        public var mode: Mode = .dark
        /// The one color post uses for where you are, what's unread and the next thing to do:
        /// a name (`Accent.presets`) or `"#rrggbb"`.
        public var accent = "coral"
        /// The Dock icon's look.
        public var icon: IconStyle = .night
        /// The icon's color: `"app"` for the accent above, else a name or `"#rrggbb"`.
        public var iconColor = "app"
        public init() {}
    }

    public enum Mode: String, Codable, CaseIterable, Sendable { case dark, light, system }
    /// night: dark tile, colored envelope. day: light tile. solid: colored tile. glow: dark tile lit by the color. mono: dark tile, white envelope.
    public enum IconStyle: String, Codable, CaseIterable, Sendable { case night, day, solid, glow, mono }

    /// What the sidebar shows, in what order, and how tightly.
    public struct Sidebar: Codable, Equatable, Sendable {
        /// Pinned at the very top, in this order.
        public var favorites: [Favorite] = []
        /// The "All accounts" section (shown with two or more accounts) and what's in it, in order.
        public var showAllAccounts = true
        public var allAccounts: [Box] = [.inbox, .unread, .starred, .sent, .drafts]
        /// What each account shows, in order, and what's tucked behind its "More" (empty: no More).
        public var boxes: [Box] = [.inbox, .starred, .sent, .drafts, .archive]
        public var more: [Box] = [.important, .all, .spam, .trash]
        public var showFolders = true
        /// Folder paths to leave out (with what's inside them), in every account: `"newsletters"`, `"org/viv"`.
        public var hiddenFolders: [String] = []
        public var counts: Counts = .unread
        public var density: Density = .comfortable
        public var showIcons = true
        public var showAccountColors = true
        /// Shown under each account's address.
        public var sectionTitles = true
        /// Top to bottom. Missing ones are added at the end.
        public var sections: [Section] = [.favorites, .allAccounts, .accounts]
        /// Your own names for things, by key: a box (`"inbox": "Incoming"`), `"more"`, a section
        /// (`"favorites"`, `"allAccounts"`, `"folders"`), or an account's address. Folders are renamed in Gmail instead.
        public var names: [String: String] = [:]
        /// Folder paths in the order you've put them; folders not listed follow, A to Z, among their siblings.
        public var folderOrder: [String] = []
        /// Folders folded shut (by path, in every account) and accounts folded shut (by address).
        public var closedFolders: [String] = []
        public var closedAccounts: [String] = []

        public init() {}
    }

    /// A sidebar box: inbox, unread, starred, important, sent, drafts, archive (all mail less the inbox), all, spam, trash.
    public enum Box: String, Codable, CaseIterable, Sendable { case inbox, unread, starred, important, sent, drafts, archive, all, spam, trash }
    public enum DarkMail: String, Codable, CaseIterable, Sendable {
        case auto, always, off
        /// Whether an email is drawn dark. `designed`: it has backgrounds of its own, like a newsletter.
        public func showsDark(designed: Bool) -> Bool { self == .always || (self == .auto && !designed) }
    }
    public enum Section: String, Codable, CaseIterable, Sendable { case favorites, allAccounts, accounts }
    public enum Counts: String, Codable, CaseIterable, Sendable { case unread, none }
    public enum Density: String, Codable, CaseIterable, Sendable { case compact, comfortable, spacious }

    /// A pinned box or folder: `{"box": "inbox"}` (every account), `{"account": "me@gmail.com", "folder": "org/homelab"}`.
    /// `name` relabels it in the sidebar.
    public struct Favorite: Codable, Equatable, Hashable, Sendable {
        public var account: String?
        public var box: Box?
        public var folder: String?
        public var name: String?
        public init(account: String? = nil, box: Box? = nil, folder: String? = nil, name: String? = nil) {
            self.account = account; self.box = box; self.folder = folder; self.name = name
        }
        enum CodingKeys: String, CodingKey { case account, box, folder, name }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            account = try c.decodeIfPresent(String.self, forKey: .account)?.lowercased()
            box = try c.decodeIfPresent(Box.self, forKey: .box)
            folder = try c.decodeIfPresent(String.self, forKey: .folder)
            name = try c.decodeIfPresent(String.self, forKey: .name)
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(account, forKey: .account)
            try c.encodeIfPresent(box, forKey: .box)
            try c.encodeIfPresent(folder, forKey: .folder)
            try c.encodeIfPresent(name, forKey: .name)
        }
    }

    public struct Sending: Codable, Equatable, Sendable {
        /// 0 sends at once.
        public var undoSendSeconds = 5
    }

    public struct Sync: Codable, Equatable, Sendable {
        /// How often to ask Gmail what changed (one small request per account).
        public var pollSeconds = 15
        /// Conversations fetched per page, per account.
        public var pageSize = 40
        /// Requests in flight at once, per account.
        public var concurrency = 6
        /// Moves, archives, renames show at once; if Gmail hasn't confirmed one in this many seconds,
        /// post puts it back and says so.
        public var actionTimeout = 15
    }

    public struct Notifications: Codable, Equatable, Sendable {
        public var enabled = true
        /// full | senderOnly | none
        public var detail: NotificationDetail = .senderOnly
        public var dockBadge = true
        public var menuBarExtra = false
    }

    public enum NotificationDetail: String, Codable, CaseIterable, Sendable { case full, senderOnly, none }

    public struct Keys: Codable, Equatable, Sendable {
        /// Gmail-style single-key shortcuts (j/k, e, #, …) in the main window.
        public var singleKey = true
    }

    public struct Cache: Codable, Equatable, Sendable {
        /// Keep mail on disk so lists and messages open without waiting for Gmail.
        public var enabled = true
        /// Encrypt what's cached (AES-GCM, key in the keychain). Off makes the database readable with sqlite3.
        public var encrypt = true
        /// The cache trims least-recently-used messages and files past this size.
        public var maxSizeMB = 512
        /// Keep downloaded attachments too, up to `maxAttachmentMB` each.
        public var attachments = true
        public var maxAttachmentMB = 10
        /// Load mail from the last this many days ahead of time, in the background (0 = none, only what you
        /// open or scroll to). Stops before the cache is full.
        public var loadDays = 30
        /// After a list loads, fetch this many unread conversations ahead of time (0 = only the next one you'll open).
        public var prefetch = 5
    }

    public struct Account: Codable, Equatable, Sendable, Identifiable {
        public var email: String
        /// coral | sky | amber | green | violet | pink | teal
        public var color = "coral"
        /// Your name on mail you send from this account.
        public var name: String?
        public var signature: String?
        /// Set once post has brought this account's existing Gmail filters into `rules`. From then on
        /// `rules` is the truth for it. On a new machine it's already set, so nothing is imported twice.
        public var rulesImported = false
        public var id: String { email.lowercased() }
        public init(email: String, color: String = "coral", name: String? = nil, signature: String? = nil) {
            self.email = email; self.color = color; self.name = name; self.signature = signature
        }
        enum CodingKeys: String, CodingKey { case email, color, name, signature, rulesImported }
        // Accounts are a list, so the defaults merge can't fill them in: every field but email is optional here.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            email = try c.decode(String.self, forKey: .email)
            color = try c.decodeIfPresent(String.self, forKey: .color) ?? "coral"
            name = try c.decodeIfPresent(String.self, forKey: .name)
            signature = try c.decodeIfPresent(String.self, forKey: .signature)
            rulesImported = try c.decodeIfPresent(Bool.self, forKey: .rulesImported) ?? false
        }
        // Written out even when empty, so the file shows they exist and `post config set` can reach them.
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(email, forKey: .email)
            try c.encode(color, forKey: .color)
            try c.encode(name, forKey: .name)
            try c.encode(signature, forKey: .signature)
            try c.encode(rulesImported, forKey: .rulesImported)
        }
    }

    /// The same settings with numbers pulled into range.
    public func clamped() -> Config {
        var c = self
        c.sync.pollSeconds = min(3600, max(15, c.sync.pollSeconds))
        c.sync.pageSize = min(100, max(10, c.sync.pageSize))
        c.sync.concurrency = min(16, max(1, c.sync.concurrency))
        c.sync.actionTimeout = min(120, max(3, c.sync.actionTimeout))
        c.sending.undoSendSeconds = min(60, max(0, c.sending.undoSendSeconds))
        c.cache.maxSizeMB = min(100_000, max(16, c.cache.maxSizeMB))
        c.cache.maxAttachmentMB = min(100, max(0, c.cache.maxAttachmentMB))
        c.cache.loadDays = min(3650, max(0, c.cache.loadDays))
        c.cache.prefetch = min(50, max(0, c.cache.prefetch))
        var acts = Set<HoverAction>()
        c.reading.hoverActions = Array(c.reading.hoverActions.filter { acts.insert($0).inserted }.prefix(5))
        c.reading.darkMailSenders = Dictionary(c.reading.darkMailSenders.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        if Accent.color(c.appearance.accent) == nil { c.appearance.accent = "coral" }
        if c.appearance.iconColor != "app", Accent.color(c.appearance.iconColor) == nil { c.appearance.iconColor = "app" }
        var seen = Set<String>()
        c.accounts = c.accounts.filter { seen.insert($0.id).inserted }
        // Each box once per list; a favorite needs a box or a folder; folder paths without stray slashes.
        func unique(_ l: [Box]) -> [Box] { var s = Set<Box>(); return l.filter { s.insert($0).inserted } }
        c.sidebar.allAccounts = unique(c.sidebar.allAccounts)
        c.sidebar.boxes = unique(c.sidebar.boxes)
        c.sidebar.more = unique(c.sidebar.more).filter { !c.sidebar.boxes.contains($0) }
        var favs = Set<Favorite>()
        c.sidebar.favorites = c.sidebar.favorites.filter { ($0.box != nil) != ($0.folder != nil) && favs.insert($0).inserted }
        var seenSections = Set<Section>()
        c.sidebar.sections = (c.sidebar.sections + Section.allCases).filter { seenSections.insert($0).inserted }
        c.sidebar.names = c.sidebar.names.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        c.sidebar.hiddenFolders = c.sidebar.hiddenFolders.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }.filter { !$0.isEmpty }
        return c
    }

    public func account(_ id: String) -> Account? { accounts.first { $0.id == id.lowercased() } }
}

public enum ConfigError: LocalizedError {
    case invalid(String)
    case unknownKey(String)
    public var errorDescription: String? {
        switch self {
        case .invalid(let s): return s
        case .unknownKey(let k): return "There's no setting called “\(k)”. `post config show` lists them."
        }
    }
}

/// Reading and writing the config file, and the dotted-path access the CLI uses.
public enum ConfigFile {
    public static var url: URL {
        let env = ProcessInfo.processInfo.environment
        if let p = env["POST_CONFIG"], !p.isEmpty { return URL(fileURLWithPath: (p as NSString).expandingTildeInPath) }
        let base = env["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return base.appendingPathComponent("post/config.json")
    }

    /// The file's settings, or the defaults if there's no file yet.
    public static func load(from url: URL = url) throws -> Config {
        guard FileManager.default.fileExists(atPath: url.path) else { return Config() }
        return try parse(Data(contentsOf: url))
    }

    /// Whether the file has something in it post can't read (a typo, say). Saving over it would lose it.
    public static func isUnreadable(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) && (try? load(from: url)) == nil
    }

    /// Defaults first, the file's values on top, then decoded strictly so a wrong type is reported by path.
    public static func parse(_ data: Data) throws -> Config {
        let user: Any
        do { user = try JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) }
        catch { throw ConfigError.invalid("config.json isn't valid JSON: \((error as NSError).userInfo[NSDebugDescriptionErrorKey] ?? error.localizedDescription)") }
        guard let userDict = user as? [String: Any] else { throw ConfigError.invalid("config.json should be a JSON object.") }
        let defaults = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Config())) as! [String: Any]
        let merged = merge(defaults, userDict)
        do {
            let d = try JSONSerialization.data(withJSONObject: merged)
            return try JSONDecoder().decode(Config.self, from: d).clamped()
        } catch let DecodingError.typeMismatch(type, ctx) {
            throw ConfigError.invalid("config.json: “\(path(ctx))” should be \(describe(type)).")
        } catch let DecodingError.dataCorrupted(ctx) {
            let key = path(ctx)
            let name = ctx.codingPath.last(where: { $0.intValue == nil })?.stringValue ?? ""
            let allowed = choices[name].map { " Use one of: \($0)." } ?? ""
            throw ConfigError.invalid("config.json: “\(key)” has a value post doesn't know.\(allowed)")
        } catch let DecodingError.keyNotFound(key, ctx) {
            throw ConfigError.invalid("config.json: “\((ctx.codingPath + [key]).map(\.stringValue).joined(separator: "."))” is required.")
        }
    }

    public static func encode(_ c: Config) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var d = (try? e.encode(c)) ?? Data("{}".utf8)
        d.append(0x0A)
        return d
    }

    /// Writes atomically (a temp file, then a rename), so a crash never leaves half a file.
    public static func save(_ c: Config, to url: URL = url) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(c).write(to: url, options: .atomic)
    }

    // MARK: dotted paths (`post config get privacy.blockTrackers`)

    public static func get(_ keyPath: String, in c: Config) throws -> Any {
        var node: Any = try JSONSerialization.jsonObject(with: JSONEncoder().encode(c))
        for part in keyPath.split(separator: ".").map(String.init) where !part.isEmpty {
            if let dict = node as? [String: Any], let next = dict[part] { node = next }
            else if let arr = node as? [Any], let i = Int(part), arr.indices.contains(i) { node = arr[i] }
            else { throw ConfigError.unknownKey(keyPath) }
        }
        return node
    }

    /// Sets one value. `raw` is read as JSON when it parses (true, 30, "x", [..]) and as a string otherwise.
    public static func set(_ keyPath: String, raw: String, in c: Config) throws -> Config {
        let parts = keyPath.split(separator: ".").map(String.init)
        guard !parts.isEmpty else { throw ConfigError.unknownKey(keyPath) }
        _ = try get(keyPath, in: c) // must already exist: no typos turning into silent new keys
        let value: Any = (try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: [.fragmentsAllowed])) ?? raw
        let root = try JSONSerialization.jsonObject(with: JSONEncoder().encode(c))
        let updated = try setting(root, parts[...], to: value)
        return try parse(JSONSerialization.data(withJSONObject: updated))
    }

    public static func render(_ value: Any) -> String {
        if let s = value as? String { return s }
        if value is NSNull { return "null" }
        if let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
        if JSONSerialization.isValidJSONObject(value),
           let d = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            return String(decoding: d, as: UTF8.self)
        }
        return "\(value)"
    }

    private static func setting(_ node: Any, _ parts: ArraySlice<String>, to value: Any) throws -> Any {
        guard let key = parts.first else { return value }
        if var dict = node as? [String: Any] {
            dict[key] = try setting(dict[key] ?? [:], parts.dropFirst(), to: value)
            return dict
        }
        if var arr = node as? [Any], let i = Int(key), arr.indices.contains(i) {
            arr[i] = try setting(arr[i], parts.dropFirst(), to: value)
            return arr
        }
        throw ConfigError.unknownKey(parts.joined(separator: "."))
    }

    private static func merge(_ base: [String: Any], _ over: [String: Any]) -> [String: Any] {
        var out = base
        for (k, v) in over {
            if let b = base[k] as? [String: Any], let o = v as? [String: Any] { out[k] = merge(b, o) }
            else { out[k] = v }
        }
        return out
    }

    private static let choices: [String: String] = [
        "confirmLinks": list(Config.LinkConfirm.self),
        "detail": list(Config.NotificationDetail.self),
        "allAccounts": list(Config.Box.self),
        "boxes": list(Config.Box.self),
        "more": list(Config.Box.self),
        "box": list(Config.Box.self),
        "darkMail": list(Config.DarkMail.self),
        "sections": list(Config.Section.self),
        "counts": list(Config.Counts.self),
        "density": list(Config.Density.self),
        "hoverActions": list(Config.HoverAction.self),
        "mode": list(Config.Mode.self),
        "icon": list(Config.IconStyle.self),
    ]

    private static func list<T: CaseIterable & RawRepresentable>(_: T.Type) -> String where T.RawValue == String {
        T.allCases.map(\.rawValue).joined(separator: ", ")
    }

    private static func path(_ ctx: DecodingError.Context) -> String {
        ctx.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
    }

    private static func describe(_ t: Any.Type) -> String {
        switch t {
        case is Bool.Type: return "true or false"
        case is Int.Type: return "a whole number"
        case is String.Type: return "a string"
        default: return "\(t)"
        }
    }
}
