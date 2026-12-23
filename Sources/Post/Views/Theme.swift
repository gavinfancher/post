import PostKit
import SwiftUI

/// post's colors. Two sets of neutrals (dark, light) and one accent, which you choose (Settings ›
/// Appearance). The accent is used for where you are, what's unread and the one thing to do next.
///
/// Views read these in `body`; `ThemeState` is observable, so changing the mode or the accent redraws
/// everything that uses them.
enum Theme {
    private static var s: ThemeState { ThemeState.shared }
    private static func pick(_ dark: UInt32, _ light: UInt32) -> Color { Color(hex: s.dark ? dark : light) }

    static var bg: Color { pick(0x0B0C0C, 0xF4F4F2) }
    static var side: Color { pick(0x111312, 0xECECE9) }
    static var list: Color { pick(0x0E0F0F, 0xF8F8F6) }
    static var panel: Color { pick(0x161817, 0xFFFFFF) }
    static var panel2: Color { pick(0x1C1F1D, 0xEEEEEB) }
    static var elev: Color { pick(0x232624, 0xFFFFFF) }
    static var border: Color { pick(0x282B29, 0xE0E0DC) }
    static var borderStrong: Color { pick(0x3A3E3B, 0xC9C9C4) }
    static var text: Color { pick(0xECECEA, 0x1A1B1B) }
    static var ink: Color { pick(0xDCDCD8, 0x2D2F2E) }
    static var muted: Color { pick(0x9FA39F, 0x676B68) }
    static var faint: Color { pick(0x6B706C, 0x989C99) }
    static var accent: Color { Color(hex: s.accent) }
    static var accentSoft: Color { Color(hex: s.accentSoft) }
    static var accentInk: Color { Color(hex: s.accentInk) }
    static var star: Color { pick(0xF2C14B, 0xD99A0B) }
    static var ok: Color { pick(0x3FD79A, 0x17935F) }
    static var warn: Color { pick(0xE7B73F, 0xB07A0A) }
    static var danger: Color { pick(0xF06A6A, 0xD23F3F) }
    static let radius: CGFloat = 12
    static let radiusSm: CGFloat = 8

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .system(size: size, weight: weight, design: .monospaced) }
}

/// The look in force: dark or light, and the accent worked out for it. Set from `config.appearance`
/// (and, for "system", from macOS) by `apply`.
@Observable
final class ThemeState: @unchecked Sendable {
    static let shared = ThemeState()

    private(set) var dark = true
    /// The accent as chosen.
    private(set) var base: UInt32 = 0xEF8A73
    /// As drawn: a little deeper on a light background, so text in it stays readable.
    private(set) var accent: UInt32 = 0xEF8A73
    private(set) var accentSoft: UInt32 = 0x2B1A16
    private(set) var accentInk: UInt32 = 0x200B06

    var scheme: ColorScheme { dark ? .dark : .light }

    func apply(dark: Bool, accent base: UInt32) {
        guard dark != self.dark || base != self.base else { return }
        self.dark = dark
        self.base = base
        accent = dark ? base : Self.mix(base, 0x000000, 0.22)
        accentSoft = dark ? Self.mix(0x0B0C0C, base, 0.14) : Self.mix(0xFFFFFF, base, 0.16)
        accentInk = Self.luminance(accent) > 0.42 ? Self.mix(0x000000, base, 0.12) : 0xFFFFFF
    }

    /// `a` moved toward `b` by `t` (0…1).
    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        func ch(_ v: UInt32, _ shift: UInt32) -> Double { Double((v >> shift) & 0xFF) }
        func m(_ shift: UInt32) -> UInt32 { UInt32((ch(a, shift) * (1 - t) + ch(b, shift) * t).rounded()) << shift }
        return m(16) | m(8) | m(0)
    }

    /// Relative luminance, 0 (black) to 1 (white).
    static func luminance(_ v: UInt32) -> Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let r = lin(Double((v >> 16) & 0xFF) / 255), g = lin(Double((v >> 8) & 0xFF) / 255), b = lin(Double(v & 0xFF) / 255)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// CSS for mail shown in post's own colors (plain text, and mostly-text HTML).
    var mailColors: EmailDocument.Colors {
        func css(_ v: UInt32) -> String { Accent.hexString(v) }
        return dark
            ? .init(background: "#161817", text: "#dcdcd8", muted: "#9fa39f", border: "#3a3e3b", link: css(accent),
                    selection: css(Self.mix(0x161817, base, 0.32)), dark: true)
            : .init(background: "#ffffff", text: "#2d2f2e", muted: "#676b68", border: "#d6d6d2", link: css(accent),
                    selection: css(Self.mix(0xFFFFFF, base, 0.3)), dark: false)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }

    init?(css: String?) {
        guard var s = css?.trimmingCharacters(in: .whitespaces), s.hasPrefix("#") else { return nil }
        s.removeFirst()
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard let v = UInt32(s, radix: 16) else { return nil }
        self.init(hex: v)
    }
}

