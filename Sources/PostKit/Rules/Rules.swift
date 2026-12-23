import Foundation

// MARK: config

extension Config {
    /// A rule: mail that matches `when` gets `then`, as it arrives. Rules live in config.json, and post
    /// makes Gmail's filters match them, so they run on Google's servers even with post closed, and a
    /// new machine with the same config.json ends up with the same rules.
    ///
    /// A rule takes its mail out of the inbox (into `then.folder`, or, with none, into Archive) unless
    /// `then.keepInInbox` says to leave it there, with the folder's label on it.
    ///
    ///     {"name": "DoorDash", "when": {"from": "doordash.com"}, "then": {"markRead": true}}
    public struct Rule: Codable, Equatable, Hashable, Sendable {
        public var name = ""
        /// nil: every account.
        public var account: String?
        /// Off: kept here, but not in Gmail.
        public var enabled = true
        public var when = When()
        public var then = Then()

        public init(name: String = "", account: String? = nil, enabled: Bool = true, when: When = When(), then: Then = Then()) {
            self.name = name; self.account = account; self.enabled = enabled; self.when = when; self.then = then
        }

        public struct When: Codable, Equatable, Hashable, Sendable {
            /// An address or part of one: `doordash.com`, `alerts@github.com`.
            public var from: String?
            public var to: String?
            public var subject: String?
            /// Gmail search words that must be there: `"ci run" OR deploy`.
            public var words: String?
            /// Gmail search words that must not be there.
            public var without: String?
            public var hasAttachment = false

            public init(from: String? = nil, to: String? = nil, subject: String? = nil, words: String? = nil,
                        without: String? = nil, hasAttachment: Bool = false) {
                self.from = from; self.to = to; self.subject = subject; self.words = words; self.without = without
                self.hasAttachment = hasAttachment
            }
        }

        public struct Then: Codable, Equatable, Hashable, Sendable {
            /// A folder path, made in Gmail if it isn't there. None: Archive.
            public var folder: String?
            public var markRead = false
            public var star = false
            /// true: always important; false: never; nil: leave it to Gmail.
            public var important: Bool?
            public var neverSpam = false
            public var trash = false
            /// An address Gmail forwards to. It has to be verified in Gmail's settings first.
            public var forward: String?
            /// Leave it in the inbox (the folder, if any, goes on as a label). Off: out of the inbox.
            public var keepInInbox = false

            public init(folder: String? = nil, markRead: Bool = false, star: Bool = false,
                        important: Bool? = nil, neverSpam: Bool = false, trash: Bool = false, forward: String? = nil,
                        keepInInbox: Bool = false) {
                self.folder = folder; self.markRead = markRead; self.star = star
                self.important = important; self.neverSpam = neverSpam; self.trash = trash; self.forward = forward
                self.keepInInbox = keepInInbox
            }
        }

        /// Whether it says which mail.
        public var isComplete: Bool { when.criteriaCount > 0 }

        public func applies(to account: String) -> Bool { self.account == nil || self.account == account.lowercased() }

        /// Its name, or with none, what it's about: the sender, the subject, or "New rule".
        public var displayName: String {
            name.trimmingCharacters(in: .whitespaces).isEmpty
                ? [when.from, when.subject, when.to, when.words].compactMap(\.nonEmpty).first ?? "New rule"
                : name
        }

        /// A one-line summary: "from doordash.com → Archive, mark read".
        public var summary: String {
            (conditions.isEmpty ? "(which mail?)" : conditions.joined(separator: ", ")) + " → " + actions.joined(separator: ", ")
        }

        /// Which mail, a phrase per condition: "from doordash.com", "subject “Your order”".
        public var conditions: [String] {
            var w: [String] = []
            func quoted(_ s: String) -> String { s.contains("\"") ? s : "“\(s)”" }
            if let s = when.from.nonEmpty { w.append("from \(s)") }
            if let s = when.to.nonEmpty { w.append("to \(s)") }
            if let s = when.subject.nonEmpty { w.append("subject \(quoted(s))") }
            if let s = when.words.nonEmpty { w.append("has \(quoted(s))") }
            if let s = when.without.nonEmpty { w.append("without \(quoted(s))") }
            if when.hasAttachment { w.append("with attachment") }
            return w
        }

