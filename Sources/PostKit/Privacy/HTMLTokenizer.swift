import Foundation

/// A small HTML tokenizer that reads tags the way a browser does (quoted attribute values may hold
/// `>`, unclosed tags at the end are dropped, script/style content is raw text), in one forward pass.
/// Every scan moves forward and never revisits input, so the cost is linear in the size of the mail
/// whatever a sender puts in it. The regex sanitizer this replaced took 39 s on 150 KB of `<a <a <a`.
struct HTMLTokenizer {
    struct Attr {
        var name: String
        /// The raw value, entities not yet decoded. nil for a bare attribute (`<td nowrap>`).
        var value: String?
    }

    enum Token {
        case text(Range<Int>)
        case start(name: String, attrs: [Attr], selfClosing: Bool)
        case end(name: String)
        /// The content of a raw-text element (style, script, title, …), up to its end tag.
        case raw(name: String, Range<Int>)
    }

    /// Elements whose content is text up to their end tag, never markup.
    static let rawText: Set<String> = ["script", "style", "title", "textarea", "xmp", "iframe", "noembed", "noframes", "plaintext"]

    let bytes: [UInt8]

    init(_ html: String) { bytes = Array(html.utf8) }

    func string(_ r: Range<Int>) -> String { String(decoding: bytes[r], as: UTF8.self) }

    @inline(__always) static func isAlpha(_ b: UInt8) -> Bool { (b | 0x20) >= 0x61 && (b | 0x20) <= 0x7A }
    @inline(__always) static func isSpace(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0C || b == 0x0D }
    @inline(__always) static func lower(_ b: UInt8) -> UInt8 { b >= 0x41 && b <= 0x5A ? b | 0x20 : b }

    func tokens() -> [Token] {
        var out: [Token] = []
        out.reserveCapacity(bytes.count / 24)
        let b = bytes, n = b.count
        var i = 0
        var textStart = 0

        func flush(_ end: Int) { if end > textStart { out.append(.text(textStart..<end)) } }

        while i < n {
            guard b[i] == 0x3C /* < */ else { i += 1; continue }
            let next: UInt8 = i + 1 < n ? b[i + 1] : 0
            if Self.isAlpha(next) {
                flush(i)
                guard let (name, attrs, selfClosing, after) = startTag(at: i) else { i = n; textStart = n; break }
                out.append(.start(name: name, attrs: attrs, selfClosing: selfClosing))
                i = after
                if Self.rawText.contains(name) {
                    let (contentEnd, resume) = findEnd(of: name, from: i)
                    out.append(.raw(name: name, i..<contentEnd))
                    if resume <= n, contentEnd < n { out.append(.end(name: name)) }
                    i = resume
                }
                textStart = i
            } else if next == 0x2F /* / */ {
                flush(i)
                if i + 2 < n, Self.isAlpha(b[i + 2]) {
                    var j = i + 2
                    var name: [UInt8] = []
                    while j < n, !Self.isSpace(b[j]), b[j] != 0x2F, b[j] != 0x3E { name.append(Self.lower(b[j])); j += 1 }
                    while j < n, b[j] != 0x3E { j += 1 }
                    if j < n { out.append(.end(name: String(decoding: name, as: UTF8.self))) }
                    i = min(n, j + 1)
                } else {
                    i = skipPast(0x3E, from: i + 2) // `</` + non-letter: a bogus comment to `>`
                }
                textStart = i
            } else if next == 0x21 /* ! */ {
                flush(i)
                if i + 3 < n, b[i + 2] == 0x2D, b[i + 3] == 0x2D { i = commentEnd(from: i + 4) }
                else { i = skipPast(0x3E, from: i + 2) } // <!doctype …>, <![CDATA[…]>, …
                textStart = i
            } else if next == 0x3F /* ? */ {
                flush(i)
                i = skipPast(0x3E, from: i + 2)
                textStart = i
            } else {
                i += 1 // a lone `<` is text
            }
        }
        flush(min(i, n))
        return out
    }

