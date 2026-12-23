import AppKit
import PostKit
import SwiftUI

/// The sidebar's layout: compact lists on the left, each row saying plainly whether it shows, and the
/// real sidebar on the right, redrawn as you change things.
///
/// Rows reorder by their handle. Names are typed over in place; empty means the usual name.
struct SidebarSettings: View {
    @Environment(AppModel.self) private var model
    private var prefs: Preferences { model.prefs }
    private var cfg: Config.Sidebar { prefs.config.sidebar }

    var body: some View {
        // In a narrow window (half a MacBook screen) the preview and the margins give way to the lists.
        GeometryReader { g in layout(narrow: g.size.width < 640) }
    }

    private func layout(narrow: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Drag a row by its handle to move it. Click a name to rename it. You can do the same in the sidebar itself, by dragging and right-clicking.")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    Card(title: "In each account") {
                        OrderEditor(ids: boxIds, rowHeight: 32, move: moveBoxes) { id in
                            let b = Config.Box(rawValue: id)!
                            let place = place(of: b)
                            HStack(spacing: 9) {
                                boxLabel(b).opacity(place == .hidden ? 0.45 : 1)
                                Spacer(minLength: 8)
                                MiniSegmented(options: [(Place.shown, "Show"), (.more, name("more", "More")), (.hidden, "Hide")],
                                              selection: Binding(get: { place }, set: { setPlace(b, $0) }))
                            }
                        }
                    }
                    .configKey("sidebar.boxes, sidebar.more")

