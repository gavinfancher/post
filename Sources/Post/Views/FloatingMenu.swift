import AppKit
import PostKit
import SwiftUI

/// post's own pop-up menu, drawn by us instead of macOS, like a web app's: a borderless panel at the
/// pointer that closes on a click elsewhere, Esc, or when the app loses focus.
@MainActor
final class FloatingMenu {
    static let shared = FloatingMenu()

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true } // so the folder filter can take typing
    }

    private var panel: Panel?
    private var monitors: [Any] = []
    private var anchor = NSPoint.zero
    private var previousKey: NSWindow?

    var isOpen: Bool { panel != nil }

    /// Opens `content` with its top-left corner at `point` (screen coordinates), moved in to stay on screen.
    func show<V: View>(at point: NSPoint, @ViewBuilder content: () -> V) {
        close()
        anchor = point
        previousKey = NSApp.keyWindow
        let p = Panel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = true
        let root = content()
            .environment(AppModel.shared)
            .fixedSize()
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in self?.place(size) }
        let host = NSHostingView(rootView: root)
        p.contentView = host
        panel = p
        place(host.fittingSize)
        p.makeKeyAndOrderFront(nil)

        // A click anywhere else closes it (and still does what it was for); so do Esc and leaving the app.
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] e in
            if e.window !== self?.panel { self?.close() }
            return e
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53, e.window === self?.panel { self?.close(); return nil }
            return e
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        } as Any)
    }

    func close() {
        guard let p = panel else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel = nil
        p.orderOut(nil)
        previousKey?.makeKey()
        previousKey = nil
    }

    /// Keeps the top-left corner at the pointer as the content changes size, flipping up or left near a screen edge.
    private func place(_ size: CGSize) {
        guard let p = panel, size.width > 0, size.height > 0 else { return }
        let screen = (NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main)?.visibleFrame ?? .zero
        var x = anchor.x + 2
        var y = anchor.y - size.height - 2
        if x + size.width > screen.maxX { x = anchor.x - size.width - 2 }
        if y < screen.minY { y = min(anchor.y + 2, screen.maxY - size.height) }
        p.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height).integral, display: true)
    }
}

// MARK: right-click

extension View {
    /// Runs `action` with the pointer's screen position on a right-click or control-click, in place of macOS's menu.
    func onRightClick(_ action: @escaping (NSPoint) -> Void) -> some View {
        overlay(RightClickCatcher(action: action))
    }
}

private struct RightClickCatcher: NSViewRepresentable {
    let action: (NSPoint) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher(action: action) }
    func updateNSView(_ view: Catcher, context: Context) { view.action = action }

    final class Catcher: NSView {
        var action: (NSPoint) -> Void
        init(action: @escaping (NSPoint) -> Void) { self.action = action; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        /// Invisible to everything but a right-click (or control-click): ordinary clicks, hovers and
        /// scrolls go to the row underneath as if this view weren't there.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let e = NSApp.currentEvent else { return nil }
            let secondary = e.type == .rightMouseDown || (e.type == .leftMouseDown && e.modifierFlags.contains(.control))
            return secondary ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) { action(NSEvent.mouseLocation) }
        override func mouseDown(with event: NSEvent) { action(NSEvent.mouseLocation) }
        override func menu(for event: NSEvent) -> NSMenu? { nil }
    }
}

// MARK: the conversation menu

/// What right-clicking a conversation (or the folder button above the reading pane) shows.
struct ThreadMenuView: View {
    @Environment(AppModel.self) private var model
    let keys: [ThreadKey]
    @State private var moving: Bool

    init(keys: [ThreadKey], startMoving: Bool = false) {
        self.keys = keys
        _moving = State(initialValue: startMoving)
    }