    private func skipPast(_ c: UInt8, from start: Int) -> Int {
        var j = start
        while j < bytes.count, bytes[j] != c { j += 1 }
        return min(bytes.count, j + 1)
    }

    /// After `<!--`: to just past `-->` (or `--!>`), or the end. `<!-->` and `<!--->` close at once.
    private func commentEnd(from start: Int) -> Int {
        let b = bytes, n = b.count
        if start < n, b[start] == 0x3E { return start + 1 }
        if start + 1 < n, b[start] == 0x2D, b[start + 1] == 0x3E { return start + 2 }
        var j = start
        while j + 2 < n {
            if b[j] == 0x2D, b[j + 1] == 0x2D {
                if b[j + 2] == 0x3E { return j + 3 }
                if j + 3 < n, b[j + 2] == 0x21, b[j + 3] == 0x3E { return j + 4 }
            }
            j += 1
        }
        return n
    }

    /// Parses a start tag at `<`. nil when the input ends inside it (browsers drop such a tag).
    private func startTag(at start: Int) -> (String, [Attr], Bool, Int)? {
        let b = bytes, n = b.count
        var j = start + 1
        var name: [UInt8] = []
        while j < n, !Self.isSpace(b[j]), b[j] != 0x2F, b[j] != 0x3E { name.append(Self.lower(b[j])); j += 1 }
        var attrs: [Attr] = []
        var seen = Set<String>()
        var selfClosing = false
        while true {
            while j < n, Self.isSpace(b[j]) || b[j] == 0x2F {
                selfClosing = b[j] == 0x2F
                j += 1
            }
            guard j < n else { return nil }
            if b[j] == 0x3E { return (String(decoding: name, as: UTF8.self), attrs, selfClosing, j + 1) }
            selfClosing = false
            // Attribute name: up to space, `/`, `>` or `=` (a leading `=` belongs to the name).
            var an: [UInt8] = [Self.lower(b[j])]
            j += 1
            while j < n, !Self.isSpace(b[j]), b[j] != 0x2F, b[j] != 0x3E, b[j] != 0x3D { an.append(Self.lower(b[j])); j += 1 }
            while j < n, Self.isSpace(b[j]) { j += 1 }
            var value: String?
            if j < n, b[j] == 0x3D {
                j += 1
                while j < n, Self.isSpace(b[j]) { j += 1 }
                guard j < n else { return nil }
                if b[j] == 0x22 || b[j] == 0x27 {
                    let q = b[j]
                    let vs = j + 1
                    var k = vs
                    while k < n, b[k] != q { k += 1 }
                    guard k < n else { return nil }
                    value = String(decoding: b[vs..<k], as: UTF8.self)
                    j = k + 1
                } else {
                    let vs = j
                    while j < n, !Self.isSpace(b[j]), b[j] != 0x3E { j += 1 }
                    value = String(decoding: b[vs..<j], as: UTF8.self)
                }
            }
            let key = String(decoding: an, as: UTF8.self)
            if seen.insert(key).inserted { attrs.append(Attr(name: key, value: value)) } // first one wins, as in browsers
        }
    }

    /// For raw-text elements: where the content ends (at `</name`) and where to resume (past its `>`).
    private func findEnd(of name: String, from start: Int) -> (Int, Int) {
        let b = bytes, n = b.count
        if name == "plaintext" { return (n, n) }
        let nb = Array(name.utf8)
        var j = start
        while j + 1 + nb.count < n {
            if b[j] == 0x3C, b[j + 1] == 0x2F {
                var match = true
                for (k, c) in nb.enumerated() where Self.lower(b[j + 2 + k]) != c { match = false; break }
                if match {
                    let after = j + 2 + nb.count
                    if after >= n || Self.isSpace(b[after]) || b[after] == 0x2F || b[after] == 0x3E {
                        var k = after
                        while k < n, b[k] != 0x3E { k += 1 }
                        return (j, min(n, k + 1))
                    }
                }
            }
            j += 1
        }
        return (n, n)
    }
}
