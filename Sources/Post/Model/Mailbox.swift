import Foundation
import PostKit

/// A place in the sidebar: a system box or a label, in one account or across all of them.
struct Mailbox: Hashable, Codable {
    enum Kind: Hashable, Codable {
        case system(SystemBox)
        case label(id: String, name: String)
    }

    /// nil = every account (the unified boxes).
    var accountId: String?
    var kind: Kind

    static func system(_ box: SystemBox, _ account: String? = nil) -> Mailbox { Mailbox(accountId: account, kind: .system(box)) }
    static let unifiedInbox = Mailbox.system(.inbox)

    var title: String {
        switch kind {
        case .system(let b): return b.title
        case .label(_, let name): return name.split(separator: "/").last.map(String.init) ?? name
        }
    }

    var symbol: String {
        switch kind {
        case .system(let b): return b.symbol
        case .label: return "folder"
        }
    }

    /// Gmail label ids to list by.
    var labelIds: [String] {
        switch kind {
        case .system(let b): return b.labelId.map { [$0] } ?? []
        case .label(let id, _): return [id]
        }
    }

    /// Extra query for boxes that are a search, not a label.
    var query: String? {
        if case .system(let b) = kind { return b.query }
        return nil
    }

    var systemBox: SystemBox? { if case .system(let b) = kind { return b }; return nil }

    /// Names this box's first page in the cache.
    var cacheKey: String {
        switch kind {
        case .system(let b): return "box:" + b.rawValue
        case .label(let id, _): return "label:" + id
        }
    }

    /// Would this thread still belong here after its labels changed?
    func contains(_ labels: Set<String>) -> Bool {
        switch kind {
        case .system(.all): return !labels.contains(Gmail.spam) && !labels.contains(Gmail.trash)
        // Unread anywhere but Spam and Trash: the same mail the Dock badge counts.
        case .system(.unread): return labels.contains(Gmail.unread) && !labels.contains(Gmail.spam) && !labels.contains(Gmail.trash)
        case .system(.archive): return !labels.contains(Gmail.inbox) && !labels.contains(Gmail.spam) && !labels.contains(Gmail.trash)
        case .system(let b): return b.labelId.map(labels.contains) ?? true
        case .label(let id, _): return labels.contains(id)
        }
    }
}

enum SystemBox: String, CaseIterable, Codable {
    case inbox, unread, starred, important, sent, drafts, archive, all, spam, trash

    var title: String {
        switch self {
        case .inbox: return "Inbox"
        case .unread: return "Unread"
        case .starred: return "Starred"
        case .important: return "Important"
        case .sent: return "Sent"
        case .drafts: return "Drafts"
        case .archive: return "Archive"
        case .all: return "All Mail"
        case .spam: return "Spam"
        case .trash: return "Trash"
        }
    }

    var symbol: String {
        switch self {
        case .inbox: return "tray"
        case .unread: return "envelope.badge"
        case .starred: return "star"
        case .important: return "bookmark"
        case .sent: return "paperplane"
        case .drafts: return "doc"
        case .archive: return "archivebox"
        case .all: return "tray.2"
        case .spam: return "xmark.octagon"
        case .trash: return "trash"
        }
    }

    var labelId: String? {
        switch self {
        case .inbox: return Gmail.inbox
        case .unread: return nil
        case .starred: return Gmail.starred
        case .important: return Gmail.important
        case .sent: return Gmail.sent
        case .drafts: return Gmail.draft
        case .archive, .all: return nil
        case .spam: return Gmail.spam
        case .trash: return Gmail.trash
        }
    }

    /// Boxes that are a search rather than a label. Archive is Gmail's All Mail less the inbox: everything
    /// you've archived or filed into a folder. Threads you only sent, drafts and chats stay out of it
    /// (a thread shows when any message in it matches, so a reply you got back still brings it in).
    var query: String? {
        switch self {
        case .unread: return MailSync.unreadQuery
        case .archive: return "-in:inbox -in:sent -in:drafts -in:chats"
        default: return nil
        }
    }

    /// The boxes shown for every account; the rest sit under "More".
    static let primary: [SystemBox] = [.inbox, .starred, .sent, .drafts, .archive]
    static let more: [SystemBox] = [.unread, .important, .all, .spam, .trash]
}

/// Colors an account can wear, so you can tell them apart in the unified inbox.
enum AccountColor: String, CaseIterable, Codable {
    case coral, sky, amber, green, violet, pink, teal

    var hex: UInt32 {
        switch self {
        case .coral: return 0xEF8A73
        case .sky: return 0x6CB6F2
        case .amber: return 0xF2B84B
        case .green: return 0x3FD79A
        case .violet: return 0xB294FF
        case .pink: return 0xF28BC0
        case .teal: return 0x4FD1C5
        }
    }
}

/// A signed-in Gmail account, as the UI sees it (stored in the config file's `accounts`).
struct AccountInfo: Hashable, Identifiable {
    var email: String
    var color: AccountColor
    var id: String { email.lowercased() }

    init(email: String, color: AccountColor) { self.email = email; self.color = color }
    init(_ a: Config.Account) { email = a.email; color = AccountColor(rawValue: a.color) ?? .coral }
}
