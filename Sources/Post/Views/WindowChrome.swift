import AppKit
import SwiftUI

/// post draws its own top strip in every column, and the window's real traffic lights sit in it,
/// the way Ladybird does it (UI/Qt/MacWindow.mm, ChromeLayout.h):
///
/// - The window's content runs under the title bar, which has no background and no title.
/// - The standard close/minimize/zoom buttons stay (accessibility, hover states, full-screen and
///   tiling menus all keep working), but move: their left edge `inset` from the window's edge and
///   their centers on the strip's center line, so they line up with everything else in the strip.
/// - AppKit puts them back whenever it lays out its title bar (resize, key changes, full screen),
///   and ignores frame changes made during that layout, so we watch each button's frame and put
///   it back on the next turn of the main queue.
/// - The strip keeps `reserved` points clear for them, except in full screen, where they're gone.
enum Chrome {
    /// The height of the top strip in every column.
    static let stripHeight: CGFloat = 38
    /// How far the traffic lights sit from the window's left edge.
    static let inset: CGFloat = 13
    /// The room kept clear for the lights, including the gap after them.
    static let reserved: CGFloat = 78
}

/// What the strip needs to know about the window.
@MainActor @Observable
final class WindowState {
    var isFullScreen = false
    var isKey = true
}

/// Put in the background of the main window's content: configures the window once it exists.
struct WindowConfigurator: NSViewRepresentable {
    let state: WindowState

    func makeNSView(context: Context) -> NSView { Probe(state: state) }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Probe: NSView {
        let state: WindowState
        private var lights: TrafficLights?
        init(state: WindowState) { self.state = state; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, lights == nil else { return }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = false
            lights = TrafficLights(window: window, state: state)
            // AppKit gives the first text field focus when the window opens, which would swallow the
            // single-key shortcuts until you clicked elsewhere. Start with nothing focused; / or ⌥⌘F focuses search.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak window] in
                if window?.firstResponder is NSTextView { window?.makeFirstResponder(nil) }
            }
        }
    }
}

/// The Swift version of Ladybird's `LadybirdWindowControlOffsetObserver`.
@MainActor
final class TrafficLights: NSObject {
    private weak var window: NSWindow?
    private let state: WindowState
    private var buttons: [NSButton] = []
    private var spacing: CGFloat = 20
    private var scheduled = false
    private var applying = false

    init(window: NSWindow, state: WindowState) {
        self.window = window
        self.state = state
        super.init()
        // Lay the title bar out now, so the buttons are in place to measure, and move them before
        // the window is first drawn: it never shows them in the wrong place.
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        buttons = [.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        if buttons.count == 3 { spacing = buttons[1].frame.minX - buttons[0].frame.minX }
        let nc = NotificationCenter.default
        for b in buttons {
            b.postsFrameChangedNotifications = true
            nc.addObserver(self, selector: #selector(buttonMoved), name: NSView.frameDidChangeNotification, object: b)
        }
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didExitFullScreenNotification,
                     NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            nc.addObserver(self, selector: #selector(windowChanged), name: name, object: window)
        }
        nc.addObserver(self, selector: #selector(enteringFullScreen), name: NSWindow.willEnterFullScreenNotification, object: window)
        nc.addObserver(self, selector: #selector(exitingFullScreen), name: NSWindow.willExitFullScreenNotification, object: window)
        apply()
    }

    /// Each button's left edge and center, from the top-left of the window.
    private func apply() {
        guard !buttons.isEmpty, let window, !window.styleMask.contains(.fullScreen) else { return }
        applying = true
        for (i, b) in buttons.enumerated() {
            guard let sup = b.superview else { continue }
            let h = b.frame.height
            let fromTop = Chrome.stripHeight / 2 - h / 2
            let y = sup.isFlipped ? fromTop : sup.bounds.height - fromTop - h
            let origin = NSPoint(x: Chrome.inset + CGFloat(i) * spacing, y: y.rounded())
            b.isHidden = false
            if b.frame.origin != origin { b.setFrameOrigin(origin) }
        }
        buttons.first?.superview?.updateTrackingAreas() // hovering shows the ×, −, + where they are now
        applying = false
        scheduled = false
    }

    /// AppKit ignores frame changes made while it lays out its title bar: apply after that pass returns.
    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in self?.apply() }
    }

    @objc private func buttonMoved(_ n: Notification) { if !applying { schedule() } }

    @objc private func windowChanged(_ n: Notification) {
        state.isKey = window?.isKeyWindow ?? true
        apply()
        schedule()
    }

    @objc private func enteringFullScreen(_ n: Notification) { state.isFullScreen = true }
    @objc private func exitingFullScreen(_ n: Notification) { state.isFullScreen = false; schedule() }
}

/// The top strip of a column: its own content, a line under it, and empty parts that move the window
/// (and zoom or minimize it on double-click, as System Settings › Desktop & Dock says).
struct ChromeStrip<Content: View>: View {
    var background: Color
    var reserveLights = false
    @ViewBuilder var content: () -> Content
    @Environment(WindowState.self) private var window

    var body: some View {
        HStack(spacing: 8) {
            if reserveLights && !window.isFullScreen { Spacer().frame(width: Chrome.reserved - 14) }
            content()
        }
        .padding(.horizontal, 14)
        .frame(height: Chrome.stripHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            background
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .onTapGesture(count: 2) { Self.titleBarDoubleClick() }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    @MainActor static func titleBarDoubleClick() {
        guard let w = NSApp.keyWindow else { return }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": w.performMiniaturize(nil)
        case "None": break
        default: w.performZoom(nil)
        }
    }
}
