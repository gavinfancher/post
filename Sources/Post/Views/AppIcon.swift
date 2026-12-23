import AppKit
import PostKit
import SwiftUI

/// post's icon, the pixel envelope on a rounded tile, drawn in any of its styles and colors. The Dock
/// shows it while post runs (`AppearanceController`); Settings › Appearance shows each one to pick from.
enum AppIcon {
    static let art = PixelArt.envelope

    struct Look {
        var tile: [UInt32]          // one color, or a top-to-bottom gradient
        var border: UInt32
        var ink: UInt32             // the envelope
        var glow: UInt32? = nil     // a soft light behind the envelope
    }

    static func look(_ style: Config.IconStyle, color c: UInt32) -> Look {
        switch style {
        case .night: return Look(tile: [0x1A1C1B, 0x0E0F0F], border: 0x2C2F2D, ink: c)
        case .day: return Look(tile: [0xFFFFFF, 0xECECE8], border: 0xD6D6D2, ink: ThemeState.mix(c, 0x000000, 0.18))
        case .solid: return Look(tile: [ThemeState.mix(c, 0xFFFFFF, 0.12), ThemeState.mix(c, 0x000000, 0.12)],
                                 border: ThemeState.mix(c, 0x000000, 0.2), ink: ThemeState.mix(0x000000, c, 0.18))
        case .glow: return Look(tile: [0x141615, 0x0A0B0B], border: 0x2C2F2D, ink: ThemeState.mix(0xFFFFFF, c, 0.3), glow: c)
        case .mono: return Look(tile: [0x1A1C1B, 0x0E0F0F], border: 0x2C2F2D, ink: 0xECECEA)
        }
    }

