import Foundation

// The Gmail API's JSON, as documented at developers.google.com/gmail/api/reference/rest.
// Only the fields post uses are here.

public struct GmailHeader: Codable, Hashable, Sendable {
    public var name: String
    public var value: String
    public init(_ name: String, _ value: String) { self.name = name; self.value = value }
}

public struct GmailPartBody: Codable, Hashable, Sendable {
    public var attachmentId: String?
    public var size: Int?
    public var data: String?
    public init(attachmentId: String? = nil, size: Int? = nil, data: String? = nil) {
        self.attachmentId = attachmentId; self.size = size; self.data = data
    }
}

public struct GmailMessagePart: Codable, Hashable, Sendable {
    public var partId: String?
    public var mimeType: String?
    public var filename: String?
    public var headers: [GmailHeader]?
    public var body: GmailPartBody?
    public var parts: [GmailMessagePart]?
    public init(partId: String? = nil, mimeType: String? = nil, filename: String? = nil,
                headers: [GmailHeader]? = nil, body: GmailPartBody? = nil, parts: [GmailMessagePart]? = nil) {
        self.partId = partId; self.mimeType = mimeType; self.filename = filename
        self.headers = headers; self.body = body; self.parts = parts
    }

    /// The first header with this name (names are case-insensitive).
    public func header(_ name: String) -> String? {
        headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    public func headers(_ name: String) -> [String] {
        headers?.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map(\.value) ?? []
    }
}

public struct GmailMessage: Codable, Hashable, Sendable {
    public var id: String
    public var threadId: String
    public var labelIds: [String]?
    public var snippet: String?
    public var historyId: String?
    public var internalDate: String?
    public var payload: GmailMessagePart?
    public var sizeEstimate: Int?
    public var raw: String?
    /// In one-email-per-row mode `threadId` is the message's own id (so everything that works on a
    /// conversation works on the one email); Gmail's real conversation id is kept here, for replies.
    public var conversationId: String?
    public init(id: String, threadId: String, labelIds: [String]? = nil, snippet: String? = nil,
                historyId: String? = nil, internalDate: String? = nil, payload: GmailMessagePart? = nil,
                sizeEstimate: Int? = nil, raw: String? = nil) {
        self.id = id; self.threadId = threadId; self.labelIds = labelIds; self.snippet = snippet
        self.historyId = historyId; self.internalDate = internalDate; self.payload = payload
        self.sizeEstimate = sizeEstimate; self.raw = raw
    }
}

public struct GmailThread: Codable, Hashable, Sendable {
    public var id: String
    public var snippet: String?
    public var historyId: String?
    public var messages: [GmailMessage]?
    public init(id: String, snippet: String? = nil, historyId: String? = nil, messages: [GmailMessage]? = nil) {
        self.id = id; self.snippet = snippet; self.historyId = historyId; self.messages = messages
    }
}

public struct GmailThreadRef: Codable, Hashable, Sendable {
    public var id: String
    public var snippet: String?
    public var historyId: String?
    public init(id: String, snippet: String? = nil, historyId: String? = nil) {
        self.id = id; self.snippet = snippet; self.historyId = historyId
    }
}

/// How much of a thread to fetch. `minimal` is ids, labels and history ids only: the cheap way to
/// check a cached thread is still current.
public enum ThreadFormat: String, Sendable { case minimal, metadata, full }

public struct GmailMessageList: Codable, Sendable {
    public struct Ref: Codable, Sendable {
        public var id: String
        public var threadId: String?
        public init(id: String, threadId: String? = nil) { self.id = id; self.threadId = threadId }
    }
    public var messages: [Ref]?
    public var nextPageToken: String?
    public var resultSizeEstimate: Int?
    public init(messages: [Ref]?, nextPageToken: String?, resultSizeEstimate: Int? = nil) {
        self.messages = messages; self.nextPageToken = nextPageToken; self.resultSizeEstimate = resultSizeEstimate
    }
}

public struct GmailThreadList: Codable, Sendable {
    public var threads: [GmailThreadRef]?
    public var nextPageToken: String?
    public var resultSizeEstimate: Int?
    public init(threads: [GmailThreadRef]?, nextPageToken: String?, resultSizeEstimate: Int? = nil) {
        self.threads = threads; self.nextPageToken = nextPageToken; self.resultSizeEstimate = resultSizeEstimate
    }
}

public struct GmailProfile: Codable, Sendable {
    public var emailAddress: String
    public var messagesTotal: Int?
    public var threadsTotal: Int?
    public var historyId: String?
}

public struct GmailLabelColor: Codable, Hashable, Sendable {
    public var textColor: String?
    public var backgroundColor: String?
}

public struct GmailLabel: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var type: String?
    public var messageListVisibility: String?
    public var labelListVisibility: String?
    public var messagesTotal: Int?
    public var messagesUnread: Int?
    public var threadsTotal: Int?
    public var threadsUnread: Int?
    public var color: GmailLabelColor?

    public var isSystem: Bool { type == "system" }
    /// Labels the user made, minus the ones they hid from the label list.
    public var isUserVisible: Bool { !isSystem && labelListVisibility != "labelHide" }
}

struct GmailLabelList: Codable { var labels: [GmailLabel]? }

public struct GmailDraft: Codable, Hashable, Sendable {
    public var id: String
    public var message: GmailMessage?
}

struct GmailDraftList: Codable { var drafts: [GmailDraft]?; var nextPageToken: String? }

struct GmailHistoryList: Codable {
    var history: [GmailHistory]?
    var historyId: String?
    var nextPageToken: String?
}

struct GmailHistory: Codable {
    var id: String
    var messagesAdded: [GmailHistoryMessage]?
    var messagesDeleted: [GmailHistoryMessage]?
    var labelsAdded: [GmailHistoryLabels]?
    var labelsRemoved: [GmailHistoryLabels]?
}

struct GmailHistoryMessage: Codable { var message: GmailMessage }
struct GmailHistoryLabels: Codable { var message: GmailMessage; var labelIds: [String]? }

struct GmailAttachmentBody: Codable { var size: Int?; var data: String? }

/// What changed in an account since the last check.
public struct HistoryDelta: Sendable {
    public var historyId: String
    public var changed: Bool
    /// New unread messages that landed in the inbox (for notifications).
    public var newInboxMessageIds: [String]
    /// Labels whose counts may have moved: only these need fetching again.
    public var touchedLabels: Set<String>
    /// Threads that changed in any way.
    public var touchedThreads: Set<String>
    /// Messages that changed in any way (what one-email-per-row mode refreshes).
    public var touchedMessages: Set<String> = []
    /// Messages that are gone for good (deleted outside post): dropped from the cache.
    public var deletedMessages: [String]
    /// The history id was too old for Gmail to answer from: treat everything as changed.
    public var reset: Bool

    public init(historyId: String, changed: Bool, newInboxMessageIds: [String] = [], touchedLabels: Set<String> = [],
                touchedThreads: Set<String> = [], deletedMessages: [String] = [], reset: Bool = false) {
        self.historyId = historyId; self.changed = changed; self.newInboxMessageIds = newInboxMessageIds
        self.touchedLabels = touchedLabels; self.touchedThreads = touchedThreads
        self.deletedMessages = deletedMessages; self.reset = reset
    }
}
