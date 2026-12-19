import Foundation

/// One mailbox: an optional display name and an address.
public struct MailAddress: Hashable, Codable, Sendable, Identifiable {
    public var name: String?
    public var email: String

    public init(name: String? = nil, email: String) {
        self.name = name?.nonEmpty
        self.email = email.trimmed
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
        guard let n = name else { return email }
        if n.unicodeScalars.contains(where: { !$0.isASCII }) {
            return "\(HeaderCoding.encode(n)) <\(email)>"
        }
        let specials = CharacterSet(charactersIn: "()<>[]:;@\\,.\"")
        if n.rangeOfCharacter(from: specials) != nil {
            let escaped = n.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\" <\(email)>"
        }
        return "\(n) <\(email)>"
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

    /// One address from `Name <a@b.c>`, `"Last, First" <a@b.c>` or `a@b.c`.
    public static func parse(_ raw: String) -> MailAddress? {
        let s = HeaderCoding.decode(raw).trimmed
        guard !s.isEmpty else { return nil }
        if let open = s.lastIndex(of: "<"), let close = s.lastIndex(of: ">"), open < close {
            let email = String(s[s.index(after: open)..<close]).trimmed
            var name = String(s[..<open]).trimmed
            if name.hasPrefix("\""), name.hasSuffix("\""), name.count >= 2 {
                name = String(name.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
            }
            guard !email.isEmpty else { return nil }
            return MailAddress(name: name, email: email)
        }
        // a@b.c (Comment)
        var email = s
        var name: String?
        if let p = s.firstIndex(of: "("), let q = s.lastIndex(of: ")"), p < q {
            name = String(s[s.index(after: p)..<q])
            email = String(s[..<p]).trimmed
        }
        return MailAddress(name: name, email: email.trimmingCharacters(in: CharacterSet(charactersIn: "<>")))
    }

    /// A header's list of addresses, split on commas and semicolons outside quotes and brackets.
    public static func parseList(_ raw: String?) -> [MailAddress] {
        guard let raw, !raw.trimmed.isEmpty else { return [] }
        var parts: [String] = []
        var cur = ""
        var inQuote = false
        var angle = 0
        var prev: Character = " "
        for ch in raw {
            if ch == "\"" && prev != "\\" { inQuote.toggle() }
            if !inQuote {
                if ch == "<" { angle += 1 }
                if ch == ">" { angle = max(0, angle - 1) }
            }
            if (ch == "," || ch == ";") && !inQuote && angle == 0 {
                parts.append(cur)
                cur = ""
            } else {
                cur.append(ch)
            }
            prev = ch
        }
        parts.append(cur)
        return parts.compactMap { parse($0) }.filter { $0.email.contains("@") }
    }
}