        /// What happens to it: where it goes first, then the rest: "Archive", "mark read".
        public var actions: [String] {
            var t: [String] = []
            if then.keepInInbox {
                t.append(then.folder.nonEmpty.map { "label \($0)" } ?? "keep in inbox")
            } else {
                t.append(then.folder.nonEmpty.map { "move to \($0)" } ?? "Archive")
            }
            if then.markRead { t.append("mark read") }
            if then.star { t.append("star") }
            if then.important == true { t.append("mark important") }
            if then.important == false { t.append("never important") }
            if then.neverSpam { t.append("never spam") }
            if then.trash { t.append("delete") }
            if let f = then.forward.nonEmpty { t.append("forward to \(f)") }
            return t
        }

        // Only what's set is written, so a rule in the file reads like the sentence it is.
        enum CodingKeys: String, CodingKey { case name, account, enabled, when, then }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            account = try c.decodeIfPresent(String.self, forKey: .account)?.lowercased()
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
            when = try c.decodeIfPresent(When.self, forKey: .when) ?? When()
            then = try c.decodeIfPresent(Then.self, forKey: .then) ?? Then()
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(name, forKey: .name)
            try c.encodeIfPresent(account, forKey: .account)
            if !enabled { try c.encode(false, forKey: .enabled) }
            try c.encode(when, forKey: .when)
            try c.encode(then, forKey: .then)
        }
    }
}

extension Config.Rule.When {
    var criteriaCount: Int {
        [from, to, subject, words, without].compactMap(\.nonEmpty).count + (hasAttachment ? 1 : 0)
    }
    enum CodingKeys: String, CodingKey { case from, to, subject, words, without, hasAttachment }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        from = try c.decodeIfPresent(String.self, forKey: .from)
        to = try c.decodeIfPresent(String.self, forKey: .to)
        subject = try c.decodeIfPresent(String.self, forKey: .subject)
        words = try c.decodeIfPresent(String.self, forKey: .words)
        without = try c.decodeIfPresent(String.self, forKey: .without)
        hasAttachment = try c.decodeIfPresent(Bool.self, forKey: .hasAttachment) ?? false
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(from.nonEmpty, forKey: .from)
        try c.encodeIfPresent(to.nonEmpty, forKey: .to)
        try c.encodeIfPresent(subject.nonEmpty, forKey: .subject)
        try c.encodeIfPresent(words.nonEmpty, forKey: .words)
        try c.encodeIfPresent(without.nonEmpty, forKey: .without)
        if hasAttachment { try c.encode(true, forKey: .hasAttachment) }
    }
}

extension Config.Rule.Then {
    enum CodingKeys: String, CodingKey { case folder, markRead, star, important, neverSpam, trash, forward, keepInInbox }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folder = try c.decodeIfPresent(String.self, forKey: .folder)
        markRead = try c.decodeIfPresent(Bool.self, forKey: .markRead) ?? false
        star = try c.decodeIfPresent(Bool.self, forKey: .star) ?? false
        important = try c.decodeIfPresent(Bool.self, forKey: .important)
        neverSpam = try c.decodeIfPresent(Bool.self, forKey: .neverSpam) ?? false
        trash = try c.decodeIfPresent(Bool.self, forKey: .trash) ?? false
        forward = try c.decodeIfPresent(String.self, forKey: .forward)
        keepInInbox = try c.decodeIfPresent(Bool.self, forKey: .keepInInbox) ?? false
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(folder.nonEmpty, forKey: .folder)
        if markRead { try c.encode(true, forKey: .markRead) }
        if star { try c.encode(true, forKey: .star) }
        try c.encodeIfPresent(important, forKey: .important)
        if neverSpam { try c.encode(true, forKey: .neverSpam) }
        if trash { try c.encode(true, forKey: .trash) }
        try c.encodeIfPresent(forward.nonEmpty, forKey: .forward)
        if keepInInbox { try c.encode(true, forKey: .keepInInbox) }
    }
}

extension Optional where Wrapped == String {
    /// The string trimmed, or nil when there's nothing in it.
    var nonEmpty: String? {
        guard let s = self?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}

// MARK: Gmail's filters

public struct GmailFilter: Codable, Equatable, Sendable {
    public var id: String?
    public var criteria: Criteria
    public var action: Action

    public init(id: String? = nil, criteria: Criteria, action: Action) { self.id = id; self.criteria = criteria; self.action = action }

