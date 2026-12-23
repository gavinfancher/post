import Foundation

/// One mailbox: an optional display name and an address.
public struct MailAddress: Hashable, Codable, Sendable, Identifiable {
    public var name: String?
    public var email: String

    public init(name: String? = nil, email: String) {
        self.name = name.map(HeaderCoding.oneLine)?.nonEmpty
        self.email = HeaderCoding.oneLine(email).trimmed
    }

    public var id: String { email.lowercased() }

    /// The name if there is one, else the address.
    public var displayName: String { name ?? email }

    /// A first name for compact lists ("Sam" from "Sam Rivera", "priya" from priya@…).
    public var shortName: String {
        if let n = name {
            if n.contains(","), let last = n.split(separator: ",").last { // "Rivera, Sam"
                return String(last).trimmed.split(separator: " ").first.map(String.init) ?? n
            }
            return n.split(separator: " ").first.map(String.init) ?? n
        }
        return email.split(separator: "@").first.map(String.init) ?? email
    }

    public var domain: String { email.split(separator: "@").last.map { String($0).lowercased() } ?? "" }

    /// For a header: `"Name" <a@b.c>`, with the name encoded if it isn't ASCII.
    public var formatted: String {
        let email = HeaderCoding.oneLine(self.email)
        guard let n = name.map(HeaderCoding.oneLine)?.nonEmpty else { return email }
        if n.utf8.count > HeaderCoding.longest || n.unicodeScalars.contains(where: { !$0.isASCII }) {
            return "\(HeaderCoding.encode(n)) <\(email)>"
        }
        return "\(Self.quoted(n)) <\(email)>"
    }

    /// For an address field, where it's read back with `parseList`: like `readable`, with the name in
    /// quotes if it needs them, so a comma in it doesn't make it two addresses.
    public var typed: String { name.map { "\(Self.quoted($0)) <\(email)>" } ?? email }

    private static func quoted(_ n: String) -> String {
        guard n.rangeOfCharacter(from: CharacterSet(charactersIn: "()<>[]:;@\\,.\"")) != nil else { return n }
        return "\"\(n.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
    }

    /// For people: `Name <a@b.c>`.
    public var readable: String { name.map { "\($0) <\(email)>" } ?? email }

    /// Does the display name claim to be a different address than the real one? ("paypal@x.com" <evil@y.com>)
    public var nameHidesOtherAddress: Bool {
        guard let n = name, n.contains("@") else { return false }
        let claimed = n.trimmingCharacters(in: CharacterSet(charactersIn: "\"' <>")).lowercased()
        return claimed.contains("@") && claimed != email.lowercased()
    }

    public var isValid: Bool {
        let parts = email.split(separator: "@")
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !email.contains(" ")
    }

    /// Where a header's quoted strings and (comments) are, so nothing inside them is taken for an address.
    /// Brackets that never close are ordinary characters: people do type `Sam :( <sam@x.com>`.
    private struct Scan {
        let chars: [Character]
        private(set) var isPlain: [Bool]

        /// One pass each way: a header of nothing but brackets mustn't take minutes.
        init(_ s: String) {
            chars = Array(s)
            isPlain = Array(repeating: true, count: chars.count)
            var close = [Int](repeating: -1, count: chars.count) // where the bracket or quote opened here closes
            var opens: [Int] = [], lastQuote = -1, i = 0
            while i < chars.count {
                switch chars[i] {
                case "\\": i += 1 // the next character is just itself
                case "(": opens.append(i)
                case ")": if let o = opens.popLast() { close[o] = i }
                case "\"":
                    if lastQuote >= 0 { close[lastQuote] = i }
                    lastQuote = i
                default: break
                }
                i += 1
            }
            i = 0
            while i < chars.count {
                if close[i] > i {
                    for k in i...close[i] { isPlain[k] = false }
                    i = close[i]
                }
                i += 1
            }
        }

        func last(_ c: Character, before end: Int) -> Int? { chars[..<end].indices.last { isPlain[$0] && chars[$0] == c } }
    }

    /// One address from `Name <a@b.c>`, `"Last, First" <a@b.c>` or `a@b.c`. The address is read from the
    /// header as sent, never from a comment, a quoted name or an encoded word: those are the sender's to
    /// fill with someone else's address.
    public static func parse(_ raw: String) -> MailAddress? {
        let s = HeaderCoding.oneLine(raw).trimmed
        guard !s.isEmpty else { return nil }
        let scan = Scan(s)
        if let close = scan.last(">", before: scan.chars.count), let open = scan.last("<", before: close) {
            let email = String(scan.chars[(open + 1)..<close]).trimmed
            guard !email.isEmpty else { return nil }
            return MailAddress(name: name(String(scan.chars[..<open])), email: email)
        }
        // a@b.c (Comment)
        var email = s
        var comment: String?
        if let p = s.firstIndex(of: "(") {
            let rest = s[s.index(after: p)...]
            comment = name(String(rest.lastIndex(of: ")").map { rest[..<$0] } ?? rest))
            email = String(s[..<p]).trimmed
        }
        return MailAddress(name: comment, email: email.trimmingCharacters(in: CharacterSet(charactersIn: "<>")))
    }

    private static func name(_ raw: String) -> String {
        func unquoted(_ t: String) -> String {
            guard t.count >= 2, t.hasPrefix("\""), t.hasSuffix("\"") else { return t }
            var out = "", escaped = false
            for c in t.dropFirst().dropLast() {
                if c == "\\", !escaped { escaped = true; continue }
                out.append(c); escaped = false
            }
            return out
        }
        return unquoted(HeaderCoding.decode(unquoted(raw.trimmed)).trimmed)
    }

    /// A header's list of addresses, split on commas and semicolons outside quotes, comments and brackets.
    public static func parseList(_ raw: String?) -> [MailAddress] {
        guard let raw, !raw.trimmed.isEmpty else { return [] }
        let scan = Scan(raw)
        var parts: [String] = []
        var cur = ""
        var angle = 0
        // `Team: a@x.com, b@x.com;` is a group: where its name ends, once a `;` shows it was one.
        var group: (part: Int, length: Int)?
        for (i, ch) in scan.chars.enumerated() {
            if scan.isPlain[i] {
                if ch == "<" { angle += 1 }
                if ch == ">" { angle = max(0, angle - 1) }
                if ch == ":", angle == 0, group == nil { group = (parts.count, cur.count + 1) }
                if ch == ";", angle == 0, let g = group {
                    if g.part == parts.count { cur = String(cur.dropFirst(g.length)) }
                    else { parts[g.part] = String(parts[g.part].dropFirst(g.length)) }
                    group = nil
                }
                if ch == "," || ch == ";", angle == 0 { parts.append(cur); cur = ""; continue }
            }
            cur.append(ch)
        }
        parts.append(cur)
        return parts.compactMap { parse($0) }.filter { $0.email.contains("@") }
    }
}
