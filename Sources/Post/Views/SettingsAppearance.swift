import AppKit
import PostKit
import SwiftUI

/// Appearance: light or dark, the accent color, and the app icon (whose color can follow the accent
/// or be its own).
struct AppearanceSettings: View {
    @Environment(AppModel.self) private var model
    private var prefs: Preferences { model.prefs }
    private var a: Config.Appearance { prefs.config.appearance }

    var body: some View {
        Page {
            Card(title: "Mode", key: "appearance.mode") {
                HStack(spacing: 12) {
                    ForEach([Config.Mode.dark, .light, .system], id: \.self) { m in
                        ModeTile(mode: m, accent: Accent.color(a.accent) ?? 0xEF8A73, selected: a.mode == m) {
                            prefs.update { $0.appearance.mode = m }
                        }
                    }
                }
                .padding(14)
            }

            Card(title: "Accent color", key: "appearance.accent",
                 note: "Used for where you are, what's unread, and the one button that matters on each screen.") {
                SwatchGrid(value: a.accent) { v in prefs.update { $0.appearance.accent = v } }
                    .padding(14)
            }

            Card(title: "App icon", key: "appearance.icon, appearance.iconColor",
                 note: "The Dock shows it while post is open. Finder, and the Dock while post is closed, keep the usual one: changing that would break the app's signature.") {
                // Smaller in a narrow window, so all of them stay in view.
                ViewThatFits(in: .horizontal) {
                    icons(size: 80, spacing: 12)
                    icons(size: 64, spacing: 6)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                Rectangle().fill(Theme.border).frame(height: 1)
                SettingRow(label: a.icon == .mono ? "Icon color (Mono is always white)" : "Icon color matches the accent") {
                    Toggle("", isOn: Binding(get: { a.iconColor == "app" }, set: { linked in
                        prefs.update { $0.appearance.iconColor = linked ? "app" : $0.appearance.accent }
                    }))
                    .labelsHidden()
                }
                .disabled(a.icon == .mono)
                .opacity(a.icon == .mono ? 0.5 : 1)
                if a.iconColor != "app" && a.icon != .mono {
                    SwatchGrid(value: a.iconColor) { v in prefs.update { $0.appearance.iconColor = v } }
                        .padding(14)
                }
            }

            HStack {
                Spacer()
                Button("Back to the usual look") { prefs.update { $0.appearance = Config.Appearance() } }
                    .buttonStyle(QuietButtonStyle())
                    .disabled(a == Config.Appearance())
            }
        }
    }

    private func icons(size: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(Config.IconStyle.allCases, id: \.self) { s in
                IconTile(style: s, color: AppearanceController.iconColor(a), size: size, selected: a.icon == s) {
                    prefs.update { $0.appearance.icon = s }
                }
            }
        }
    }
}

/// A small picture of post in a mode: sidebar, list, an open message, an accent dot.
private struct ModeTile: View {
    let mode: Config.Mode
    let accent: UInt32
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    private struct P { let bg, side, panel, line, text: UInt32 }
    private static let dark = P(bg: 0x0B0C0C, side: 0x111312, panel: 0x161817, line: 0x2C2F2D, text: 0x6B706C)
    private static let light = P(bg: 0xF4F4F2, side: 0xE6E6E2, panel: 0xFFFFFF, line: 0xDCDCD8, text: 0xB4B7B4)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                // An overlay, so the picture is cropped to the tile and never makes the page wider than the window.
                Color.clear.frame(height: 92).overlay(alignment: .leading) {
                    switch mode {
                    case .dark: picture(Self.dark)
                    case .light: picture(Self.light)
                    case .system:
                        // Half and half, split on the diagonal.
                        ZStack {
                            picture(Self.light)
                            picture(Self.dark).mask(DiagonalHalf())
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Theme.accent : Theme.border, lineWidth: selected ? 2 : 1))
                Text(mode == .dark ? "Dark" : mode == .light ? "Light" : "Match macOS")
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.text : Theme.muted)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .scaleEffect(hover && !selected ? 1.015 : 1)
            .animation(.easeOut(duration: 0.12), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }

