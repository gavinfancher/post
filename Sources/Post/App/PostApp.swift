import AppKit
import PostKit
import SwiftUI

/// One binary, two faces: `post config …` and `post cache …` run as a command-line tool and exit;
/// anything else starts the app.
@main
enum Main {
    static func main() {
        if let code = CLI.run(Array(CommandLine.arguments.dropFirst())) { exit(code) }
        PostApp.main()
    }
}

struct PostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("post", id: "main") {
            RootView()
                .environment(model)
        }
        .defaultSize(width: 1320, height: 820)
        .defaultLaunchBehavior(.presented)
        .windowStyle(.hiddenTitleBar) // post draws its own strip; see WindowChrome.swift
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { PostCommands(model: model) }

        // A new id when the default size changes: macOS keeps the last size per id, over the default.
        WindowGroup("New Message", id: "compose-large", for: UUID.self) { $id in
            ComposeWindow(id: id)
                .environment(model)
        }
        .defaultSize(width: 920, height: 760)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commandsRemoved()

        Window("Settings", id: "settings") {
            SettingsWindow()
                .environment(model)
        }
        .defaultSize(width: 1000, height: 720)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commandsRemoved()

        MenuBarExtra(isInserted: Binding(get: { model.prefs.menuBarExtra }, set: { model.prefs.menuBarExtra = $0 })) {
            MenuBarView().environment(model)
        } label: {
            Image(systemName: model.badgeCount > 0 ? "envelope.badge" : "envelope")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Running from `swift run` there's no bundle to make post a regular app; ask for one.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        MainActor.assumeIsolated {
            BlockRules.shared.prepare()
            KeyMonitor.shared.install()
            AppearanceController.shared.install()
            if let dir = Snapshot.dir { Task { await Snapshot.run(to: dir) } }
        }
    }

    private var quitAnyway = false

    /// Quitting mustn't lose mail: what's being sent goes out first, and open drafts are saved. If that
    /// doesn't work (offline, say), post stays open and asks.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            AppModel.shared.prefs.saveNow()
            guard !quitAnyway, AppModel.shared.hasUnfinishedMail else { return .terminateNow }
            var done: Bool?
            Task { @MainActor in done = await AppModel.shared.finishMail() }
            Task { @MainActor in
                let deadline = Date().addingTimeInterval(20)
                while done == nil, Date() < deadline { try? await Task.sleep(nanoseconds: 50_000_000) }
                let ok = done == true
                sender.reply(toApplicationShouldTerminate: ok)
                if !ok { self.askToQuit() }
            }
            return .terminateLater
        }
    }

    @MainActor
    private func askToQuit() {
        let window = NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }
            ?? NSApp.windows.first { $0.isVisible && $0.canBecomeKey }
        PostDialog.shared.show(.init(title: "Quit without saving?",
                                     message: "Gmail didn't confirm an email you're writing or sending. If you quit now, its latest changes may be lost.",
                                     confirm: "Quit anyway", destructive: true) { _ in
            self.quitAnyway = true
            NSApp.terminate(nil)
        }, over: window)
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppearanceController.shared.saveIcon()
            AppModel.shared.cleanUp()
        }
    }

    /// Closing the window keeps post running, like Mail: mail stays loaded and keeps syncing (badge,
    /// notifications), and clicking the Dock icon brings the window straight back. ⌘Q quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Dock icon clicked with no window open: show the main window again.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if hasVisibleWindows { return true }
        if let w = sender.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            w.makeKeyAndOrderFront(nil)
            return false
        }
        return true // SwiftUI opens a new main window
    }
}

struct PostCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { model.openSettings() }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Message") { model.compose() }.keyboardShortcut("n")
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") {
                // In a text field, ⌘Z is text undo only, even with nothing left to undo: it must never
                // un-archive mail while you're typing.
                if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                    if tv.undoManager?.canUndo == true { tv.undoManager?.undo() }
                } else {
                    model.undoLast()
                }
            }
            .keyboardShortcut("z")
            Button("Redo") {
                NSApp.keyWindow?.firstResponder?.undoManager?.redo()
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(after: .textEditing) {
            Button("Search Mail") { model.focusSearch += 1 }.keyboardShortcut("f", modifiers: [.command, .option])
        }
        CommandMenu("Mailbox") {
            Button("Check for New Mail") { Task { await model.checkForMail(manual: true) } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Clear Cache") { Task { await model.clearCache() } }
            Divider()
            ForEach(Array(SystemBox.allCases.enumerated()), id: \.element) { i, b in
                if i < 9 {
                    Button(b.title) { model.select(.system(b, model.mailbox.accountId)) }
                        .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
                } else {
                    Button(b.title) { model.select(.system(b, model.mailbox.accountId)) }
                }
            }
            Divider()
            Button("Select All Conversations") { model.selectAll() }.keyboardShortcut("a", modifiers: [.command, .option])
        }
        CommandMenu("Message") {
            Button("Reply") { model.replyToLatest(.reply) }.keyboardShortcut("r")
            Button("Reply All") { model.replyToLatest(.replyAll) }.keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Forward") { model.replyToLatest(.forward) }.keyboardShortcut("f", modifiers: [.command, .shift])
            Divider()
            Button("Archive") { model.perform(.archive) }.keyboardShortcut("a", modifiers: [.command, .control])
            Button("Move to Trash") { model.perform(.trash) }.keyboardShortcut(.delete, modifiers: .command)
            Button("Mark as Spam") { model.perform(.spam) }.keyboardShortcut("j", modifiers: [.command, .shift])
            Divider()
            Button("Mark as Read / Unread") { model.toggleRead() }.keyboardShortcut("u", modifiers: [.command, .shift])
            Button("Star / Unstar") { model.toggleStar() }.keyboardShortcut("l", modifiers: [.command, .shift])
            Divider()
            Button("Load Remote Images") {
                if let d = model.detail { for m in d.messages { model.allowedRemote.insert(m.id) } }
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            Button("Show Original") {
                if let m = model.detail?.messages.last { Task { await model.showOriginal(m) } }
            }
            .keyboardShortcut("u", modifiers: [.command, .option])
        }
    }
}
