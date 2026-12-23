import AppKit
import PostKit
import SwiftUI

/// Rules: a list, and one rule at a time in its own page. Made here, kept in config.json under `rules`,
/// and put into Gmail as filters by post.
struct RulesSettings: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Int?
    @State private var search = ""
    /// Shown under a heading per account instead of as one list in the order they're kept.
    @AppStorage("rulesByAccount") private var byAccount = true
    private var grouped: Bool { byAccount && model.accounts.count > 1 && !rules.isEmpty }
    private var rules: [Config.Rule] { model.prefs.config.rules }

    var body: some View {
        Group {
            if let i = editing, rules.indices.contains(i) {
                RuleEditor(index: i, back: { back(from: i) }, run: { run(i) })
                    .id(i)
            } else {
                list
            }
        }
        .onAppear { if let r = model.editRule { editing = r; model.editRule = nil } }
        .onChange(of: model.editRule) { _, r in if let r { editing = r; model.editRule = nil } }
        // Settings closed (or another page opened) mid-edit: same as going back, so a blank rule doesn't linger.
        .onDisappear { if let i = editing { back(from: i) } }
    }

    // MARK: the list

    private var list: some View {
        Page(intro: "Rules sort new mail as it arrives: into a folder, into Archive, or just marked and left in your inbox. Gmail runs them top to bottom, on Google's servers, so they work even with post closed. They're kept in config.json, so your other Macs get the same ones.") {
            if !grouped { ForEach(model.accounts) { a in status(a) } }

            HStack(spacing: 10) {
                FilterField(prompt: "Search rules by name or what they do", text: $search)
                if model.accounts.count > 1 {
                    Segmented(options: [(true, "By account"), (false, "In order")], selection: $byAccount)
                        .help("By account: under each account. In order: one list, top to bottom. Drag to reorder in either.")
                }
                Button { newRule() } label: { Label("Add rule", systemImage: "plus").frame(height: 21) }
                    .buttonStyle(QuietButtonStyle(prominent: true))
            }

            let shown = rules.indices.filter(matches)
            if rules.isEmpty {
                VStack(spacing: 6) {
                    Text("No rules yet").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                    Text("Click Add rule, or right-click an email and choose Make a rule….")
                        .font(.system(size: 12)).foregroundStyle(Theme.faint)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 28)
                .modifier(RuleCard())
            } else if shown.isEmpty {
                Text("No rule matches “\(search)”.").font(.system(size: 12.5)).foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity).padding(.vertical, 22)
                    .modifier(RuleCard())
            } else if grouped {
                ForEach(accountGroups(shown), id: \.key) { g in
                    VStack(alignment: .leading, spacing: 8) {
                        if let a = model.account(g.key) {
                            status(a)
                        } else {
                            Text(g.key.isEmpty ? "Every account" : g.key).font(Theme.mono(11)).foregroundStyle(Theme.muted)
                        }
                        if g.rules.isEmpty {
                            Text("No rules for this account.").font(.system(size: 12)).foregroundStyle(Theme.faint)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 40)
                                .modifier(RuleCard())
                        } else {
                            ruleList(g.rules, showAccount: false)
                        }
                    }
                }
            } else {
                ruleList(shown, showAccount: model.accounts.count > 1)
            }
        }
    }

    /// These rules in a card. Dragging one moves it among the others shown; rules elsewhere keep their places.
    private func ruleList(_ list: [Int], showAccount: Bool) -> some View {
        Group {
            if search.isEmpty {
                OrderEditor(ids: list.map(String.init), rowHeight: Self.rowHeight, move: { ids in
                    let old = rules, order = ids.compactMap(Int.init)
                    guard order.count == list.count, order.allSatisfy(old.indices.contains) else { return }
                    model.prefs.update { c in for (slot, from) in zip(list, order) { c.rules[slot] = old[from] } }
                }) { id in
                    if let i = Int(id), rules.indices.contains(i) { ruleRow(i, among: list, showAccount: showAccount) }
                }
            } else {
                // Filtered: no dragging, since the rows in between aren't there to drop among.
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element) { n, i in
                        ruleRow(i, among: [], showAccount: showAccount)
                            .padding(.leading, 14).padding(.trailing, 12).frame(height: Self.rowHeight)
                            .overlay(alignment: .top) { if n > 0 { Rectangle().fill(Theme.border).frame(height: 1) } }
                    }
                }
            }
        }
        .modifier(RuleCard())
    }

    private static let rowHeight: CGFloat = 52

    /// Rules under each account, in the sidebar's account order; rules for every account ("") last.
    /// An account with none is still listed, for its Gmail status, unless you're searching.
    private func accountGroups(_ shown: [Int]) -> [(key: String, rules: [Int])] {
        var keys = model.accounts.map(\.id)
        for i in shown { let k = rules[i].account?.lowercased() ?? ""; if !k.isEmpty && !keys.contains(k) { keys.append(k) } }
        keys.append("")
        return keys.compactMap { k in
            let r = shown.filter { (rules[$0].account?.lowercased() ?? "") == k }
            return r.isEmpty && (k.isEmpty || !search.isEmpty) ? nil : (k, r)
        }
    }

    private func matches(_ i: Int) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty || rules[i].displayName.lowercased().contains(q) || rules[i].summary.lowercased().contains(q)
    }

    /// Name and which mail on the left, what happens to it in a column on the right, then the switch and "…".
    /// `among`: the rules it can move up and down between.
    private func ruleRow(_ i: Int, among: [Int], showAccount: Bool) -> some View {
        let r = rules[i]
        return HStack(spacing: 12) {
            Button { editing = i } label: {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            // Whose mail, by color: the accounts are listed with theirs above.
                            if showAccount, let a = r.account {
                                Circle().fill(model.account(a).map { Color(hex: $0.color.hex) } ?? Theme.faint).frame(width: 7, height: 7)
                                    .help(a).accessibilityLabel(a)
                            }
                            Text(r.displayName).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                        }
                        Text(r.isComplete ? r.conditions.joined(separator: " · ") : "Not set up yet: say which mail it's for")
                            .font(.system(size: 11.5)).foregroundStyle(r.isComplete ? Theme.faint : Theme.warn)
                    }
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    outcome(r).frame(width: 136, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(r.enabled ? 1 : 0.55)
            .help(r.isComplete ? r.summary : "Edit this rule")
            Toggle("", isOn: Binding(get: { r.enabled }, set: { v in model.prefs.update { if $0.rules.indices.contains(i) { $0.rules[i].enabled = v } } }))
                .labelsHidden().disabled(!r.isComplete)
                .help(r.isComplete ? (r.enabled ? "On: in Gmail" : "Off: kept here, not in Gmail") : "Say which mail first")
            IconButton(symbol: "ellipsis", help: "Edit, move, duplicate, run or delete") { more(i, among: among) }
        }
    }

    /// Where the mail goes, with anything else done to it underneath.
    private func outcome(_ r: Config.Rule) -> some View {
        let t = r.then
        let symbol = t.trash ? "trash" : t.keepInInbox ? "tray" : t.folder.filled != nil ? "folder" : "archivebox"
        let all = r.actions
        let folder = t.keepInInbox ? nil : t.folder.filled // its icon says "move to"
        let first = t.trash ? "Delete" : folder ?? all[0].prefix(1).uppercased() + all[0].dropFirst()
        let rest = all.dropFirst().filter { !(t.trash && $0 == "delete") }.joined(separator: ", ")
        return HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(first).font(.system(size: 12.5)).foregroundStyle(Theme.ink).truncationMode(.middle)
                if !rest.isEmpty { Text(rest).font(.system(size: 11.5)).foregroundStyle(Theme.faint) }
            }
            .lineLimit(1)
        }
    }

    private enum More: Hashable { case edit, up, down, run, duplicate, delete }

    private func more(_ i: Int, among: [Int]) {
        let at = among.firstIndex(of: i)
        let above = at.flatMap { $0 > 0 ? among[$0 - 1] : nil }
        let below = at.flatMap { $0 + 1 < among.count ? among[$0 + 1] : nil }
        var moves: [(value: More, label: String)] = []
        if above != nil { moves.append((.up, "Move up")) }
        if below != nil { moves.append((.down, "Move down")) }
        FloatingMenu.shared.choose([
            DropdownSection(items: [(More.edit, "Edit"), (.duplicate, "Duplicate"), (.run, "Run on mail I already have…")]),
            DropdownSection(items: moves),
            DropdownSection(items: [(More.delete, "Delete rule…")]),
        ].filter { !$0.items.isEmpty }) { choice in
            guard rules.indices.contains(i) else { return }
            switch choice {
            case .edit: editing = i
            case .up: swap(i, above)
            case .down: swap(i, below)
            case .run: run(i)
            case .duplicate:
                var copy = rules[i]
                copy.name = copy.displayName + " copy"
                copy.enabled = false
                model.prefs.update { $0.rules.insert(copy, at: i + 1) }
            case .delete: confirmDelete(i)
            }
        }
    }

    private func swap(_ i: Int, _ j: Int?) {
        guard let j, rules.indices.contains(i), rules.indices.contains(j) else { return }
        withAnimation(.easeOut(duration: 0.15)) { model.prefs.update { $0.rules.swapAt(i, j) } }
    }

    private func confirmDelete(_ i: Int) {
        guard rules.indices.contains(i) else { return }
        let model = model, r = rules[i]
        PostDialog.shared.show(.init(title: "Delete “\(r.displayName)”?",
                                     message: "Its Gmail filter goes too. Mail it already sorted stays where it is.",
                                     confirm: "Delete rule", destructive: true, onConfirm: { _ in
            model.prefs.update { c in if let j = c.rules.firstIndex(of: r) { c.rules.remove(at: j) } }
        }))
    }

    private func newRule() {
        model.prefs.update { $0.rules.append(Config.Rule(enabled: false, then: Config.Rule.startingAction)) }
        editing = rules.count - 1
    }

    /// Back to the list. A new rule left with nothing in it is dropped rather than kept as clutter.
    private func back(from i: Int) {
        editing = nil
        if rules.indices.contains(i), rules[i].name.trimmingCharacters(in: .whitespaces).isEmpty, !rules[i].isComplete,
           [Config.Rule.startingAction, Config.Rule.Then()].contains(rules[i].then) {
            model.prefs.update { $0.rules.remove(at: i) }
        }
    }

    private func run(_ i: Int) {
        guard rules.indices.contains(i) else { return }
        let r = rules[i], model = model
        PostDialog.shared.show(.init(title: "Run “\(r.displayName)” on the mail you already have?", message: r.summary,
                                     confirm: "Run it", onConfirm: { _ in Task { await model.runOnExisting(r) } }))
    }

    @ViewBuilder
    private func status(_ a: AccountInfo) -> some View {
        let st = model.ruleStatus[a.id]
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: a.color.hex)).frame(width: 7, height: 7)
                Text(a.email).font(Theme.mono(11)).foregroundStyle(Theme.muted)
                Spacer()
                if st?.working == true {
                    ProgressView().controlSize(.mini)
                    Text("Updating Gmail…").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                } else if st?.needsPermission == true {
                    Text("Needs permission").font(.system(size: 11.5)).foregroundStyle(Theme.warn)
                    Button("Sign in again") { model.signIn() }.buttonStyle(QuietButtonStyle())
                } else if let e = st?.error {
                    Text(e).font(.system(size: 11.5)).foregroundStyle(Theme.danger).lineLimit(2)
                    Button("Try again") { model.syncRules(a.id) }.buttonStyle(QuietButtonStyle())
                } else if let p = st?.plan {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.ok)
                    Text("Gmail matches · \(p.inStep) filter\(p.inStep == 1 ? "" : "s")").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                } else {
                    Text("Not checked yet").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                }
            }
            if st?.needsPermission == true {
                Note("This account was signed in before post asked to manage Gmail filters. Sign in again and leave the settings box ticked.")
            }
            if let unknown = st?.plan?.unknown, !unknown.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(unknown.enumerated()), id: \.offset) { _, f in
                        SettingRow(label: describe(f, account: a.id), symbol: "questionmark.circle") {
                            Button("Keep as a rule") { model.adopt(f, in: a.id) }.buttonStyle(QuietButtonStyle())
                            Button("Delete from Gmail") { Task { await model.deleteFilter(f, in: a.id) } }.buttonStyle(QuietButtonStyle(danger: true))
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.warn.opacity(0.35), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                Note("In Gmail but not in config.json, so not on your other machines. Made in Gmail on the web, most likely.")
            }
        }
    }

    private func describe(_ f: GmailFilter, account: String) -> String {
        let byId = Dictionary((model.labels[account] ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        if let r = RuleSync.rule(from: f, folders: byId, account: account) { return r.summary }
        let c = f.criteria
        let what = [c.from, c.to, c.subject, c.query].compactMap { $0 }.joined(separator: " · ")
        return what + ((f.action.removeLabelIds ?? []).contains("INBOX") ? " (post can't show all of this one)" : " (leaves mail in the inbox)")
    }
}

extension Config.Rule {
    /// What a new rule does until you change it: archive the mail, marked as read.
    static let startingAction = Then(markRead: true)
}

private struct RuleCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// One rule, in its own page, in three numbered steps: name it, say which mail, say what to do with it.
/// Only the conditions and actions in use are shown; the rest are in the "Add" menus.
struct RuleEditor: View {
    @Environment(AppModel.self) private var model
    let index: Int
    let back: () -> Void
    let run: () -> Void

    /// Conditions you've added but not filled in yet (so they don't vanish while empty).
    @State private var pending: [Condition] = []
    @State private var forwarding = false
    @State private var newFolder = false
    @FocusState private var focus: Condition?

    /// Empty for the moment it takes to close, if the rule was deleted from the file meanwhile.
    private var rule: Config.Rule {
        let all = model.prefs.config.rules
        return all.indices.contains(index) ? all[index] : Config.Rule()
    }
    private func set(_ change: @escaping (inout Config.Rule) -> Void) {
        model.prefs.update { c in if c.rules.indices.contains(index) { change(&c.rules[index]) } }
    }
    private func text(_ kp: WritableKeyPath<Config.Rule, String?>) -> Binding<String> {
        Binding(get: { rule[keyPath: kp] ?? "" }, set: { v in set { $0[keyPath: kp] = v.isEmpty ? nil : v } })
    }

    /// Folders in the accounts this rule is for, for the folder menu.
    private var folders: [String] {
        let ids = rule.account.map { [$0] } ?? model.accounts.map(\.id)
        return Array(Set(ids.flatMap { model.userLabels($0).map(\.name) })).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: conditions

    enum Condition: String, CaseIterable, Identifiable {
        case from, to, subject, words, without, attachment
        var id: String { rawValue }
        var label: String {
            switch self {
            case .from: "From"
            case .to: "Sent to"
            case .subject: "Subject includes"
            case .words: "Message includes"
            case .without: "Message doesn't include"
            case .attachment: "Has an attachment"
            }
        }
        var example: String {
            switch self {
            case .from: "An address or domain: doordash.com, alerts@github.com"
            case .to: "me+orders@gmail.com"
            case .subject: "Your order"
            case .words: "Words or a Gmail search: \"ci run\" OR deploy"
            case .without: "receipt"
            case .attachment: ""
            }
        }
        var keyPath: WritableKeyPath<Config.Rule, String?>? {
            switch self {
            case .from: \.when.from
            case .to: \.when.to
            case .subject: \.when.subject
            case .words: \.when.words
            case .without: \.when.without
            case .attachment: nil
            }
        }
        static func menu(_ allowed: [Condition]) -> [DropdownSection<Condition>] {
            [DropdownSection(title: "People", items: [Condition.from, .to].filter(allowed.contains).map { ($0, $0.label) }),
             DropdownSection(title: "What it says", items: [Condition.subject, .words, .without].filter(allowed.contains).map { ($0, $0.label) }),
             DropdownSection(title: "Attachments", items: [Condition.attachment].filter(allowed.contains).map { ($0, $0.label) })]
                .filter { !$0.items.isEmpty }
        }
    }

    private func isSet(_ c: Condition) -> Bool {
        if let kp = c.keyPath { return rule[keyPath: kp].filled != nil }
        return rule.when.hasAttachment
    }
    /// Set ones in their usual order, then ones you've just added, in the order you added them.
    private var shown: [Condition] { Condition.allCases.filter { isSet($0) && !pending.contains($0) } + pending }
    private var unused: [Condition] { Condition.allCases.filter { !shown.contains($0) } }

    private func add(_ c: Condition) {
        if c == .attachment { set { $0.when.hasAttachment = true } } else { pending.append(c); focus = c }
    }
    private func remove(_ c: Condition) {
        pending.removeAll { $0 == c }
        if let kp = c.keyPath { set { $0[keyPath: kp] = nil } } else { set { $0.when.hasAttachment = false } }
    }
    /// Turns one condition into another, keeping what was typed and its place.
    private func change(_ old: Condition, to new: Condition) {
        guard old != new else { return }
        let value = old.keyPath.flatMap { rule[keyPath: $0] }
        let order = shown.map { $0 == old ? new : $0 }
        remove(old)
        if let kp = new.keyPath { set { $0[keyPath: kp] = value } } else { set { $0.when.hasAttachment = true } }
        pending = order
        focus = new.keyPath == nil ? nil : new
    }

    // MARK: actions

    enum Action: Hashable, CaseIterable {
        case markRead, star, important, notImportant, neverSpam, forward, trash
        var label: String {
            switch self {
            case .markRead: "Mark as read"
            case .star: "Star it"
            case .important: "Mark as important"
            case .notImportant: "Never mark as important"
            case .neverSpam: "Never send to spam"
            case .forward: "Forward to"
            case .trash: "Delete it"
            }
        }
    }

    private func isOn(_ a: Action) -> Bool {
        let t = rule.then
        switch a {
        case .markRead: return t.markRead
        case .star: return t.star
        case .important: return t.important == true
        case .notImportant: return t.important == false
        case .neverSpam: return t.neverSpam
        case .forward: return forwarding || t.forward.filled != nil
        case .trash: return t.trash
        }
    }
    private var actions: [Action] { Action.allCases.filter(isOn) }
    private var actionMenu: [DropdownSection<Action>] {
        let free = Action.allCases.filter { a in
            !isOn(a) && !(a == .important && isOn(.notImportant)) && !(a == .notImportant && isOn(.important))
        }
        return [DropdownSection(title: "Mark", items: [Action.markRead, .star, .important, .notImportant].filter(free.contains).map { ($0, $0.label) }),
                DropdownSection(title: "Send", items: [Action.forward].filter(free.contains).map { ($0, $0.label) }),
                DropdownSection(title: "Other", items: [Action.neverSpam, .trash].filter(free.contains).map { ($0, $0.label) })]
            .filter { !$0.items.isEmpty }
    }

    private func addAction(_ a: Action) {
        switch a {
        case .markRead: set { $0.then.markRead = true }
        case .star: set { $0.then.star = true }
        case .important: set { $0.then.important = true }
        case .notImportant: set { $0.then.important = false }
        case .neverSpam: set { $0.then.neverSpam = true }
        case .forward: forwarding = true
        case .trash: set { $0.then.trash = true; $0.then.folder = nil }; newFolder = false
        }
    }
    private func removeAction(_ a: Action) {
        switch a {
        case .markRead: set { $0.then.markRead = false }
        case .star: set { $0.then.star = false }
        case .important, .notImportant: set { $0.then.important = nil }
        case .neverSpam: set { $0.then.neverSpam = false }
        case .forward: forwarding = false; set { $0.then.forward = nil }
        case .trash: set { $0.then.trash = false }
        }
    }

    // MARK: the page

    var body: some View {
        Page {
            BackLink(title: "rules", action: back)

            step(1, "Name your rule", done: !rule.name.trimmingCharacters(in: .whitespaces).isEmpty) {
                BoxedField(prompt: "Optional. Without one, it goes by “\(rule.displayName)”",
                           text: Binding(get: { rule.name }, set: { v in set { $0.name = v } }))
                if model.accounts.count > 1 || rule.account != nil {
                    HStack(spacing: 10) {
                        Text("For mail to").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                        Dropdown(selection: rule.account ?? "", sections: [accountMenu], width: 260) { v in
                            set { $0.account = v.isEmpty ? nil : v }
                        }
                    }
                }
            }

            step(2, "When an email…", done: rule.isComplete) {
                ForEach(Array(shown.enumerated()), id: \.element) { n, c in conditionRow(c, first: n == 0) }
                if shown.isEmpty {
                    Dropdown(selection: Condition?.none, placeholder: "Select a condition", sections: Condition.menu(unused), width: 280) { add($0) }
                } else if !unused.isEmpty {
                    SmallLinkButton(title: "+ Add another condition") { FloatingMenu.shared.choose(Condition.menu(unused)) { add($0) } }
                        .padding(.leading, Self.join + 10)
                }
                if !rule.isComplete && !shown.isEmpty {
                    Label("Fill in a condition so the rule knows which mail it's for.", systemImage: "exclamationmark.circle")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.warn)
                }
            }

            step(3, "Then…", done: true) {
                if !rule.then.trash {
                    inboxRow
                    destinationRow
                }
                ForEach(actions, id: \.self) { a in actionRow(a) }
                if !actionMenu.isEmpty {
                    SmallLinkButton(title: "+ Add an action") { FloatingMenu.shared.choose(actionMenu) { addAction($0) } }
                        .padding(.leading, Self.join + 10)
                }
            }

            if rule.isComplete {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("IN SHORT").font(Theme.mono(10, .medium)).tracking(1.2).foregroundStyle(Theme.faint)
                    Text(rule.summary).font(.system(size: 12.5)).foregroundStyle(Theme.ink)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.panel))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border, lineWidth: 1))
            }

            HStack(spacing: 8) {
                Button("Delete rule") {
                    back()
                    let i = index
                    model.prefs.update { c in if c.rules.indices.contains(i) { c.rules.remove(at: i) } }
                }
                .buttonStyle(QuietButtonStyle(danger: true))
                Spacer()
                Button("Run on mail I already have…") { run() }.buttonStyle(QuietButtonStyle()).disabled(!rule.isComplete)
                if rule.enabled {
                    Button("Done") { back() }.buttonStyle(QuietButtonStyle(prominent: true))
                } else {
                    Button("Save, off for now") { back() }.buttonStyle(QuietButtonStyle())
                        .help("Keep it here without putting it in Gmail")
                        .disabled(!rule.isComplete)
                    Button("Save and turn on") { set { $0.enabled = true }; back() }
                        .buttonStyle(QuietButtonStyle(prominent: true)).disabled(!rule.isComplete)
                }
            }
            .padding(.top, 4)
        }
        .onAppear {
            forwarding = rule.then.forward.filled != nil
            // A new rule starts with the two conditions most rules use. One left empty doesn't count.
            if !rule.enabled, Condition.allCases.filter(isSet).allSatisfy({ $0 == .from }) { pending = [.from, .subject] }
        }
    }

    private var accountMenu: DropdownSection<String> {
        var items: [(value: String, label: String)] = [("", "Every account")] + model.accounts.map { ($0.id, $0.email) }
        if let a = rule.account, !model.accounts.contains(where: { $0.id == a }) { items.append((a, a)) }
        return DropdownSection(items: items)
    }

    static let join: CGFloat = 30
    static let label: CGFloat = 210

    /// As wide as its longest choice, or the rest of the row when that's less (a long folder, a narrow window).
    private func fittingDropdown<V: Hashable>(_ value: V, _ sections: [DropdownSection<V>], _ pick: @escaping (V) -> Void) -> some View {
        ViewThatFits(in: .horizontal) {
            Dropdown(selection: value, sections: sections, onSelect: pick)
            Dropdown(selection: value, sections: sections, fills: true, onSelect: pick)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step<C: View>(_ n: Int, _ title: String, done: Bool, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 16) {
            StepMarker(number: n, done: done)
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text)
                    .frame(height: 28)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func joinWord(_ show: Bool) -> some View {
        Text(show ? "and" : "").font(.system(size: 12)).foregroundStyle(Theme.faint)
            .frame(width: Self.join, alignment: .leading)
    }

    private func conditionRow(_ c: Condition, first: Bool) -> some View {
        HStack(spacing: 10) {
            joinWord(!first)
            Dropdown(selection: c, sections: Condition.menu([c] + unused), width: Self.label) { change(c, to: $0) }
            if let kp = c.keyPath {
                TextField("", text: text(kp), prompt: Text(c.example).foregroundStyle(Theme.faint))
                    .focused($focus, equals: c)
                    .modifier(FieldBox(focused: focus == c))
            } else {
                Spacer()
            }
            RemoveButton(help: "Remove this condition") { remove(c) }
        }
    }

    private func actionRow(_ a: Action) -> some View {
        HStack(spacing: 10) {
            joinWord(true)
            Text(a.label).font(.system(size: 13)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 10).frame(width: Self.label, height: 30, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7).fill(Theme.panel))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.border, lineWidth: 1))
            if a == .forward {
                BoxedField(prompt: "someone@example.com (verify it in Gmail's settings first)", text: text(\.then.forward))
            } else {
                Spacer()
            }
            RemoveButton(help: "Remove this action") { removeAction(a) }
        }
    }

    /// "Inbox [Take it out of the inbox ▾]": filed away, or left where it is.
    private var inboxRow: some View {
        HStack(spacing: 10) {
            joinWord(false)
            chip("Inbox")
            fittingDropdown(rule.then.keepInInbox, [DropdownSection(items: [
                (false, "Take it out of the inbox"), (true, "Keep it in the inbox"),
            ])]) { v in set { $0.then.keepInInbox = v } }
        }
    }

    private func chip(_ label: String) -> some View {
        Text(label).font(.system(size: 13)).foregroundStyle(Theme.ink)
            .padding(.horizontal, 10).frame(width: Self.label, height: 30, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.border, lineWidth: 1))
    }

    /// "Move to [Archive ▾]" (or, kept in the inbox, "Add label [No folder ▾]"): a folder you have, or a new one (made in Gmail).
    private var destinationRow: some View {
        let newTag = "\u{0}new"
        let current = rule.then.folder.filled
        let options = folders + (current.map { folders.contains($0) || newFolder ? [] : [$0] } ?? [])
        return HStack(spacing: 10) {
            joinWord(true)
            chip(rule.then.keepInInbox ? "Put in folder" : "Move to")
            if newFolder {
                BoxedField(prompt: "New folder's name, e.g. Receipts/Food", text: text(\.then.folder))
                Button("Cancel") { newFolder = false; set { $0.then.folder = nil } }.buttonStyle(QuietButtonStyle())
                Color.clear.frame(width: 22, height: 1)
            } else {
                fittingDropdown(current ?? "", [
                    DropdownSection(items: [("", rule.then.keepInInbox ? "No folder" : "Archive")]),
                    DropdownSection(title: options.isEmpty ? nil : "Folders", items: options.map { ($0, $0) }),
                    DropdownSection(items: [(newTag, "New folder…")]),
                ].filter { !$0.items.isEmpty }) { v in
                    if v == newTag { newFolder = true; set { $0.then.folder = nil } }
                    else { set { $0.then.folder = v.isEmpty ? nil : v } }
                }
            }
        }
    }
}

struct RemoveButton: View {
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(hover ? Theme.text : Theme.faint)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Theme.panel2 : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).onHover { hover = $0 }
    }
}

private extension Optional where Wrapped == String {
    /// The string trimmed, or nil when there's nothing in it.
    var filled: String? {
        guard let s = self?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}