    public struct Criteria: Codable, Equatable, Sendable {
        public var from: String?
        public var to: String?
        public var subject: String?
        public var query: String?
        public var negatedQuery: String?
        public var hasAttachment: Bool?
        public var excludeChats: Bool?
        public var size: Int?
        public var sizeComparison: String?
        public init(from: String? = nil, to: String? = nil, subject: String? = nil, query: String? = nil, negatedQuery: String? = nil,
                    hasAttachment: Bool? = nil, excludeChats: Bool? = nil, size: Int? = nil, sizeComparison: String? = nil) {
            self.from = from; self.to = to; self.subject = subject; self.query = query; self.negatedQuery = negatedQuery
            self.hasAttachment = hasAttachment; self.excludeChats = excludeChats; self.size = size; self.sizeComparison = sizeComparison
        }
    }

    public struct Action: Codable, Equatable, Sendable {
        public var addLabelIds: [String]?
        public var removeLabelIds: [String]?
        public var forward: String?
        public init(addLabelIds: [String]? = nil, removeLabelIds: [String]? = nil, forward: String? = nil) {
            self.addLabelIds = addLabelIds; self.removeLabelIds = removeLabelIds; self.forward = forward
        }
    }
}

public struct GmailFilterList: Codable, Sendable {
    public var filter: [GmailFilter]?
}

// MARK: keeping Gmail in step with the config

/// Turns rules into Gmail filters and back, and works out what to change so Gmail matches the config.
/// Gmail can't edit a filter, so a changed rule is its old filter deleted and a new one made.
public enum RuleSync {
    /// What `apply` would do, or did.
    public struct Plan: Equatable, Sendable {
        /// Rules with no filter in Gmail yet.
        public var create: [Config.Rule] = []
        /// Filters for rules you've since changed, turned off or removed.
        public var delete: [GmailFilter] = []
        /// Filters in Gmail that no rule accounts for (made in Gmail on the web, say). Never deleted
        /// without asking: they're offered to import or delete.
        public var unknown: [GmailFilter] = []
        /// Folders rules move mail to that don't exist yet.
        public var folders: [String] = []
        public var inStep: Int = 0
        public var isEmpty: Bool { create.isEmpty && delete.isEmpty && folders.isEmpty }
    }

    /// A rule as a filter, given folder ids by path; nil when its folder doesn't exist (yet) or it's incomplete.
    public static func filter(for rule: Config.Rule, folders: [String: String]) -> GmailFilter? {
        guard rule.isComplete else { return nil }
        let w = rule.when, t = rule.then
        var add: [String] = [], remove: [String] = []
        if let f = t.folder.nonEmpty {
            guard let id = folders[f] else { return nil }
            add.append(id)
        }
        if t.star { add.append("STARRED") }
        if t.important == true { add.append("IMPORTANT") }
        if t.trash { add.append("TRASH") }
        // Out of the inbox, into its folder or Archive, unless it's kept there.
        if !t.keepInInbox { remove.append("INBOX") }
        if t.markRead { remove.append("UNREAD") }
        if t.neverSpam { remove.append("SPAM") }
        if t.important == false { remove.append("IMPORTANT") }
        return GmailFilter(
            criteria: .init(from: w.from.nonEmpty, to: w.to.nonEmpty, subject: w.subject.nonEmpty, query: w.words.nonEmpty,
                            negatedQuery: w.without.nonEmpty, hasAttachment: w.hasAttachment ? true : nil),
            action: .init(addLabelIds: add.isEmpty ? nil : add, removeLabelIds: remove.isEmpty ? nil : remove, forward: t.forward.nonEmpty))
    }

    /// The same filter, whatever order Gmail lists label ids in and whatever it says about chats.
    static func key(_ f: GmailFilter) -> String {
        let c = f.criteria, a = f.action
        func n(_ s: String?) -> String { s.nonEmpty?.lowercased() ?? "" }
        return [n(c.from), n(c.to), n(c.subject), n(c.query), n(c.negatedQuery), c.hasAttachment == true ? "a" : "",
                c.size.map { "\($0)\(c.sizeComparison ?? "")" } ?? "",
                (a.addLabelIds ?? []).sorted().joined(separator: ","), (a.removeLabelIds ?? []).sorted().joined(separator: ","), n(a.forward)]
            .joined(separator: "|")
    }

