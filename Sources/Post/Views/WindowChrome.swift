import AppKit
import SwiftUI

/// post draws its own top strip in every column, and the window's real traffic lights sit in it:
///
/// - The window's content runs under the title bar, which has no background and no title.
/// - The window has an empty unified toolbar, which is what makes macOS inset the close, minimize and
///   zoom buttons the way it does in its own apps. post never moves, resizes or draws them.
/// - The strip fits itself around the buttons: it reads where macOS put them, and is as tall as it
///   takes to have them on its center line, with its content starting after the zoom button.
@MainActor @Observable
final class WindowState {
    var isFullScreen = false
    var isKey = true
    /// The strip's height: twice the distance from the window's top to the buttons' centers.
    var stripHeight: CGFloat = 48
    /// The zoom button's right edge, from the window's left.
    var lightsEnd: CGFloat = 78
}

/// Put in the background of a window's content: configures the window once it exists.
struct WindowConfigurator: NSViewRepresentable {
    let state: WindowState

    func makeNSView(context: Context) -> NSView { Probe(state: state) }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Probe: NSView {
        let state: WindowState
        private var watcher: ChromeWatcher?
        init(state: WindowState) { self.state = state; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, watcher == nil else { return }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = false
            ChromeWatcher.addToolbar(to: window)
            watcher = ChromeWatcher(window: window, state: state)
            // AppKit gives the first text field focus when the window opens, which would swallow the
            // single-key shortcuts until you clicked elsewhere. Start with nothing focused; / or ⌥⌘F focuses search.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak window] in
                if window?.firstResponder is NSTextView { window?.makeFirstResponder(nil) }
            }
        }
    }
}

/// Keeps `WindowState` in step with the window: where its buttons are, and whether it's key or full screen.
@MainActor
final class ChromeWatcher: NSObject {
    private weak var window: NSWindow?
    private let state: WindowState

    init(window: NSWindow, state: WindowState) {
        self.window = window
        self.state = state
        super.init()
        state.isFullScreen = window.styleMask.contains(.fullScreen)
        window.contentView?.superview?.layoutSubtreeIfNeeded() // so the buttons are in place to measure
        let nc = NotificationCenter.default
        if let zoom = window.standardWindowButton(.zoomButton) {
            zoom.postsFrameChangedNotifications = true
            nc.addObserver(self, selector: #selector(changed), name: NSView.frameDidChangeNotification, object: zoom)
        }
        for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            nc.addObserver(self, selector: #selector(changed), name: name, object: window)
        }
        nc.addObserver(self, selector: #selector(enteringFullScreen), name: NSWindow.willEnterFullScreenNotification, object: window)
        nc.addObserver(self, selector: #selector(exitingFullScreen), name: NSWindow.willExitFullScreenNotification, object: window)
        nc.addObserver(self, selector: #selector(exitedFullScreen), name: NSWindow.didExitFullScreenNotification, object: window)
        measure()
    }

    /// An empty toolbar of the window's own: macOS keeps toolbars that share an identifier in step.
    static func addToolbar(to window: NSWindow) {
        guard window.toolbar == nil else { return }
        window.toolbar = NSToolbar(identifier: "post.chrome.\(window.windowNumber)")
        window.toolbarStyle = .unified
    }

    private func measure() {
        guard let window, !state.isFullScreen, !window.styleMask.contains(.fullScreen),
              let zoom = window.standardWindowButton(.zoomButton), zoom.window === window else { return }
        let f = zoom.convert(zoom.bounds, to: nil)
        let height = ((window.frame.height - f.midY) * 2).rounded()
        guard f.maxX > 0, (28...80).contains(height) else { return } // mid-transition: keep the last good ones
        if state.lightsEnd != f.maxX { state.lightsEnd = f.maxX }
        if state.stripHeight != height { state.stripHeight = height }
    }

    @objc private func changed(_ n: Notification) {
        let key = window?.isKeyWindow ?? true
        if state.isKey != key { state.isKey = key }
        // After AppKit's own layout pass, not in the middle of it.
        DispatchQueue.main.async { [weak self] in self?.measure() }
    }

    /// In full screen an empty toolbar would sit over the strip, so the window goes without one there.
    @objc private func enteringFullScreen(_ n: Notification) { state.isFullScreen = true; window?.toolbar = nil }
    @objc private func exitingFullScreen(_ n: Notification) { state.isFullScreen = false }
    @objc private func exitedFullScreen(_ n: Notification) {
        state.isFullScreen = false
        if let window { Self.addToolbar(to: window) }
        changed(n)
    }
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
            content()
        }
        .padding(.leading, reserveLights && !window.isFullScreen ? window.lightsEnd + 14 : 14)
        .padding(.trailing, 14)
        .frame(height: window.stripHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            background
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .onTapGesture(count: 2) { Self.titleBarDoubleClick() }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
        // The toolbar's safe area reaches below the strip, so the column under it stretches its background
        // and scroll view up to the window's top. Stay above them.
        .zIndex(1)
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

extension View {
    /// From macOS 26, scroll views fade and blur what's above them, under the toolbar: here, post's own strip.
    @ViewBuilder func plainScrollEdges() -> some View {
        if #available(macOS 26, *) { scrollEdgeEffectHidden(true, for: .all) } else { self }
    }
}