    /// The icon at `px` pixels square, with the margin macOS icons have around their tile.
    static func image(_ style: Config.IconStyle, color: UInt32, px: Int = 512) -> NSImage {
        let l = look(style, color: color)
        let s = CGFloat(px)
        let img = NSImage(size: NSSize(width: s, height: s), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let inset = s * 0.1
            let tile = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
            let path = CGPath(roundedRect: tile, cornerWidth: tile.width * 0.225, cornerHeight: tile.width * 0.225, transform: nil)

            // A soft shadow under the tile, like the system's icons.
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.addPath(path); ctx.setFillColor(ns(l.tile[0]).cgColor); ctx.fillPath()
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addPath(path); ctx.clip()
            let colors = l.tile.map { ns($0).cgColor } as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: nil) {
                ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
            }
            if let glow = l.glow,
               let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [ns(glow).withAlphaComponent(0.55).cgColor, ns(glow).withAlphaComponent(0).cgColor] as CFArray,
                                  locations: [0, 1]) {
                let c = CGPoint(x: tile.midX, y: tile.midY)
                ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: tile.width * 0.55, options: [])
            }
            ctx.restoreGState()

            ctx.addPath(CGPath(roundedRect: tile.insetBy(dx: s * 0.004, dy: s * 0.004),
                               cornerWidth: tile.width * 0.22, cornerHeight: tile.width * 0.22, transform: nil))
            ctx.setStrokeColor(ns(l.border).cgColor)
            ctx.setLineWidth(max(1, s * 0.008))
            ctx.strokePath()

            let cols = CGFloat(art[0].count), rows = CGFloat(art.count)
            let cell = tile.width * 0.56 / cols
            let ox = tile.midX - cols * cell / 2, oy = tile.midY - rows * cell / 2
            for (y, row) in art.enumerated() {
                for (x, ch) in row.enumerated() {
                    let a: CGFloat = ch == "#" ? 1 : ch == "+" ? 0.55 : ch == "-" ? 0.22 : 0
                    guard a > 0 else { continue }
                    ctx.setFillColor(ns(l.ink).withAlphaComponent(a).cgColor)
                    // Cells a hair larger than their step, so no seams show between them.
                    ctx.fill(CGRect(x: ox + CGFloat(x) * cell, y: oy + (rows - 1 - CGFloat(y)) * cell, width: cell + 0.5, height: cell + 0.5))
                }
            }
            return true
        }
        return img
    }

    private static func ns(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

/// Puts `config.appearance` into effect: light or dark (for post's colors and the system's controls),
/// the accent, and the Dock icon.
@MainActor
final class AppearanceController {
    static let shared = AppearanceController()
    private var observer: NSKeyValueObservation?
    private var current = Config.Appearance()
    private var iconKey = ""
    private var unsavedIcon: (key: String, style: Config.IconStyle, color: UInt32)?
    private var iconTask: Task<Void, Never>?

    /// Safe to call before the app has finished launching: the parts that need NSApp wait for `install`.
    func apply(_ a: Config.Appearance) {
        current = a
        if let app = NSApp {
            switch a.mode {
            case .dark: app.appearance = NSAppearance(named: .darkAqua)
            case .light: app.appearance = NSAppearance(named: .aqua)
            case .system: app.appearance = nil
            }
        }
        let accent = Accent.color(a.accent) ?? 0xEF8A73
        ThemeState.shared.apply(dark: isDark(a.mode), accent: accent)
        updateIcon(a, accent: accent)
    }

    /// Follows macOS between light and dark while the mode is "system".
    func install() {
        observer = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.current.mode == .system else { return }
                self.apply(self.current)
            }
        }
        apply(current)
    }

    private func isDark(_ mode: Config.Mode) -> Bool {
        switch mode {
        case .dark: return true
        case .light: return false
        case .system:
            let appearance = NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
            return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }

    static func iconColor(_ a: Config.Appearance) -> UInt32 {
        a.iconColor == "app" ? (Accent.color(a.accent) ?? 0xEF8A73) : (Accent.color(a.iconColor) ?? 0xEF8A73)
    }

    /// The Dock icon: at once on the running app, and a moment later on post.app itself, so it stays
    /// the same after post quits (in the Dock, Finder and Spotlight).
    private func updateIcon(_ a: Config.Appearance, accent: UInt32) {
        guard let app = NSApp else { return }
        let color = Self.iconColor(a)
        let key = "\(a.icon.rawValue)|\(color)"
        guard key != iconKey else { return }
        iconKey = key
        app.applicationIconImage = AppIcon.image(a.icon, color: color)

        // The demo leaves the real app's icon alone, and `swift run` has no bundle to put one on.
        // (Not `AppModel.shared.isDemoLaunch`: AppModel's init calls this.)
        let demo = CommandLine.arguments.contains("--demo") || ProcessInfo.processInfo.environment["POST_DEMO"] == "1"
        guard !demo, Bundle.main.bundleURL.pathExtension == "app" else { return }
        unsavedIcon = (key, a.icon, color)
        iconTask?.cancel()
        iconTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000) // the color picker sends many changes in a row
            guard !Task.isCancelled else { return }
            self?.saveIcon()
        }
    }

    /// Puts the icon on post.app as a Finder custom icon. That's an extra file beside `Contents`, outside
    /// what the signature seals: the app stays valid and keeps its keychain access. (Only
    /// `codesign --verify --strict` objects.) Installing a new build removes it; the next launch puts it back.
    func saveIcon() {
        iconTask?.cancel()
        guard let (key, style, color) = unsavedIcon else { return }
        unsavedIcon = nil
        let path = Bundle.main.bundlePath
        let mark = "\(key)|\(path)" // each copy of post.app has its own icon
        if UserDefaults.standard.string(forKey: "bundleIcon") == mark, FileManager.default.fileExists(atPath: path + "/Icon\r") { return }
        guard NSWorkspace.shared.setIcon(AppIcon.image(style, color: color), forFile: path) else { return }
        UserDefaults.standard.set(mark, forKey: "bundleIcon")
        NSWorkspace.shared.noteFileSystemChanged(path) // or the Dock can keep showing the old one
    }
}
