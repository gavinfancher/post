import AppKit
import SwiftUI
import PostKit

/// `POST_SNAPSHOT=<dir> post --demo`: renders the main window to PNGs in a few states, then quits.
/// For checking the UI from a script (no screen-recording permission needed: the app draws itself).
@MainActor
enum Snapshot {
    static var dir: URL? {
        // An env var, not an argument: AppKit treats a bare path argument as a file to open at launch,
        // and then SwiftUI doesn't open the main window.
        ProcessInfo.processInfo.environment["POST_SNAPSHOT"].map { URL(fileURLWithPath: $0) }
    }

    static func run(to dir: URL) async {
        let model = AppModel.shared
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        await wait(3)
        // POST_SNAPSHOT_SETTINGS=1: just every Settings page, dark then light, and the inbox in light.
        if ProcessInfo.processInfo.environment["POST_SNAPSHOT_SETTINGS"] != nil {
            for mode in [Config.Mode.dark, .light] {
                model.prefs.update { $0.appearance.mode = mode }
                for page in SettingsView.pages.map(\.id) {
                    UserDefaults.standard.set(page, forKey: "settingsTab")
                    model.openSettings()
                    await wait(1.2)
                    capture(dir.appendingPathComponent("s-\(mode.rawValue)-\(page).png"), window: settingsWindow)
                }
                settingsWindow?.close()
                await wait(0.8)
                capture(dir.appendingPathComponent("s-\(mode.rawValue)-main.png"))
            }
            NSApp.terminate(nil)
            return
        }
        // POST_SNAPSHOT_CHROME=1: just the traffic lights, measured and drawn in each window state.
        if ProcessInfo.processInfo.environment["POST_SNAPSHOT_CHROME"] != nil {
            await chrome(to: dir, wait: wait)
            NSApp.terminate(nil)
            return
        }
        capture(dir.appendingPathComponent("1-inbox.png"))
        model.unreadOnly = true
        await wait(1.5)
        capture(dir.appendingPathComponent("12-unread-only.png"))
        model.unreadOnly = false
        await wait(1)
        for (name, thread) in [("2-newsletter", "tp2"), ("3-phishing", "tp5"), ("4-thread", "tp3"), ("5-receipt", "tp4")] {
            // With one email per row, the demo conversation "tpN" shows as its emails "pNa", "pNb"…: take the newest.
            let id = model.prefs.conversations ? thread
                : model.threads.first(where: { $0.key.threadId.hasPrefix("p" + thread.dropFirst(2)) })?.key.threadId ?? thread
            let key = ThreadKey(accountId: "alex@example.com", threadId: id)
            model.selection = [key]
            model.open(key)
            await wait(2.5)
            capture(dir.appendingPathComponent("\(name).png"))
        }
        // post's own right-click menu, main page and folder page, captured from its panel.
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            let key = ThreadKey(accountId: "alex@example.com", threadId: "tp3")
            let at = NSPoint(x: w.frame.minX + 500, y: w.frame.maxY - 300)
            FloatingMenu.shared.show(at: at) { ThreadMenuView(keys: [key]) }
            await wait(0.6)
            if let p = NSApp.windows.first(where: { $0.level == .popUpMenu }) { capture(dir.appendingPathComponent("7-menu.png"), window: p) }
            FloatingMenu.shared.show(at: at) { ThreadMenuView(keys: [key], startMoving: true) }
            await wait(0.6)
            if let p = NSApp.windows.first(where: { $0.level == .popUpMenu && $0.isVisible }) { capture(dir.appendingPathComponent("8-move.png"), window: p) }
            FloatingMenu.shared.close()
            // post's own dialog: renaming a nested folder shows just its name.
            PostDialog.shared.show(.init(title: "Rename folder",
                                         field: .init(text: "ghaction", placeholder: "Folder name", context: "Inside homelab"),
                                         confirm: "Rename", onConfirm: { _ in }), over: w)
            await wait(0.6)
            if let c = NSApp.windows.first(where: { $0 is NSPanel && $0.isVisible && $0.level == .normal && $0 !== w }) {
                capture(dir.appendingPathComponent("11-dialog.png"), window: c)
            }
            PostDialog.shared.close(cancelled: true)
        }
        // Settings › Sidebar, drawn into a window of our own, tall enough to show the whole page.
        UserDefaults.standard.set("sidebar", forKey: "settingsTab")
        let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 1500), styleMask: [.titled], backing: .buffered, defer: false)
        settings.contentView = NSHostingView(rootView: SettingsView().environment(model).environment(WindowState()).frame(width: 1000, height: 1500))
        settings.orderFront(nil)
        await wait(1)
        capture(dir.appendingPathComponent("9-settings-sidebar.png"), window: settings)
        settings.orderOut(nil)
        // Settings › Rules, in its real window: the list, then a rule open in the editor.
        UserDefaults.standard.set("rules", forKey: "settingsTab")
        model.openSettings()
        await wait(1.5)
        capture(dir.appendingPathComponent("10-settings-rules.png"), window: settingsWindow)
        if !model.prefs.config.rules.isEmpty {
            model.editRule = 0
            await wait(1.5)
            capture(dir.appendingPathComponent("13-settings-rule-editor.png"), window: settingsWindow)
        }
        settingsWindow?.close()
        await wait(0.5)
        model.compose(to: "", subject: "", body: "")
        await wait(2)
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("compose") == true }) {
            capture(dir.appendingPathComponent("6-compose.png"), window: w)
        }
        NSApp.terminate(nil)
    }

    private static var settingsWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("settings") == true }
    }

    /// Prints where macOS put the window buttons (points, from the window's top-left) as the window changes.
    private static func chrome(to dir: URL, wait: (Double) async -> Void) async {
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) else { return }
        func report(_ name: String, _ w: NSWindow) {
            print("\(name): window \(Int(w.frame.width))x\(Int(w.frame.height)) key=\(w.isKeyWindow) fullScreen=\(w.styleMask.contains(.fullScreen)) scale=\(w.backingScaleFactor)")
            for (n, type) in [("close", NSWindow.ButtonType.closeButton), ("minimize", .miniaturizeButton), ("zoom", .zoomButton)] {
                guard let b = w.standardWindowButton(type) else { print("  \(n): none"); continue }
                let f = b.convert(b.bounds, to: nil)
                print("  \(n): size \(f.width)x\(f.height) center x=\(f.midX) y=\(w.frame.height - f.midY)")
            }
            capture(dir.appendingPathComponent("chrome-\(name).png"), window: w)
        }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        await wait(0.8)
        report("active", w)
        w.setContentSize(NSSize(width: 1000, height: 640))
        await wait(0.8)
        report("resized", w)
        w.toggleFullScreen(nil)
        await wait(3)
        report("fullscreen", w)
        w.toggleFullScreen(nil)
        await wait(3)
        report("after-fullscreen", w)
        AppModel.shared.openSettings()
        await wait(1.5)
        report("inactive", w)
        if let s = settingsWindow { report("settings", s) }
        fflush(stdout)
    }

    static func capture(_ url: URL, window: NSWindow? = nil) {
        guard let w = window ?? NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
              let view = w.contentView?.superview ?? w.contentView, view.bounds.width > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
