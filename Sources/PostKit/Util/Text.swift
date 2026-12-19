import Foundation

// Small text helpers: regex replacement, base64url, charsets, HTML entities.

extension NSRegularExpression {
    /// A regex from a pattern known to be valid (case-insensitive unless told otherwise).
    convenience init(_ pattern: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) {
        try! self.init(pattern: pattern, options: options)
    }

    func all(in s: String) -> [NSTextCheckingResult] {
        matches(in: s, range: NSRange(location: 0, length: (s as NSString).length))
    }

    func first(in s: String) -> NSTextCheckingResult? {
        firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length))
    }

    /// The text of capture group `g` in the first match.
    func group(_ g: Int, in s: String) -> String? {
        guard let m = first(in: s) else { return nil }
        return m.group(g, in: s as NSString)
    }

    /// Replace every match with what `transform` returns for it.
    func replace(in s: String, _ transform: (NSTextCheckingResult, NSString) -> String) -> String {
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in all(in: s) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += transform(m, ns)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    func replace(in s: String, with template: String) -> String {
        stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: template)
    }
}

extension NSTextCheckingResult {
    func group(_ i: Int, in ns: NSString) -> String? {
        guard i < numberOfRanges else { return nil }
        let r = range(at: i)
        return r.location == NSNotFound ? nil : ns.substring(with: r)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nonEmpty: String? { let t = trimmed; return t.isEmpty ? nil : t }
}

extension Data {
    /// Decode base64url (the Gmail API's encoding), with or without padding.
    public init?(base64URLEncoded s: String) {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        t.removeAll { $0.isWhitespace }
        let rem = t.count % 4
        if rem > 0 { t += String(repeating: "=", count: 4 - rem) }
        self.init(base64Encoded: t)
    }

    public func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public enum TextDecoding {
    /// Decode bytes in the charset a MIME part names, falling back to UTF-8 and then Latin-1.
    public static func decode(_ data: Data, charset: String?) -> String {
        if let cs = charset?.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")), !cs.isEmpty {
            let cf = CFStringConvertIANACharSetNameToEncoding(cs as CFString)
            if cf != kCFStringEncodingInvalidId {
                let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
                if let s = String(data: data, encoding: enc) { return s }
            }
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        return String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }
}

public enum HTMLText {
    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "hellip": "…",
        "mdash": "—", "ndash": "–", "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”",
        "copy": "©", "reg": "®", "trade": "™", "zwnj": "", "zwj": "", "shy": "", "bull": "•",
        "middot": "·", "laquo": "«", "raquo": "»", "euro": "€", "pound": "£", "times": "×",
        "tab": "\t", "newline": "\n", "colon": ":", "lpar": "(", "rpar": ")", "sol": "/", "period": ".",
        "comma": ",", "excl": "!", "num": "#", "commat": "@", "semi": ";", "equals": "=", "lowbar": "_",
    ]
    // Numeric references work without the `;` in browsers, so they must here too.
    private static let entity = NSRegularExpression("&(#[xX][0-9a-fA-F]{1,8}|#[0-9]{1,10});?|&([a-zA-Z][a-zA-Z0-9]{1,31});", [])

    public static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return entity.replace(in: s) { m, ns in
            let body = m.group(1, in: ns) ?? m.group(2, in: ns) ?? ""
            if body.hasPrefix("#") {
                let hex = body.dropFirst().first == "x" || body.dropFirst().first == "X"
                let digits = hex ? String(body.dropFirst(2)) : String(body.dropFirst())
                if let v = UInt32(digits, radix: hex ? 16 : 10), let u = Unicode.Scalar(v) {
                    return String(Character(u))
                }
                return ns.substring(with: m.range)
            }
            return named[body.lowercased()] ?? ns.substring(with: m.range)
        }
    }

    public static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static let blankRuns = NSRegularExpression("\\n{3,}", [])
    private static let breakAfter: Set<String> = ["p", "div", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "table", "ul", "ol"]

    /// Readable plain text from an HTML body (for quoting in replies and for previews).
    public static func toPlainText(_ html: String) -> String {
        // Tokens, not patterns: linear on any input (see HTMLTokenizer).
        let tz = HTMLTokenizer(html)
        var raw = ""
        var skipHead = 0
        for tok in tz.tokens() {
            switch tok {
            case .text(let r) where skipHead == 0:
                raw += tz.string(r)
            case .start(let name, _, _):
                if name == "head" { skipHead += 1 }
                else if skipHead == 0, name == "br" { raw += "\n" }
                else if skipHead == 0, name == "li" { raw += "• " }
            case .end(let name):
                if name == "head" { skipHead = max(0, skipHead - 1) }
                else if skipHead == 0, breakAfter.contains(name) { raw += "\n" }
            default: break // raw text (style, script, title) never shows
            }
        }
        var s = decodeEntities(raw.replacingOccurrences(of: "\r\n", with: "\n"))
        s = s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ") }
            .joined(separator: "\n")
        s = blankRuns.replace(in: s, with: "\n\n")
        return s.trimmed
    }
}
