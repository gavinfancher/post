import AppKit
import PostKit
import SwiftUI

/// post's own dialog, drawn by us instead of macOS: a card centered over the window it's for, with the
/// window dimmed behind it. Return confirms, Esc or a click on the dimmed window cancels.
@MainActor
final class PostDialog {
    static let shared = PostDialog()

    struct Field {
        var text: String
        var placeholder: String = ""
        /// Shown above the field, like "Inside old/trips". The field itself holds just the name.
        var context: String? = nil
    }

    struct Spec {
        var title: String
        var message: String? = nil
        var field: Field? = nil
        var confirm: String
        var destructive = false
        /// Extra buttons between Cancel and the main one (like "Use the default").
        var extra: [(String, () -> Void)] = []
        /// Gets the field's text (empty when there's no field). Not called for an empty field.
        var onConfirm: (String) -> Void
        var onCancel: () -> Void = {}
    }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private var card: Panel?
    private var dim: NSWindow?
    private var parent: NSWindow?
    private var monitors: [Any] = []
    private var spec: Spec?

    var isOpen: Bool { card != nil }

    func show(_ spec: Spec, over target: NSWindow? = nil) {
        close(cancelled: true)
        guard let window = target ?? NSApp.keyWindow ?? NSApp.mainWindow else { return }
        FloatingMenu.shared.close()
        self.spec = spec
        parent = window

        // The dimmed window behind: a click on it cancels.
        let d = NSWindow(contentRect: window.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        d.isOpaque = false
        d.backgroundColor = NSColor.black.withAlphaComponent(0.35)
        d.ignoresMouseEvents = false
        d.isReleasedWhenClosed = false
        window.addChildWindow(d, ordered: .above)
        dim = d

        let p = Panel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        let view = DialogView(spec: spec,
                              confirm: { [weak self] text in self?.confirm(text) },
                              cancel: { [weak self] in self?.close(cancelled: true) },
                              extra: { [weak self] action in self?.close(cancelled: false); action() })
            .environment(AppModel.shared)
            .fixedSize()
        let host = NSHostingView(rootView: view)
        p.contentView = host
        card = p
        let size = host.fittingSize
        let f = window.frame
        p.setFrame(NSRect(x: f.midX - size.width / 2, y: f.midY - size.height / 2 + f.height * 0.08,
                          width: size.width, height: size.height).integral, display: true)
        d.addChildWindow(p, ordered: .above)
        p.makeKeyAndOrderFront(nil)

        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            guard let self else { return e }
            if e.window === self.dim { self.close(cancelled: true); return nil }
            if e.window === self.parent { return nil } // the window behind is out of reach while this is open
            return e
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53, e.window === self?.card { self?.close(cancelled: true); return nil }
            return e
        } as Any)
    }

    private func confirm(_ text: String) {
        guard let s = spec else { return }
        if s.field != nil, text.trimmingCharacters(in: .whitespaces).isEmpty { return }
        close(cancelled: false)
        s.onConfirm(text)
    }

    func close(cancelled: Bool) {
        guard let c = card else { return }
        let s = spec
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        card = nil
        spec = nil
        c.orderOut(nil)
        if let d = dim { parent?.removeChildWindow(d); d.orderOut(nil) }
        dim = nil
        parent?.makeKey()
        parent = nil
        if cancelled { s?.onCancel() }
    }
}

private struct DialogView: View {
    let spec: PostDialog.Spec
    let confirm: (String) -> Void
    let cancel: () -> Void
    let extra: (@escaping () -> Void) -> Void
    @State private var text: String
    @FocusState private var focused: Bool

    init(spec: PostDialog.Spec, confirm: @escaping (String) -> Void, cancel: @escaping () -> Void,
         extra: @escaping (@escaping () -> Void) -> Void) {
        self.spec = spec; self.confirm = confirm; self.cancel = cancel; self.extra = extra
        _text = State(initialValue: spec.field?.text ?? "")
    }

    private var canConfirm: Bool { spec.field == nil || !text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(spec.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let m = spec.message {
                Text(m)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let f = spec.field {
                VStack(alignment: .leading, spacing: 6) {
                    if let c = f.context {
                        Label(c, systemImage: "folder").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                    }
                    TextField("", text: $text, prompt: Text(f.placeholder))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.bg))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? Theme.accent.opacity(0.7) : Theme.border, lineWidth: 1))
                        .focused($focused)
                        .onSubmit { if canConfirm { confirm(text) } }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(QuietButtonStyle())
                ForEach(Array(spec.extra.enumerated()), id: \.offset) { _, e in
                    Button(e.0) { extra(e.1) }.buttonStyle(QuietButtonStyle())
                }
                Button(spec.confirm) { confirm(text) }
                    .buttonStyle(QuietButtonStyle(prominent: !spec.destructive, danger: spec.destructive))
                    .disabled(!canConfirm)
                    .keyboardShortcut(spec.field == nil ? .defaultAction : nil)
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border, lineWidth: 1))
        .onAppear { if spec.field != nil { DispatchQueue.main.async { focused = true } } }
    }
}