/// Pixel art from text grids, like money's pixels.js and stash's Px.tsx: `#` full, `+` mid, `-` faint.
struct PixelArt: View {
    let rows: [String]
    var size: CGFloat = 18
    var color: Color = Theme.accent

    var body: some View {
        let w = rows.map(\.count).max() ?? 1
        let h = rows.count
        let px = size / CGFloat(w)
        Canvas { ctx, _ in
            for (y, row) in rows.enumerated() {
                for (x, ch) in row.enumerated() {
                    let o: Double = ch == "#" ? 1 : ch == "+" ? 0.55 : ch == "-" ? 0.22 : 0
                    guard o > 0 else { continue }
                    ctx.fill(Path(CGRect(x: CGFloat(x) * px, y: CGFloat(y) * px, width: px, height: px)), with: .color(color.opacity(o)))
                }
            }
        }
        .frame(width: size, height: px * CGFloat(h))
    }

    /// post's mark: an envelope.
    static let envelope = [
        "##########",
        "##------##",
        "#-#----#-#",
        "#--#--#--#",
        "#---##---#",
        "#--------#",
        "#--------#",
        "##########",
    ]
}

/// The pixel envelope and "POST", like money's, notes' and stash's brands.
struct Brand: View {
    var body: some View {
        HStack(spacing: 9) {
            PixelArt(rows: PixelArt.envelope, size: 18)
            Text("POST")
                .font(Theme.mono(12.5, .semibold))
                .tracking(3)
                .foregroundStyle(Theme.text)
                .padding(.trailing, -3) // tracking adds a gap after the T too, which would put it off center
                .fixedSize() // never wraps to "POS / T" in a narrow sidebar
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("post")
    }
}

/// A round initial for a sender, tinted from their address so the same person always gets the same color.
struct Avatar: View {
    let address: String
    let name: String
    var size: CGFloat = 32

    var body: some View {
        let palette: [UInt32] = [0xEF8A73, 0x6CB6F2, 0xF2B84B, 0x3FD79A, 0xB294FF, 0xF28BC0, 0x4FD1C5, 0xC9A27E]
        let hash = address.lowercased().unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        let c = Color(hex: palette[Int(hash % UInt32(palette.count))])
        Circle()
            .fill(c.opacity(0.16))
            .overlay(Circle().strokeBorder(c.opacity(0.35), lineWidth: 1))
            .overlay(
                Text(String(name.trimmingCharacters(in: CharacterSet.letters.inverted).prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(c)
            )
            .frame(width: size, height: size)
    }
}

/// Quiet bordered buttons, like the web apps' `.btn`.
struct QuietButtonStyle: ButtonStyle {
    var prominent = false
    var danger = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(prominent ? Theme.accentInk : danger ? Theme.danger : Theme.text)
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(prominent ? Theme.accent.opacity(configuration.isPressed ? 0.8 : 1)
                          : configuration.isPressed ? Theme.elev : Theme.panel2)
            )
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(prominent ? .clear : Theme.border, lineWidth: 1))
            .contentShape(Rectangle())
    }
}

/// A borderless icon button for toolbars inside panes.
struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    var tint: Color? = nil
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(active ? (tint ?? Theme.accent) : hover ? Theme.text : Theme.muted)
                .frame(width: 28, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Theme.panel2 : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover = $0 }
    }
}

/// A one-line notice above a message: privacy, warnings.
struct Notice<Actions: View>: View {
    enum Tone { case info, warn, danger }
    let tone: Tone
    let symbol: String
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        let color = tone == .danger ? Theme.danger : tone == .warn ? Theme.warn : Theme.muted
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(color)
            Text(text).font(.system(size: 12)).foregroundStyle(tone == .info ? Theme.muted : Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            actions
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: Theme.radiusSm).fill(tone == .info ? Theme.panel2 : color.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusSm).strokeBorder(tone == .info ? Theme.border : color.opacity(0.3), lineWidth: 1))
    }
}

struct SmallLinkButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.accent)
    }
}
