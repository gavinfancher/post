import AppKit
import PostKit
import SwiftUI

/// The Settings window (⌘,): the same strip and traffic lights as the main one. Esc or ⌘W closes it.
struct SettingsWindow: View {
    @State private var window = WindowState()

    var body: some View {
        SettingsView()
            .environment(window)
            .plainScrollEdges()
            .background(WindowConfigurator(state: window))
            .ignoresSafeArea(.container, edges: .top)
            // Narrow enough to tile to half of a MacBook screen (756 of 1512 points; less with tiling margins).
            .frame(minWidth: 740, minHeight: 480)
            .background(Theme.bg)
            // The main window shows every message; repeat it here while this is the window being used.
            .overlay(alignment: .bottom) { if window.isKey { ToastView() } }
    }
}

/// Settings: its pages listed down the left and the open one on the right. Every control here is
/// post's own (Controls.swift).
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    /// Which page is open; the sidebar's "Customize sidebar…" sets it to "sidebar".
    @AppStorage("settingsTab") private var tab = "accounts"

    static let pages: [(id: String, title: String, symbol: String)] = [
        ("accounts", "Accounts", "person.crop.circle"),
        ("appearance", "Appearance", "paintpalette"),
        ("sidebar", "Sidebar", "sidebar.left"),
        ("reading", "Reading", "envelope.open"),
        ("rules", "Rules", "line.3.horizontal.decrease.circle"),
        ("privacy", "Privacy", "hand.raised"),
        ("keys", "Shortcuts", "keyboard"),
        ("cache", "Storage", "internaldrive"),
    ]

    var body: some View {
        let page = Self.pages.first { $0.id == tab } ?? Self.pages[0]
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ChromeStrip(background: Theme.side, reserveLights: true) {
                    Text("Settings").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity) // centered between the window buttons and the edge, like the brand
                }
                .padding(.bottom, 8)
                ForEach(Self.pages, id: \.id) { p in
                    NavItem(title: p.title, symbol: p.symbol, selected: p.id == page.id) { tab = p.id }
                }
                .padding(.horizontal, 10)
                Spacer()
            }
            .frame(width: 200)
            .background(Theme.side)
            Rectangle().fill(Theme.border).frame(width: 1)

            VStack(spacing: 0) {
                ChromeStrip(background: Theme.bg) {
                    Text(page.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                        .padding(.leading, 10)
                }
                Group {
                    switch page.id {
                    case "sidebar": SidebarSettings()
                    case "rules": RulesSettings()
                    case "privacy": PrivacySettings()
                    case "reading": ReadingSettings()
                    case "keys": KeysSettings()
                    case "cache": CacheSettings()
                    case "appearance": AppearanceSettings()
                    default: AccountsSettings()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .background(Theme.bg)
        }
        .toggleStyle(PostSwitch())
        .preferredColorScheme(ThemeState.shared.scheme)
        .tint(Theme.accent)
    }
}

struct NavItem: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 18)
                    .foregroundStyle(selected ? Theme.accent : Theme.muted)
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.text : Theme.ink)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Theme.panel2 : hover ? Theme.panel : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// A settings page: scrolls, with a readable width.
struct Page<Content: View>: View {
    var intro: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let intro {
                    Text(intro).font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content()
            }
            .padding(24)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
    }
}

/// A switch in a card, with the config key it writes on hover.
struct SwitchRow: View {
    let label: String
    let key: String
    @Binding var isOn: Bool
    var disabled = false

    var body: some View {
        SettingRow(label: label) { Toggle("", isOn: $isOn).labelsHidden().disabled(disabled) }
            .opacity(disabled ? 0.5 : 1)
            .configKey(key)
    }
}

/// A dropdown in a card.
struct ChoiceRow<V: Hashable>: View {
    let label: String
    let key: String
    @Binding var value: V
    let options: [(value: V, label: String)]
    var disabled = false

    var body: some View {
        SettingRow(label: label) {
            Dropdown(selection: value, sections: [.init(items: options)], width: 250) { value = $0 }.disabled(disabled)
        }
        .opacity(disabled ? 0.5 : 1)
        .configKey(key)
    }
}

/// Small print under a card or row.
struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
    }
}

