import Foundation
import Observation
import PostKit

/// One message being written, in its own window.
@MainActor @Observable
final class ComposeModel: Identifiable {
    enum Status: Equatable {
        case idle, saving, saved(Date), failed(String)
    }

    let id = UUID()
    weak var app: AppModel?
    var accountId: String
    var to = ""
    var cc = ""
    var bcc = ""
    var subject = ""
    var body = ""
    var showCcBcc = false
    var attachments: [OutgoingAttachment] = []
    var loadingAttachments = 0
    var threadId: String?
    var inReplyTo: String?
    var references: String?
    var draftId: String?
    var status: Status = .idle
    var focusBody = false

    var edited = false
    var sending = false
    var sent = false
    var discarded = false
    /// The window closes itself when this turns true.
    var closed = false

    private var saveTask: Task<Void, Never>?

    init(app: AppModel, accountId: String) {
        self.app = app
        self.accountId = accountId
    }

    var isEmpty: Bool {
        to.nilIfBlank == nil && cc.nilIfBlank == nil && bcc.nilIfBlank == nil && subject.nilIfBlank == nil
            && attachments.isEmpty && (body.nilIfBlank == nil || body.trimmingCharacters(in: .whitespacesAndNewlines) == app?.signatureBlock(accountId).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var totalSize: Int { attachments.reduce(0) { $0 + $1.data.count } }

    var windowTitle: String { subject.nilIfBlank ?? "New Message" }

    /// Stops a pending autosave (on send and discard, so a draft isn't made after the message has gone).
    func cancelAutosave() {
        saveTask?.cancel()
        saveTask = nil
    }

    /// Called on every edit: saves a draft to Gmail a few seconds after typing stops.
    func changed() {
        guard !sending, !sent, !discarded else { return }
        edited = true
        if case .failed = status { status = .idle }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self, let app = self.app else { return }
            await app.saveDraft(self)
        }
    }

    func outgoing(from: MailAddress) -> OutgoingMessage {
        OutgoingMessage(
            from: from,
            to: MailAddress.parseList(to),
            cc: MailAddress.parseList(cc),
            bcc: MailAddress.parseList(bcc),
            subject: subject.trimmingCharacters(in: .whitespacesAndNewlines),
            body: body,
            inReplyTo: inReplyTo,
            references: references,
            attachments: attachments
        )
    }

    func attach(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            status = .failed("Couldn't read \(url.lastPathComponent).")
            return
        }
        if totalSize + data.count > 25 * 1024 * 1024 {
            status = .failed("Gmail limits attachments to 25 MB in all. \(url.lastPathComponent) would go over.")
            return
        }
        attachments.append(OutgoingAttachment(filename: url.lastPathComponent, mimeType: Format.mimeType(for: url), data: data))
        changed()
    }
}
