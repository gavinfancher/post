import Foundation

/// Turns designed mail dark by rewriting the colors in its styles, one by one: light backgrounds go dark,
/// dark text goes light, and pictures aren't touched. Every background ends up dark enough, and every
/// text color light enough, to be read together whichever rule wins.
struct DarkColors: Sendable {
    enum Kind { case background, text, border }

    /// What white turns into: the theme's own background.
    let page: RGBA
    init(background: String) { page = RGBA(css: background) ?? RGBA(r: 0.09, g: 0.09, b: 0.09) }

    struct RGBA: Equatable, Sendable {
        var r, g, b: Double
        var a = 1.0
    }

    private static func kind(_ property: String) -> Kind? {
        switch property {
        case "color", "-webkit-text-fill-color", "text-decoration-color": .text
        case "background", "background-color", "background-image": .background
        case "border", "border-color", "border-top", "border-right", "border-bottom", "border-left", "border-top-color",
             "border-right-color", "border-bottom-color", "border-left-color", "outline", "outline-color": .border
        default: nil
        }
    }

    // MARK: CSS

    /// A `style` attribute or a whole style sheet, with its colors changed. One pass over the text.
    func css(_ s: String) -> String {
        let u = Array(s.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(u.count + 64)
        var i = 0
        while i < u.count {
            guard Self.isWord(u[i]) else { out.append(u[i]); i += 1; continue }
            let start = i
            while i < u.count, Self.isWord(u[i]) { i += 1 }
            out += u[start..<i]
            guard i - start < 32, let kind = Self.kind(String(decoding: u[start..<i], as: UTF8.self).lowercased()) else { continue }
            var j = i
            while j < u.count, Self.isSpace(u[j]) { j += 1 }
            guard j < u.count, u[j] == UInt8(ascii: ":") else { continue }
            let end = Self.endOfValue(u, from: j + 1)
            out += u[i...j]
            out += value(u[(j + 1)..<end], kind)
            i = end
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// An HTML `bgcolor` or `color` attribute, which may leave out the `#`.
    func attribute(_ v: String, _ kind: Kind) -> String {
        let t = v.trimmed
        guard let c = RGBA(css: t) ?? (t.count == 6 ? RGBA(css: "#" + t) : nil) else { return v }
        return map(c, kind).css
    }

    private static func isWord(_ c: UInt8) -> Bool {
        (c | 0x20 >= 0x61 && c | 0x20 <= 0x7a) || (c >= 0x30 && c <= 0x39) || c == UInt8(ascii: "-") || c == UInt8(ascii: "_") || c >= 0x80
    }
    private static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || (c >= 0x09 && c <= 0x0d) }

    /// Past a quoted string; an unclosed one ends at the line, as in CSS.
    private static func endOfString(_ u: [UInt8], from i: Int, to end: Int) -> Int {
        var j = i + 1
        while j < end, u[j] != u[i], u[j] != 0x0a { j += u[j] == UInt8(ascii: "\\") ? 2 : 1 }
        return min(end, j + 1)
    }

    /// The `;` or `}` after a value, not counting those in strings or parentheses (`url(data:…;base64,…)`).
    private static func endOfValue(_ u: [UInt8], from i: Int) -> Int {
        var j = i, depth = 0
        while j < u.count {
            switch u[j] {
            case UInt8(ascii: "\""), UInt8(ascii: "'"): j = endOfString(u, from: j, to: u.count); continue
            case UInt8(ascii: "("): depth += 1
            case UInt8(ascii: ")"): depth -= 1
            case UInt8(ascii: ";") where depth <= 0, UInt8(ascii: "}") where depth <= 0: return j
            default: break
            }
            j += 1
        }
        return j
    }

    /// One value: every color in it changed, everything else (sizes, `url(…)`, strings) as it was.
    private func value(_ slice: ArraySlice<UInt8>, _ kind: Kind) -> [UInt8] {
        let u = Array(slice)
        var out: [UInt8] = []
        var i = 0
        while i < u.count {
            if u[i] == UInt8(ascii: "\"") || u[i] == UInt8(ascii: "'") {
                let e = Self.endOfString(u, from: i, to: u.count)
                out += u[i..<e]; i = e
                continue
            }
            guard u[i] == UInt8(ascii: "#") || Self.isWord(u[i]) else { out.append(u[i]); i += 1; continue }
            var e = i + 1
            while e < u.count, Self.isWord(u[e]) { e += 1 }
            var token = String(decoding: u[i..<e], as: UTF8.self).lowercased()
            if e < u.count, u[e] == UInt8(ascii: "("), ["rgb", "rgba", "hsl", "hsla", "url"].contains(token) {
                while e < u.count, u[e] != UInt8(ascii: ")") {
                    e = token == "url" && (u[e] == UInt8(ascii: "\"") || u[e] == UInt8(ascii: "'")) ? Self.endOfString(u, from: e, to: u.count) : e + 1
                }
                e = min(u.count, e + 1)
                token = token == "url" ? "" : String(decoding: u[i..<e], as: UTF8.self).lowercased()
            }
            if let c = RGBA(css: token) { out += Array(map(c, kind).css.utf8) } else { out += u[i..<e] }
            i = e
        }
        return out
    }

    // MARK: colors

    /// The brightest a background gets; white text on it still has a contrast of 4.5.
    static let brightestBackground = 0.18
    /// The dimmest a text color gets.
    static let dimmestText = 0.32

    func map(_ c: RGBA, _ kind: Kind) -> RGBA {
        guard c.a > 0 else { return c }
        var (h, s, l) = c.hsl
        let floor = page.hsl.l
        switch kind {
        case .background:
            if c.r == 1, c.g == 1, c.b == 1 { return RGBA(r: page.r, g: page.g, b: page.b, a: c.a) }
            if c.luminance <= Self.brightestBackground { return c } // dark already, or a strong color: a brand's red stays that red
            if l > 0.8 { s *= 0.5 } // a pale tint reads as a strong color once it's dark
            l = min(l, floor + (1 - l) * 0.7)
            return RGBA(h: h, s: s, l: l, a: c.a).adjusted(by: -0.02) { $0.luminance <= Self.brightestBackground }
        case .text:
            if c.luminance >= Self.dimmestText { return c }
            l = min(0.92, max(l, 1 - l))
            return RGBA(h: h, s: s, l: l, a: c.a).adjusted(by: 0.02) { $0.luminance >= Self.dimmestText }
        case .border:
            if l > 0.97 { return map(c, .background) } // a white line is there to not be seen
            l = l > 0.5 ? min(l, floor + 0.12 + (1 - l) * 0.7) : max(l, 0.35)
            return RGBA(h: h, s: s, l: l, a: c.a)
        }
    }
}

extension DarkColors.RGBA {
    var css: String {
        func byte(_ v: Double) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return a >= 1 ? String(format: "#%02x%02x%02x", byte(r), byte(g), byte(b))
            : "rgba(\(byte(r)),\(byte(g)),\(byte(b)),\(String(format: "%.3f", a)))"
    }

    /// How bright it looks, 0 to 1 (WCAG relative luminance).
    var luminance: Double {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    var hsl: (h: Double, s: Double, l: Double) {
        let hi = max(r, g, b), lo = min(r, g, b), d = hi - lo, l = (hi + lo) / 2
        guard d > 0 else { return (0, 0, l) }
        let h = hi == r ? (g - b) / d + (g < b ? 6 : 0) : hi == g ? (b - r) / d + 2 : (r - g) / d + 4
        return (h / 6, d / (1 - abs(2 * l - 1)), l)
    }

    init(h: Double, s: Double, l: Double, a: Double = 1) {
        func f(_ n: Double) -> Double {
            let k = (n + h * 12).truncatingRemainder(dividingBy: 12)
            return l - s * min(l, 1 - l) * max(-1, min(k - 3, 9 - k, 1))
        }
        self.init(r: f(0), g: f(8), b: f(4), a: a)
    }

    /// Lighter or darker in steps until `ok`.
    fileprivate func adjusted(by step: Double, until ok: (Self) -> Bool) -> Self {
        var c = self
        let (h, s, l) = hsl
        var next = l
        while !ok(c), next > 0, next < 1 { next += step; c = Self(h: h, s: s, l: min(1, max(0, next)), a: a) }
        return c
    }

    /// `#rgb`, `#rrggbb` (and with alpha), `rgb()`, `hsl()` or a color's name; nil for anything else.
    init?(css: String) {
        let t = css.trimmed.lowercased()
        if t.hasPrefix("#") {
            var hex = Array(t.dropFirst())
            if hex.count == 3 || hex.count == 4 { hex = hex.flatMap { [$0, $0] } }
            guard hex.count == 6 || hex.count == 8, hex.allSatisfy(\.isHexDigit), let v = UInt32(String(hex.prefix(6)), radix: 16) else { return nil }
            self.init(rgb: v)
            if hex.count == 8 { a = Double(UInt32(String(hex.suffix(2)), radix: 16) ?? 255) / 255 }
            return
        }
        if let open = t.firstIndex(of: "("), t.hasPrefix("rgb") || t.hasPrefix("hsl") {
            let parts = t[t.index(after: open)...].split { " ,/)\t\n\r".contains($0) }
            func number(_ i: Int, _ whole: Double) -> Double? {
                parts[i].hasSuffix("%") ? Double(parts[i].dropLast()).map { $0 / 100 } : Double(parts[i].replacingOccurrences(of: "deg", with: "")).map { $0 / whole }
            }
            guard parts.count == 3 || parts.count == 4 else { return nil }
            let isRGB = t.hasPrefix("rgb")
            guard let x = number(0, isRGB ? 255 : 360), let y = number(1, isRGB ? 255 : 100), let z = number(2, isRGB ? 255 : 100),
                  let alpha = parts.count == 4 ? number(3, 1) : 1, [x, y, z, alpha].allSatisfy(\.isFinite) else { return nil }
            func unit(_ v: Double) -> Double { min(1, max(0, v)) }
            if isRGB { self.init(r: unit(x), g: unit(y), b: unit(z), a: unit(alpha)) }
            else { self.init(h: x - x.rounded(.down), s: unit(y), l: unit(z), a: unit(alpha)) }
            return
        }
        guard let v = Self.names[t] else { return nil }
        self.init(rgb: v)
    }

    private init(rgb v: UInt32) {
        self.init(r: Double(v >> 16 & 255) / 255, g: Double(v >> 8 & 255) / 255, b: Double(v & 255) / 255)
    }

    private static let names: [String: UInt32] = {
        let list = """
        aliceblue f0f8ff antiquewhite faebd7 aqua 00ffff aquamarine 7fffd4 azure f0ffff beige f5f5dc bisque ffe4c4 black 000000 \
        blanchedalmond ffebcd blue 0000ff blueviolet 8a2be2 brown a52a2a burlywood deb887 cadetblue 5f9ea0 chartreuse 7fff00 \
        chocolate d2691e coral ff7f50 cornflowerblue 6495ed cornsilk fff8dc crimson dc143c cyan 00ffff darkblue 00008b darkcyan 008b8b \
        darkgoldenrod b8860b darkgray a9a9a9 darkgrey a9a9a9 darkgreen 006400 darkkhaki bdb76b darkmagenta 8b008b darkolivegreen 556b2f \
        darkorange ff8c00 darkorchid 9932cc darkred 8b0000 darksalmon e9967a darkseagreen 8fbc8f darkslateblue 483d8b darkslategray 2f4f4f \
        darkslategrey 2f4f4f darkturquoise 00ced1 darkviolet 9400d3 deeppink ff1493 deepskyblue 00bfff dimgray 696969 dimgrey 696969 \
        dodgerblue 1e90ff firebrick b22222 floralwhite fffaf0 forestgreen 228b22 fuchsia ff00ff gainsboro dcdcdc ghostwhite f8f8ff \
        gold ffd700 goldenrod daa520 gray 808080 grey 808080 green 008000 greenyellow adff2f honeydew f0fff0 hotpink ff69b4 indianred cd5c5c \
        indigo 4b0082 ivory fffff0 khaki f0e68c lavender e6e6fa lavenderblush fff0f5 lawngreen 7cfc00 lemonchiffon fffacd lightblue add8e6 \
        lightcoral f08080 lightcyan e0ffff lightgoldenrodyellow fafad2 lightgray d3d3d3 lightgrey d3d3d3 lightgreen 90ee90 lightpink ffb6c1 \
        lightsalmon ffa07a lightseagreen 20b2aa lightskyblue 87cefa lightslategray 778899 lightslategrey 778899 lightsteelblue b0c4de \
        lightyellow ffffe0 lime 00ff00 limegreen 32cd32 linen faf0e6 magenta ff00ff maroon 800000 mediumaquamarine 66cdaa mediumblue 0000cd \
        mediumorchid ba55d3 mediumpurple 9370db mediumseagreen 3cb371 mediumslateblue 7b68ee mediumspringgreen 00fa9a mediumturquoise 48d1cc \
        mediumvioletred c71585 midnightblue 191970 mintcream f5fffa mistyrose ffe4e1 moccasin ffe4b5 navajowhite ffdead navy 000080 \
        oldlace fdf5e6 olive 808000 olivedrab 6b8e23 orange ffa500 orangered ff4500 orchid da70d6 palegoldenrod eee8aa palegreen 98fb98 \
        paleturquoise afeeee palevioletred db7093 papayawhip ffefd5 peachpuff ffdab9 peru cd853f pink ffc0cb plum dda0dd powderblue b0e0e6 \
        purple 800080 rebeccapurple 663399 red ff0000 rosybrown bc8f8f royalblue 4169e1 saddlebrown 8b4513 salmon fa8072 sandybrown f4a460 \
        seagreen 2e8b57 seashell fff5ee sienna a0522d silver c0c0c0 skyblue 87ceeb slateblue 6a5acd slategray 708090 slategrey 708090 \
        snow fffafa springgreen 00ff7f steelblue 4682b4 tan d2b48c teal 008080 thistle d8bfd8 tomato ff6347 turquoise 40e0d0 violet ee82ee \
        wheat f5deb3 white ffffff whitesmoke f5f5f5 yellow ffff00 yellowgreen 9acd32
        """.split(separator: " ")
        var out: [String: UInt32] = [:]
        for i in stride(from: 0, to: list.count - 1, by: 2) { out[String(list[i])] = UInt32(list[i + 1], radix: 16) }
        return out
    }()
}
