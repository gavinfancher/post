import SwiftUI

/// money's dark tokens (the ones notes and stash use too), with post's own accent: coral.
/// One accent, used for where you are, what's unread and the one thing to do next.
enum Theme {
    static let bg = Color(hex: 0x0B0C0C)
    static let side = Color(hex: 0x111312)
    static let list = Color(hex: 0x0E0F0F)
    static let panel = Color(hex: 0x161817)
    static let panel2 = Color(hex: 0x1C1F1D)
    static let elev = Color(hex: 0x232624)
    static let border = Color(hex: 0x282B29)
    static let borderStrong = Color(hex: 0x3A3E3B)
    static let text = Color(hex: 0xECECEA)
    static let ink = Color(hex: 0xDCDCD8)
    static let muted = Color(hex: 0x9FA39F)
    static let faint = Color(hex: 0x6B706C)
    static let accent = Color(hex: 0xEF8A73)
    static let accentSoft = Color(hex: 0x2B1A16)
    static let accentInk = Color(hex: 0x200B06)
    static let star = Color(hex: 0xF2C14B)
    static let ok = Color(hex: 0x3FD79A)
    static let warn = Color(hex: 0xE7B73F)
    static let danger = Color(hex: 0xF06A6A)
    static let radius: CGFloat = 12
    static let radiusSm: CGFloat = 8

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .system(size: size, weight: weight, design: .monospaced) }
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
