import AppKit
import Foundation
import PostKit
import UniformTypeIdentifiers
@preconcurrency import UserNotifications

/// Dates, sizes and file types, written the way the rest of the apps write them.
enum Format {
    // Formatters are expensive to make; these are made once. All use is on the main thread.
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(format)
        return f
    }
    private static let month = formatter("MMMM")
    private static let monthYear = formatter("MMMM yyyy")
    private static let time: DateFormatter = { let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none; return f }()
    private static let weekday = formatter("EEE")
    private static let monthDay = formatter("MMM d")
    private static let monthDayYear = formatter("MMM d, yyyy")
    private static let longFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE, MMM d, yyyy 'at' h:mm a"; return f }()
    private static let relativeFormat: RelativeDateTimeFormatter = { let f = RelativeDateTimeFormatter(); f.unitsStyle = .full; return f }()

    static func group(_ d: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        if let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day, days < 7, days > 0 {
            return "This week"
        }
        return (cal.isDate(d, equalTo: now, toGranularity: .year) ? month : monthYear).string(from: d)
    }

    /// "9:41 AM" today, "Tue" this week, "Dec 3" this year, "Dec 3, 2025" before.
    static func short(_ d: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return time.string(from: d) }
        if let days = cal.dateComponents([.day], from: d, to: now).day, days < 6 { return weekday.string(from: d) }
        if cal.isDate(d, equalTo: now, toGranularity: .year) { return monthDay.string(from: d) }
        return monthDayYear.string(from: d)
    }

    static func long(_ d: Date) -> String { longFormat.string(from: d) }

    static func relative(_ d: Date) -> String { relativeFormat.localizedString(for: d, relativeTo: Date()) }

    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    static func mimeType(for url: URL) -> String {
        UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    static func symbol(forMime mime: String, name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        if mime.hasPrefix("image/") { return "photo" }
        if mime == "application/pdf" || ext == "pdf" { return "doc.richtext" }
        if mime.hasPrefix("text/") || ["md", "txt", "csv", "log"].contains(ext) { return "doc.plaintext" }
        if ["zip", "gz", "tar", "7z", "rar"].contains(ext) { return "doc.zipper" }
        if mime.hasPrefix("audio/") { return "waveform" }
        if mime.hasPrefix("video/") { return "film" }
        if ["ics"].contains(ext) || mime == "text/calendar" { return "calendar" }
        return "doc"
    }
}

/// New-mail notifications. Only works when post runs as an app bundle (`make app`), not from `swift run`.
@MainActor
enum Notifier {
    static var available: Bool { Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil }
    private static let delegate = NotificationDelegate()

    static func requestPermission(enabled: Bool) {
        guard available, enabled else { return }
        let c = UNUserNotificationCenter.current()
        c.delegate = delegate
        c.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static func post(key: ThreadKey, from: MailAddress, subject: String, snippet: String, account: String?,
                     detail: Config.NotificationDetail) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        switch detail {
        case .full:
            content.title = from.displayName
            content.subtitle = subject
            content.body = snippet
        case .senderOnly:
            content.title = from.displayName
            content.body = "New message"
        case .none:
            content.title = "New mail"
        }
        if let account, detail != .none { content.subtitle = detail == .full ? "\(subject) · \(account)" : account }
        content.sound = .default
        content.userInfo = ["account": key.accountId, "thread": key.threadId]
        content.threadIdentifier = key.description
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let a = info["account"] as? String, let t = info["thread"] as? String {
            Task { @MainActor in AppModel.shared.openFromNotification(ThreadKey(accountId: a, threadId: t)) }
        }
        done()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }
}

/// Gmail-style single-key shortcuts in the main window (j/k, e, #, s, r, a, f, c, /, and g-then-letter to
/// jump). They never fire while you're typing in a text field.
@MainActor
final class KeyMonitor {
    static let shared = KeyMonitor()
    private var monitor: Any?
    private var pendingG: Date?

    private var scrollMonitor: Any?