    @State private var filter = ""
    @FocusState private var filterFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if moving { movePage } else { mainPage }
        }
        .padding(5)
        .frame(width: 252)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.elev))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.borderStrong, lineWidth: 1))
    }

    private var labels: [Set<String>] { keys.map(model.labelsOf) }
    private var account: String? {
        let ids = Set(keys.map(\.accountId))
        return ids.count == 1 ? ids.first : nil
    }

    @ViewBuilder
    private var mainPage: some View {
        let inInbox = labels.contains { $0.contains(Gmail.inbox) }
        let inSpam = labels.contains { $0.contains(Gmail.spam) }
        let inTrash = labels.contains { $0.contains(Gmail.trash) }
        let unread = labels.contains { $0.contains(Gmail.unread) }
        let starred = !labels.isEmpty && labels.allSatisfy { $0.contains(Gmail.starred) }

        if inInbox {
            MenuRow(symbol: "archivebox", title: "Archive", key: "E") { run(.archive) }
        } else if !inSpam && !inTrash {
            MenuRow(symbol: "tray.and.arrow.down", title: "Move to Inbox") { run(.moveToInbox) }
        }
        if inTrash {
            MenuRow(symbol: "arrow.uturn.backward", title: "Restore") { run(.restore) }
        } else {
            MenuRow(symbol: "trash", title: "Move to Trash", key: "#") { run(.trash) }
        }
        if inSpam {
            MenuRow(symbol: "checkmark.shield", title: "Not spam") { run(.notSpam) }
        } else {
            MenuRow(symbol: "xmark.octagon", title: "Mark as spam", key: "!") { run(.spam) }
        }
        MenuDivider()
        MenuRow(symbol: unread ? "envelope.open" : "envelope.badge", title: unread ? "Mark as read" : "Mark as unread", key: "U") {
            run(unread ? .markRead : .markUnread)
        }
        MenuRow(symbol: starred ? "star.slash" : "star", title: starred ? "Remove star" : "Star", key: "S") {
            run(starred ? .unstar : .star)
        }
        if let key = keys.first, keys.count == 1 {
            MenuDivider()
            MenuRow(symbol: "line.3.horizontal.decrease.circle", title: "Make a rule…") {
                FloatingMenu.shared.close()
                model.makeRule(from: key)
            }
        }
        if account != nil {
            MenuDivider()
            MenuRow(symbol: "folder", title: "Move to folder", key: "V", chevron: true, closes: false) {
                moving = true
                filterFocused = true
            }
        }
    }

    @ViewBuilder
    private var movePage: some View {
        MenuRow(symbol: "chevron.left", title: "Move to folder", closes: false) { moving = false; filter = "" }
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.faint)
            TextField("Find a folder", text: $filter)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($filterFocused)
                .onSubmit { if let first = matches.first { move(to: first.labelId) } }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel))
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .onAppear { filterFocused = true }
        MenuDivider()
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if filter.isEmpty {
                    MenuRow(symbol: "tray", title: "Inbox") { run(.moveToInbox) }
                }
                ForEach(matches) { m in
                    let here = !labels.isEmpty && labels.allSatisfy { $0.contains(m.labelId) }
                    MenuRow(symbol: "folder", title: m.title, indent: m.depth, checked: here) { move(to: m.labelId) }
                        .disabled(here)
                }
                if matches.isEmpty && !filter.isEmpty {
                    Text("No folder called “\(filter)”.")
                        .font(.system(size: 12)).foregroundStyle(Theme.faint)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                }
            }
        }
        .frame(maxHeight: 320)
        .fixedSize(horizontal: false, vertical: true)
    }

    private struct Match: Identifiable {
        let labelId: String
        let title: String
        let depth: Int
        var id: String { labelId }
    }

    /// Every folder as a tree; while filtering, the ones whose name matches, by name.
    private var matches: [Match] {
        guard let account else { return [] }
        let tree = FolderNode.tree(model.userLabels(account))
        let rows = FolderNode.visible(tree, closed: [])
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty {
            return rows.compactMap { r in r.node.labelId.map { Match(labelId: $0, title: r.node.name, depth: r.depth) } }
        }
        return rows.compactMap { r in
            guard let id = r.node.labelId, r.node.name.lowercased().contains(q) else { return nil }
            return Match(labelId: id, title: r.node.name, depth: 0)
        }
    }

    private func move(to labelId: String) { run(.moveToLabel(labelId)) }

    private func run(_ a: ThreadAction) {
        FloatingMenu.shared.close()
        let keys = keys
        Task { await model.apply(a, to: keys) }
    }
}

struct MenuRow: View {
    let symbol: String
    let title: String
    var key: String? = nil
    var indent: Int = 0
    var checked = false
    var chevron = false
    var closes = true
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(hover ? Theme.text : Theme.muted)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(enabled ? Theme.text : Theme.faint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if checked { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.accent) }
                if let key { Text(key).font(Theme.mono(10.5)).foregroundStyle(Theme.faint) }
                if chevron { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.faint) }
            }
            .padding(.leading, 8 + CGFloat(indent) * 14)
            .padding(.trailing, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(hover && enabled ? Theme.panel2 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct MenuDivider: View {
    var body: some View {
        Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 6)
    }
}