    private func picture(_ p: P) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(0..<4) { i in
                    RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: i == 0 ? accent : p.text).opacity(i == 0 ? 0.9 : 0.6))
                        .frame(width: i == 0 ? 26 : 20 + CGFloat(i % 2) * 8, height: 4)
                }
                Spacer()
            }
            .padding(8)
            .frame(width: 52, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background(Color(hex: p.side))
            VStack(alignment: .leading, spacing: 7) {
                ForEach(0..<4) { i in
                    HStack(spacing: 4) {
                        Circle().fill(i < 2 ? Color(hex: accent) : .clear).frame(width: 4, height: 4)
                        RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: p.text).opacity(0.7)).frame(width: 30 - CGFloat(i) * 3, height: 4)
                    }
                }
                Spacer()
            }
            .padding(8)
            .frame(width: 58, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background(Color(hex: p.bg))
            .overlay(alignment: .leading) { Rectangle().fill(Color(hex: p.line)).frame(width: 1) }
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: p.text)).frame(width: 40, height: 5)
                ForEach(0..<3) { _ in RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: p.text).opacity(0.45)).frame(height: 3) }
                Spacer()
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(hex: p.panel))
            .overlay(alignment: .leading) { Rectangle().fill(Color(hex: p.line)).frame(width: 1) }
        }
    }
}

private struct DiagonalHalf: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

/// The accent presets as round swatches, and a custom color.
struct SwatchGrid: View {
    let value: String
    let set: (String) -> Void

    private var isCustom: Bool { value.hasPrefix("#") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 10), count: 10), alignment: .leading, spacing: 10) {
                ForEach(Accent.presets, id: \.name) { p in
                    Swatch(color: Color(hex: p.hex), selected: value.lowercased() == p.name, help: p.name.capitalized) { set(p.name) }
                }
                // Your own color: the system's color panel.
                ColorPicker("", selection: Binding(
                    get: { Color(hex: Accent.color(value) ?? 0xEF8A73) },
                    set: { c in
                        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return }
                        let v = (UInt32((n.redComponent * 255).rounded()) << 16) | (UInt32((n.greenComponent * 255).rounded()) << 8) | UInt32((n.blueComponent * 255).rounded())
                        set(Accent.hexString(v))
                    }), supportsOpacity: false)
                    .labelsHidden()
                    .scaleEffect(1.4)
                    .opacity(0.02) // the system's color well takes the click; the rainbow is what shows
                    .frame(width: 30, height: 30)
                    .background {
                        Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                            .frame(width: 24, height: 24)
                            .overlay(Circle().fill(isCustom ? Color(hex: Accent.color(value) ?? 0) : .clear).frame(width: 12, height: 12))
                            .padding(3)
                            .overlay(Circle().strokeBorder(isCustom ? Theme.text : .clear, lineWidth: 2))
                    }
                    .help("Any color")
            }
            Text(isCustom ? "Your own color, \(value.uppercased())" : value.capitalized)
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
        }
    }
}

private struct Swatch: View {
    let color: Color
    let selected: Bool
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Circle().fill(color)
                .frame(width: 24, height: 24)
                .overlay(Circle().strokeBorder(.black.opacity(0.15), lineWidth: 1))
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? Theme.text : hover ? Theme.borderStrong : .clear, lineWidth: 2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover = $0 }
    }
}

private struct IconTile: View {
    let style: Config.IconStyle
    let color: UInt32
    let size: CGFloat
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(nsImage: AppIcon.image(style, color: color, px: 160))
                    .resizable()
                    .frame(width: size, height: size)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 12).fill(selected ? Theme.accentSoft : hover ? Theme.panel2 : .clear))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2))
                Text(style.rawValue.capitalized)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.text : Theme.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