    func install() {
        // No elastic overscroll anywhere: as a scroll starts, turn it off on every scroll view under
        // the pointer. That covers SwiftUI's lazily made ones (lists, settings, the compose editor) too.
        if scrollMonitor == nil {
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
                guard e.phase == .began || e.phase == .mayBegin || (e.phase == [] && e.momentumPhase == []),
                      let root = e.window?.contentView?.superview ?? e.window?.contentView else { return e }
                var v = root.hitTest(root.convert(e.locationInWindow, from: nil))
                while let view = v {
                    if let s = view as? NSScrollView, s.verticalScrollElasticity != .none {
                        s.verticalScrollElasticity = .none
                        s.horizontalScrollElasticity = .none
                    }
                    v = view.superview
                }
                return e
            }
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            return self.handle(e) ? nil : e
        }
    }

    private func handle(_ e: NSEvent) -> Bool {
        let model = AppModel.shared
        // ⌘⌫ while typing, in any window, deletes back to the start of the line, as everywhere on macOS.
        // The menu's Move to Trash has the same shortcut and would otherwise get it first.
        if e.keyCode == 51, e.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           let text = NSApp.keyWindow?.firstResponder as? NSTextView, text.isEditable {
            text.doCommand(by: #selector(NSResponder.deleteToBeginningOfLine(_:)))
            return true
        }
        // Esc closes the Settings window. The mail's shortcuts below only work in the main one.
        if let w = NSApp.keyWindow, w.identifier?.rawValue.hasPrefix("settings") == true {
            guard e.keyCode == 53, !FloatingMenu.shared.isOpen, !PostDialog.shared.isOpen else { return false }
            w.performClose(nil)
            return true
        }
        guard model.prefs.singleKeyShortcuts, model.hasAccounts else { return false }
        guard let w = NSApp.keyWindow, w.identifier?.rawValue.hasPrefix("main") == true, w.attachedSheet == nil else { return false }
        if w.firstResponder is NSText || w.firstResponder is NSTextView { return false }
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty else { return false }
        let shift = e.modifierFlags.contains(.shift)

        // Arrow keys move through the list.
        switch e.keyCode {
        case 125: model.moveSelection(1, extend: shift); return true    // down
        case 126: model.moveSelection(-1, extend: shift); return true   // up
        case 51, 117: model.perform(.trash); return true                 // delete
        case 53: // esc
            if model.activeSearch != nil { model.clearSearch(); return true }
            return false
        default: break
        }

        guard let ch = e.charactersIgnoringModifiers else { return false }
        if let g = pendingG, Date().timeIntervalSince(g) < 1.2 {
            pendingG = nil
            let box: SystemBox? = ["i": .inbox, "s": .starred, "t": .sent, "d": .drafts, "a": .all, "e": .archive, "u": .unread, "!": .spam, "#": .trash][ch.lowercased()]
            if let box { model.select(.system(box, model.mailbox.accountId)); return true }
        }
        switch ch {
        case "j": model.moveSelection(1)
        case "k": model.moveSelection(-1)
        case "J": model.moveSelection(1, extend: true)
        case "K": model.moveSelection(-1, extend: true)
        case "e", "y": model.perform(model.mailbox.systemBox == .spam ? .notSpam : .archive)
        case "#": model.perform(.trash)
        case "!": model.perform(.spam)
        case "s": model.toggleStar()
        case "I": model.perform(.markRead)
        case "U": model.perform(.markUnread)
        case "u": model.toggleRead()
        case "r": model.replyToLatest(.reply)
        case "a": model.replyToLatest(.replyAll)
        case "f": model.replyToLatest(.forward)
        case "c": model.compose()
        case "/": model.focusSearch += 1
        case "g": pendingG = Date()
        case "z": model.undoLast()
        case ";": model.expandAll()
        case "v":
            let keys = model.targetKeys
            guard !keys.isEmpty else { return true }
            // Under the pointer when it's over the window, else near the top of the reading pane.
            let p = NSEvent.mouseLocation
            let at = w.frame.contains(p) ? p : NSPoint(x: w.frame.midX, y: w.frame.maxY - 60)
            FloatingMenu.shared.show(at: at) { ThreadMenuView(keys: keys, startMoving: true) }
        default: return false
        }
        return true
    }
}

