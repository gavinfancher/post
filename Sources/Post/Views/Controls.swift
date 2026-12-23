import AppKit
import SwiftUI

// post's own controls, drawn by us instead of macOS's: a switch, a dropdown, a segmented picker and a
// text field that looks like one. Used by Settings, so it reads as part of post rather than a system panel.

/// An on/off switch in post's colors.
struct PostSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? Theme.accent : Theme.borderStrong)
                Circle().fill(configuration.isOn ? Theme.accentInk : Theme.muted)
                    .padding(3)
            }
            .frame(width: 32, height: 18)
            .contentShape(Capsule())
            .onTapGesture { withAnimation(.easeOut(duration: 0.12)) { configuration.isOn.toggle() } }
            .opacity(enabled ? 1 : 0.4)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(configuration.isOn ? "on" : "off")
        }
    }
}

/// A group of choices in a `Dropdown`, with an optional heading.
struct DropdownSection<Value: Hashable> {
    var title: String? = nil
    var items: [(value: Value, label: String)]
}

/// A field-shaped button that opens post's own menu under it, exactly as wide, with headed groups of choices.
/// Without a `width` it's as wide as its longest choice, so none is cut short in either.
struct Dropdown<Value: Hashable>: View {
    let selection: Value?
    var placeholder = "Choose…"
    let sections: [DropdownSection<Value>]
    var width: CGFloat? = nil
    /// Take the room there is instead of sizing to the choices: for when the longest one doesn't fit.
    var fills = false
    let onSelect: (Value) -> Void

    @State private var frame: CGRect = .zero
    @State private var hover = false

    private var label: String? {
        guard let selection else { return nil }
        return sections.lazy.flatMap(\.items).first { $0.value == selection }?.label
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Text(label ?? placeholder)
                    .font(.system(size: 13))
                    .foregroundStyle(label == nil ? Theme.faint : Theme.text)
                    .lineLimit(1)
                    .modifier(WidestChoice(labels: width == nil && !fills ? sections.flatMap { $0.items.map(\.label) } : []))
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Theme.muted)
                    .frame(width: 12)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .frame(width: width)
            .fixedSize(horizontal: width == nil && !fills, vertical: false)
            .background(RoundedRectangle(cornerRadius: 7).fill(hover ? Theme.elev : Theme.panel2))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.borderStrong, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame = $0 }
    }

    private func open() {
        let width = frame.width
        let point: NSPoint
        if let w = NSApp.keyWindow, let content = w.contentView {
            point = w.convertPoint(toScreen: NSPoint(x: frame.minX - 2, y: content.frame.height - frame.maxY - 2))
        } else {
            point = NSEvent.mouseLocation
        }
        FloatingMenu.shared.show(at: point) {
            DropdownMenu(sections: sections, selection: selection, width: width) { v in
                FloatingMenu.shared.close()
                onSelect(v)
            }
        }
    }
}

extension FloatingMenu {
    /// A menu of choices at the pointer: for "…" buttons and "Add another" links.
    func choose<Value: Hashable>(_ sections: [DropdownSection<Value>], _ onSelect: @escaping (Value) -> Void) {
        show(at: NSEvent.mouseLocation) {
            DropdownMenu(sections: sections, selection: nil, minWidth: 200) { v in
                FloatingMenu.shared.close()
                onSelect(v)
            }
        }
    }
}

/// Makes room for the longest of `labels`, without showing them.
private struct WidestChoice: ViewModifier {
    let labels: [String]

    func body(content: Content) -> some View {
        ZStack(alignment: .leading) {
            ForEach(Array(labels.enumerated()), id: \.offset) { _, l in
                Text(l.prefix(44)).font(.system(size: 13)).lineLimit(1).hidden() // a very long folder path doesn't count
            }
            content
        }
    }
}

/// The open menu of a `Dropdown`.
struct DropdownMenu<Value: Hashable>: View {
    let sections: [DropdownSection<Value>]
    let selection: Value?
    var minWidth: CGFloat = 180
    /// Exactly this wide, to line up with the field it opened from.
    var width: CGFloat? = nil
    let onSelect: (Value) -> Void

    var body: some View {
        let count = sections.reduce(0) { $0 + $1.items.count }
        Group {
            if count > 14 {
                ScrollView { list }.frame(height: 380)
            } else {
                list
            }
        }
        .padding(5)
        .frame(minWidth: width == nil ? minWidth : nil, alignment: .leading)
        .frame(width: width)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.elev))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.borderStrong, lineWidth: 1))
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.offset) { n, s in
                if n > 0 { Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 4) }
                if let t = s.title {
                    Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
                        .padding(.horizontal, 5).padding(.top, 5).padding(.bottom, 3)
                }
                ForEach(Array(s.items.enumerated()), id: \.offset) { _, item in
                    DropdownRow(label: item.label, selected: item.value == selection) { onSelect(item.value) }
                }
            }
        }
    }
}

private struct DropdownRow: View {
    let label: String
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(label).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent).frame(width: 12)
                }
            }
            .padding(.horizontal, 5) // with the menu's own 5, its text lines up with the field's
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Theme.panel2 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// A row of choices, one selected: post's segmented control.
struct Segmented<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = o.value == selection
                Button { selection = o.value } label: {
                    Text(o.label)
                        .font(.system(size: 12.5, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Theme.text : Theme.muted)
                        .padding(.horizontal, 11)
                        .frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 5).fill(on ? Theme.elev : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.bg))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.border, lineWidth: 1))
    }
}

/// A text field that looks like one: a box you can see before you click in it, lit when you do.
struct FieldBox: ViewModifier {
    var focused = false

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.bg))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? Theme.accent.opacity(0.7) : Theme.borderStrong, lineWidth: 1))
    }
}

/// A text field in a `FieldBox` that lights up while you type in it.
struct BoxedField: View {
    let prompt: String
    @Binding var text: String
    var axis: Axis = .horizontal
    var mono = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.faint), axis: axis)
            .font(mono ? Theme.mono(12) : .system(size: 13))
            .focused($focused)
            .modifier(FieldBox(focused: focused))
    }
}

/// A numbered step, like 1 Name, 2 Conditions, 3 Actions: lit once it's filled in.
struct StepMarker: View {
    let number: Int
    var done = false

    var body: some View {
        Text("\(number)")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(done ? Theme.accentInk : Theme.muted)
            .frame(width: 28, height: 28)
            .background(Circle().fill(done ? Theme.accent : Theme.panel2))
            .overlay(Circle().strokeBorder(done ? .clear : Theme.borderStrong, lineWidth: 1))
    }
}

/// "← Back to …" at the top of a page opened from another.
struct BackLink: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label("Back to \(title)", systemImage: "arrow.left") }
            .buttonStyle(QuietButtonStyle())
    }
}

/// A search box in a page.
struct FilterField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.faint)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.faint))
                .textFieldStyle(.plain).font(.system(size: 13))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.faint) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.border, lineWidth: 1))
    }
}