                    if model.multipleAccounts || model.isDemo {
                        Card(title: "All accounts together", toggle: bind(\.showAllAccounts)) {
                            VStack(spacing: 0) {
                                OrderEditor(ids: cfg.allAccounts.map(\.rawValue), rowHeight: 32, move: moveUnified) { id in
                                    let b = Config.Box(rawValue: id)!
                                    HStack(spacing: 9) {
                                        boxLabel(b)
                                        Spacer(minLength: 8)
                                        RemoveButton(help: "Take it out") { prefs.update { $0.sidebar.allAccounts.removeAll { $0 == b } } }
                                    }
                                }
                                let rest = Config.Box.allCases.filter { !cfg.allAccounts.contains($0) }
                                if !rest.isEmpty {
                                    HStack {
                                        Dropdown(selection: Optional<Config.Box>.none, placeholder: "Add a box",
                                                 sections: [.init(items: rest.map { (Optional($0), SystemBox($0).title) })], width: 180) { b in
                                            if let b { prefs.update { $0.sidebar.allAccounts.append(b) } }
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
                                }
                            }
                            .disabled(!cfg.showAllAccounts)
                            .opacity(cfg.showAllAccounts ? 1 : 0.45)
                        }
                        .configKey("sidebar.showAllAccounts, sidebar.allAccounts")
                    }

                    Card(title: "Order") {
                        OrderEditor(ids: cfg.sections.map(\.rawValue), rowHeight: 32, move: { ids in
                            prefs.update { $0.sidebar.sections = ids.compactMap(Config.Section.init(rawValue:)) }
                        }) { id in
                            sectionRow(Config.Section(rawValue: id)!)
                        }
                        if model.accounts.count > 1 {
                            SubHeading("Accounts")
                            OrderEditor(ids: model.accounts.map(\.id), rowHeight: 32, move: { ids in
                                prefs.update { c in c.accounts.sort { (ids.firstIndex(of: $0.id) ?? 0) < (ids.firstIndex(of: $1.id) ?? 0) } }
                            }) { id in
                                let a = model.accounts.first { $0.id == id }
                                HStack(spacing: 9) {
                                    Circle().fill(a.map { Color(hex: $0.color.hex) } ?? Theme.faint).frame(width: 8, height: 8).frame(width: 16)
                                    NameField(key: id, fallback: id, mono: true)
                                }
                            }
                        }
                    }
                    .configKey("sidebar.sections, accounts, sidebar.names")

                    Card(title: "Favorites") {
                        if cfg.favorites.isEmpty {
                            Text("Nothing pinned. Right-click a box or folder in the sidebar and choose Add to Favorites.")
                                .font(.system(size: 12)).foregroundStyle(Theme.faint)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        } else {
                            OrderEditor(ids: cfg.favorites.indices.map(String.init), rowHeight: 32, move: moveFavorite) { id in
                                favoriteRow(Int(id)!)
                            }
                        }
                    }
                    .configKey("sidebar.favorites")

                    Card(title: "Folders", toggle: bind(\.showFolders)) {
                        VStack(spacing: 0) {
                            SettingRow(label: "Heading") { NameField(key: "folders", fallback: "Folders").frame(width: 180) }
                            SettingRow(label: cfg.folderOrder.isEmpty ? "Order: A to Z" : "Order: as you dragged them") {
                                Button("Sort A to Z") { prefs.update { $0.sidebar.folderOrder = [] } }
                                    .buttonStyle(QuietButtonStyle()).disabled(cfg.folderOrder.isEmpty)
                            }
                            ForEach(cfg.hiddenFolders, id: \.self) { path in
                                SettingRow(label: path, symbol: "eye.slash") {
                                    Button("Show") { prefs.update { $0.sidebar.hiddenFolders.removeAll { $0 == path } } }
                                        .buttonStyle(QuietButtonStyle())
                                }
                            }
                        }
                        .disabled(!cfg.showFolders)
                        .opacity(cfg.showFolders ? 1 : 0.45)
                    }
                    .configKey("sidebar.showFolders, sidebar.hiddenFolders, sidebar.folderOrder")

                    Card(title: "Look") {
                        SettingRow(label: "Spacing") {
                            MiniSegmented(options: [(Config.Density.compact, "Compact"), (.comfortable, "Comfortable"), (.spacious, "Spacious")],
                                          selection: Binding(get: { cfg.density }, set: { v in prefs.update { $0.sidebar.density = v } }))
                        }
                        SettingRow(label: "Unread counts") {
                            Toggle("", isOn: Binding(get: { cfg.counts == .unread }, set: { v in prefs.update { $0.sidebar.counts = v ? .unread : .none } }))
                                .labelsHidden()
                        }
                        SettingRow(label: "Icons") { Toggle("", isOn: bind(\.showIcons)).labelsHidden() }
                        SettingRow(label: "Account colors") { Toggle("", isOn: bind(\.showAccountColors)).labelsHidden() }
                        SettingRow(label: "Headings over folders") { Toggle("", isOn: bind(\.sectionTitles)).labelsHidden() }
                    }
                    .configKey("sidebar.density, sidebar.counts, sidebar.showIcons, sidebar.showAccountColors, sidebar.sectionTitles")

                    HStack {
                        Spacer()
                        Button("Reset the sidebar") { prefs.update { $0.sidebar = Config.Sidebar() } }
                            .buttonStyle(QuietButtonStyle(danger: true))
                            .disabled(cfg == Config.Sidebar())
                    }
                }
                .padding(.vertical, 24).padding(.leading, 24).padding(.trailing, narrow ? 14 : 24)
                .frame(maxWidth: 600, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)

            preview(narrow: narrow)
        }
    }

    /// The real sidebar, looking but not touchable, in a column of its own.
    private func preview(narrow: Bool) -> some View {
        VStack(spacing: 12) {
            Text("PREVIEW").font(Theme.mono(10, .medium)).tracking(1.2).foregroundStyle(Theme.faint)
                .frame(maxWidth: .infinity)
            SidebarView(preview: true)
                .allowsHitTesting(false)
                .frame(width: narrow ? 190 : 240)
                .frame(maxHeight: .infinity, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border, lineWidth: 1))
                .shadow(color: .black.opacity(ThemeState.shared.dark ? 0.35 : 0.08), radius: 12, y: 4)
        }
        .padding(.vertical, 24)
        .frame(width: narrow ? 214 : 288)
        .frame(maxHeight: .infinity)
        .background(Theme.panel.opacity(0.5))
        .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 1) }
    }

    private func name(_ key: String, _ fallback: String) -> String { cfg.names[key] ?? fallback }

    private func bind(_ kp: WritableKeyPath<Config.Sidebar, Bool>) -> Binding<Bool> {
        Binding(get: { cfg[keyPath: kp] }, set: { v in prefs.update { $0.sidebar[keyPath: kp] = v } })
    }

    // MARK: boxes in each account

    enum Place: Hashable { case shown, more, hidden }

    private func place(of b: Config.Box) -> Place {
        cfg.boxes.contains(b) ? .shown : cfg.more.contains(b) ? .more : .hidden
    }

    /// Shown, then under More, then hidden: the order they're in the sidebar.
    private var boxIds: [String] {
        let rest = Config.Box.allCases.filter { !cfg.boxes.contains($0) && !cfg.more.contains($0) }
        return (cfg.boxes + cfg.more + rest).map(\.rawValue)
    }

    private func moveBoxes(_ ids: [String]) {
        let order = ids.compactMap(Config.Box.init(rawValue:))
        prefs.update { c in
            let shown = Set(c.sidebar.boxes), more = Set(c.sidebar.more)
            c.sidebar.boxes = order.filter(shown.contains)
            c.sidebar.more = order.filter(more.contains)
        }
    }

    /// Moving between groups keeps a box near where it was: to the end of the shown ones, or the top of More.
    private func setPlace(_ b: Config.Box, _ p: Place) {
        prefs.update { c in
            let from = c.sidebar.boxes.contains(b) ? Place.shown : c.sidebar.more.contains(b) ? .more : .hidden
            guard from != p else { return }
            c.sidebar.boxes.removeAll { $0 == b }
            c.sidebar.more.removeAll { $0 == b }
            switch p {
            case .shown: c.sidebar.boxes.append(b)
            case .more: if from == .shown { c.sidebar.more.insert(b, at: 0) } else { c.sidebar.more.append(b) }
            case .hidden: break
            }
        }
    }

    private func moveUnified(_ ids: [String]) {
        prefs.update { $0.sidebar.allAccounts = ids.compactMap(Config.Box.init(rawValue:)) }
    }

    // MARK: rows

    private func boxLabel(_ b: Config.Box) -> some View {
        HStack(spacing: 9) {
            Image(systemName: SystemBox(b).symbol).font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 16)
            NameField(key: b.rawValue, fallback: SystemBox(b).title)
        }
    }

    @ViewBuilder
    private func sectionRow(_ s: Config.Section) -> some View {
        HStack(spacing: 9) {
            Image(systemName: s == .favorites ? "star" : s == .allAccounts ? "tray.2" : "person.2")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 16)
            switch s {
            case .favorites: NameField(key: "favorites", fallback: "Favorites")
            case .allAccounts: NameField(key: "allAccounts", fallback: "All accounts")
            case .accounts: Text("Your accounts").font(.system(size: 13)).foregroundStyle(Theme.text)
            }
            Spacer(minLength: 0)
        }
    }

    private func favoriteRow(_ i: Int) -> some View {
        let f = cfg.favorites[i]
        return HStack(spacing: 9) {
            Image(systemName: f.folder != nil ? "folder" : SystemBox(f.box ?? .inbox).symbol)
                .font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 16)
            TextField("", text: Binding(get: { f.name ?? "" }, set: { v in
                prefs.update { c in if c.sidebar.favorites.indices.contains(i) { c.sidebar.favorites[i].name = v.isEmpty ? nil : v } }
            }), prompt: Text(f.folder.map { $0.split(separator: "/").last.map(String.init) ?? $0 } ?? SystemBox(f.box ?? .inbox).title)
                .foregroundStyle(Theme.ink))
                .textFieldStyle(.plain).font(.system(size: 13))
            Text([f.account?.split(separator: "@").first.map(String.init) ?? "all accounts", f.folder].compactMap { $0 }.joined(separator: " · "))
                .font(Theme.mono(10.5)).foregroundStyle(Theme.faint).lineLimit(1).truncationMode(.middle)
            RemoveButton(help: "Unpin") {
                prefs.update { c in if c.sidebar.favorites.indices.contains(i) { c.sidebar.favorites.remove(at: i) } }
            }
        }
    }

    private func moveFavorite(_ ids: [String]) {
        prefs.update { c in
            let old = c.sidebar.favorites
            c.sidebar.favorites = ids.compactMap { Int($0) }.filter(old.indices.contains).map { old[$0] }
        }
    }
}

/// A small heading inside a card, between two lists.
private struct SubHeading: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).font(Theme.mono(10, .medium)).tracking(1.2).foregroundStyle(Theme.faint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
            .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }
}

/// A small segmented control for a row: the chosen part filled, the others plain text.
struct MiniSegmented<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = o.value == selection
                Button { selection = o.value } label: {
                    Text(o.label)
                        .font(.system(size: 11.5, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Theme.text : Theme.muted)
                        .lineLimit(1)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: 5).fill(on ? Theme.elev : .clear))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? Theme.borderStrong : .clear, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .fixedSize() // the names next to it give way first
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.panel2))
    }
}