    /// A Gmail filter as a rule, given folder paths by id; nil when post can't say it (more than one
    /// folder, a size test, a category).
    public static func rule(from f: GmailFilter, folders: [String: String], account: String) -> Config.Rule? {
        let c = f.criteria
        guard c.size == nil else { return nil }
        var then = Config.Rule.Then()
        var userLabels: [String] = []
        for id in f.action.addLabelIds ?? [] {
            switch id {
            case "STARRED": then.star = true
            case "IMPORTANT": then.important = true
            case "TRASH": then.trash = true
            default:
                guard let path = folders[id] else { return nil } // a category or a system label post doesn't show
                userLabels.append(path)
            }
        }
        guard userLabels.count <= 1 else { return nil }
        then.folder = userLabels.first
        then.keepInInbox = !(f.action.removeLabelIds ?? []).contains("INBOX")
        for id in f.action.removeLabelIds ?? [] {
            switch id {
            case "INBOX": break
            case "UNREAD": then.markRead = true
            case "SPAM": then.neverSpam = true
            case "IMPORTANT": then.important = false
            default: return nil
            }
        }
        then.forward = f.action.forward
        let when = Config.Rule.When(from: c.from, to: c.to, subject: c.subject, words: c.query, without: c.negatedQuery,
                                    hasAttachment: c.hasAttachment == true)
        let name = [c.from, c.to, c.subject, c.query].compactMap(\.nonEmpty).first ?? "Imported rule"
        let r = Config.Rule(name: name, account: account.lowercased(), when: when, then: then)
        return r.isComplete ? r : nil
    }

    /// What it would take for `account`'s filters to match `rules`. `previous` is the rules as they were
    /// before your last change: filters that match those and not the current ones are post's to delete.
    public static func plan(rules: [Config.Rule], previous: [Config.Rule] = [], account: String,
                            filters: [GmailFilter], labels: [GmailLabel]) -> Plan {
        let mine = rules.filter { $0.enabled && $0.applies(to: account) && $0.isComplete }
        let before = previous.filter { $0.enabled && $0.applies(to: account) && $0.isComplete }
        let byPath = Dictionary(labels.filter { $0.type != "system" }.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        var plan = Plan()
        var wanted = Set<String>()
        for r in mine {
            if let f = r.then.folder.nonEmpty, byPath[f] == nil {
                if !plan.folders.contains(f) { plan.folders.append(f) }
                plan.create.append(r)
                continue
            }
            guard let f = filter(for: r, folders: byPath) else { continue }
            let k = key(f)
            if wanted.insert(k).inserted, !filters.contains(where: { key($0) == k }) { plan.create.append(r) }
        }
        let old = Set(before.compactMap { filter(for: $0, folders: byPath) }.map(key))
        for f in filters {
            let k = key(f)
            if wanted.contains(k) { plan.inStep += 1 }
            else if old.contains(k) { plan.delete.append(f) }
            else { plan.unknown.append(f) }
        }
        return plan
    }

    /// Makes Gmail match: missing folders (and their parents), then old filters out, then new ones in.
    /// Returns the plan for what's left (normally only `unknown`).
    @discardableResult
    public static func apply(rules: [Config.Rule], previous: [Config.Rule] = [], account: String, service: MailService) async throws -> Plan {
        var labels = try await service.labelList()
        let first = plan(rules: rules, previous: previous, account: account, filters: try await service.filters(), labels: labels)
        if !first.folders.isEmpty {
            var have = Set(labels.map(\.name))
            for path in first.folders {
                let parts = path.split(separator: "/").map(String.init)
                for i in parts.indices {
                    let p = parts[...i].joined(separator: "/")
                    if have.insert(p).inserted { labels.append(try await service.createLabel(name: p)) }
                }
            }
        }
        let filters = try await service.filters()
        let p = plan(rules: rules, previous: previous, account: account, filters: filters, labels: labels)
        for f in p.delete { if let id = f.id { try await service.deleteFilter(id: id) } }
        let byPath = Dictionary(labels.filter { $0.type != "system" }.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        for r in p.create { if let f = filter(for: r, folders: byPath) { _ = try await service.createFilter(f) } }
        return plan(rules: rules, account: account, filters: try await service.filters(), labels: labels)
    }

    /// The Gmail search that finds mail a rule matches, for running it on what's already there.
    public static func query(for rule: Config.Rule) -> String {
        let w = rule.when
        var q: [String] = []
        func group(_ s: String) -> String { s.contains(" ") ? "(\(s))" : s }
        if let s = w.from.nonEmpty { q.append("from:" + group(s)) }
        if let s = w.to.nonEmpty { q.append("to:" + group(s)) }
        if let s = w.subject.nonEmpty { q.append("subject:" + group(s)) }
        if let s = w.words.nonEmpty { q.append(group(s)) }
        if let s = w.without.nonEmpty { q.append("-" + group(s)) }
        if w.hasAttachment { q.append("has:attachment") }
        return q.joined(separator: " ")
    }
}