/// A titled group in the Sidebar settings, with the config keys it writes and an optional on/off switch.
struct Card<Content: View>: View {
    let title: String
    var key: String? = nil
    var note: String? = nil
    var toggle: Binding<Bool>? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                if let key { Text(key).font(Theme.mono(10)).foregroundStyle(Theme.faint).lineLimit(1).truncationMode(.tail) }
                Spacer()
                if let toggle { Toggle("", isOn: toggle).labelsHidden() }
            }
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            if let note {
                Text(note).font(.system(size: 11.5)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A plain row in a card: a label on the left, a control on the right.
struct SettingRow<Control: View>: View {
    let label: String
    var symbol: String? = nil
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: 9) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 16) }
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer()
            control()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }
}

/// A name you can type over in place; empty means the usual one, shown faintly.
struct NameField: View {
    @Environment(AppModel.self) private var model
    let key: String
    let fallback: String
    var mono = false
    var small = false

    var body: some View {
        TextField("", text: Binding(
            get: { model.prefs.config.sidebar.names[key] ?? "" },
            set: { v in model.prefs.update { $0.sidebar.names[key] = v.trimmingCharacters(in: .whitespaces).isEmpty ? nil : v } }),
            prompt: Text(fallback).foregroundStyle(Theme.ink))
            .textFieldStyle(.plain)
            .font(mono ? Theme.mono(small ? 10.5 : 12) : .system(size: small ? 11 : 13))
            .foregroundStyle(Theme.text)
            .help("Type to rename; empty for “\(fallback)”")
    }
}

/// Rows you reorder by dragging. `markers` are dividers: they move nothing themselves, but where a row
/// lands relative to them says which group it's in. Hands the new order (markers included) to `move`.
struct OrderEditor<Row: View>: View {
    let ids: [String]
    var markers: [String] = []
    var rowHeight: CGFloat = 36
    let move: ([String]) -> Void
    @ViewBuilder var row: (String) -> Row
    @State private var dragging: String?
    @State private var target: (id: String, after: Bool)?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                let marker = markers.contains(id)
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(marker ? .clear : Theme.faint)
                        .frame(width: 18, height: rowHeight)
                        .contentShape(Rectangle())
                        .help(marker ? "" : "Drag to move")
                    row(id)
                }
                .padding(.trailing, 12)
                .padding(.leading, 4)
                .frame(height: marker ? 28 : rowHeight)
                .overlay(alignment: .top) { if i > 0 && !marker { Rectangle().fill(Theme.border).frame(height: 1) } }
                .overlay(alignment: target?.after == true ? .bottom : .top) {
                    // Where it'll land: a line between rows, across the whole width.
                    if target?.id == id { InsertionLine().offset(y: target?.after == true ? 3.5 : -3.5) }
                }
                .contentShape(Rectangle())
                .onDrag {
                    guard !marker else { return NSItemProvider() }
                    dragging = id
                    return NSItemProvider(object: id as NSString)
                }
                .onDrop(of: [.text], delegate: Drop(id: id, height: marker ? 28 : rowHeight, dragging: $dragging, target: $target) { moving, after in
                    var next = ids
                    next.removeAll { $0 == moving }
                    let at = (next.firstIndex(of: id) ?? next.count) + (after ? 1 : 0)
                    next.insert(moving, at: min(at, next.count))
                    if next != ids { withAnimation(.easeOut(duration: 0.15)) { move(next) } }
                })
            }
        }
    }

    struct Drop: DropDelegate {
        let id: String
        let height: CGFloat
        @Binding var dragging: String?
        @Binding var target: (id: String, after: Bool)?
        let drop: (String, Bool) -> Void

        private func after(_ info: DropInfo) -> Bool { info.location.y > height / 2 }
        func validateDrop(info: DropInfo) -> Bool { dragging != nil }
        func dropEntered(info: DropInfo) { target = (id, after(info)) }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            if target?.id != id || target?.after != after(info) { target = (id, after(info)) }
            return DropProposal(operation: .move)
        }
        func dropExited(info: DropInfo) { if target?.id == id { target = nil } }
        func performDrop(info: DropInfo) -> Bool {
            defer { dragging = nil; target = nil }
            guard let d = dragging, d != id else { return false }
            drop(d, after(info))
            return true
        }
    }
}

extension View {
    /// Shows the setting's config-file key on hover, so the window and the file read as one.
    func configKey(_ key: String) -> some View { help(key) }
}
