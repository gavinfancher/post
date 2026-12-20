import Foundation

/// The accent colors post offers, by name, and `"#rrggbb"` for any other.
public enum Accent {
    public static let presets: [(name: String, hex: UInt32)] = [
        ("coral", 0xEF8A73), ("red", 0xF06A6A), ("orange", 0xF2994A), ("amber", 0xF2B84B), ("yellow", 0xE6CF4A),
        ("lime", 0xA8D86B), ("green", 0x3FD79A), ("mint", 0x6EE7C8), ("teal", 0x4FD1C5), ("cyan", 0x5AC8E8),
        ("sky", 0x6CB6F2), ("blue", 0x5B8DEF), ("indigo", 0x7C83F2), ("violet", 0xB294FF), ("purple", 0xC77DFF),
        ("pink", 0xF28BC0), ("rose", 0xF27A9A), ("sand", 0xC9A27E), ("graphite", 0xA3A8A4),
    ]

    /// The color a setting names, or nil when it names none.
    public static func color(_ value: String) -> UInt32? {
        let v = value.trimmingCharacters(in: .whitespaces).lowercased()
        if let p = presets.first(where: { $0.name == v }) { return p.hex }
        guard v.hasPrefix("#") else { return nil }
        var hex = String(v.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6 else { return nil }
        return UInt32(hex, radix: 16)
    }

    public static func hexString(_ v: UInt32) -> String { String(format: "#%06x", v) }
}
