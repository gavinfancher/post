import Foundation

/// RFC 2047 "encoded words" (`=?UTF-8?B?...?=`), used for non-ASCII text in headers.
public enum HeaderCoding {
    private static let word = NSRegularExpression("=\\?([^?\\s]+)\\?([BbQq])\\?([^?\\s]*)\\?=", [])
    private static let gap = NSRegularExpression("(\\?=)\\s+(=\\?)", [])

    public static func decode(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        // Whitespace between two encoded words is not part of the text.
        let joined = gap.replace(in: s, with: "$1$2")
        let ns = joined as NSString
        var out = "", end = 0
        // Neighbors in the same charset are decoded together: some senders split a letter between two words.
        var run = Data(), charset = ""
        func flush() {
            if !run.isEmpty { out += TextDecoding.decode(run, charset: charset) }
            run = Data()
        }
        for m in word.matches(in: joined, range: NSRange(location: 0, length: ns.length)) {
            let c = (m.group(1, in: ns) ?? "utf-8").components(separatedBy: "*")[0].lowercased()
            let text = m.group(3, in: ns) ?? ""
            if m.range.location > end || c != charset { flush() }
            out += ns.substring(with: NSRange(location: end, length: m.range.location - end))
            charset = c
            end = NSMaxRange(m.range)
            if m.group(2, in: ns)?.uppercased() == "Q" {
                run.append(qDecode(text))
            } else if let d = Data(base64Encoded: padded(text)) {
                run.append(d)
            } else {
                flush()
                out += ns.substring(with: m.range)
            }
        }
        flush()
        return out + ns.substring(from: end)
    }

    /// The text on one line, control characters gone. An encoded word can hide a line break, and one that
    /// reached a header post writes would start a header of the sender's choosing (a Bcc, say).
    public static func oneLine(_ s: String) -> String {
        func breaks(_ u: Unicode.Scalar) -> Bool { u.value < 0x20 || (0x7F...0x9F).contains(u.value) || u.value == 0x2028 || u.value == 0x2029 }
        guard s.unicodeScalars.contains(where: breaks) else { return s }
        return String(String.UnicodeScalarView(s.unicodeScalars.map { breaks($0) ? " " : $0 }))
            .split(separator: " ").joined(separator: " ")
    }

    static let longest = 800

    /// Message ids, one to a line when they're too long for one. An id too long for a line of its own is dropped.
    static func ids(_ text: String) -> String {
        let s = oneLine(text)
        guard s.utf8.count > longest else { return s }
        return s.split(separator: " ").filter { $0.utf8.count <= longest }.joined(separator: "\r\n ")
    }

    /// Encode a header value if it has anything but ASCII; ASCII is returned as it is (on one line).
    /// Very long text is encoded too, since a line of mail can't pass 998 characters.
    public static func encode(_ text: String) -> String {
        let s = oneLine(text)
        guard s.utf8.count > longest || s.unicodeScalars.contains(where: { !$0.isASCII }) else { return s }
        var words: [String] = []
        var chunk = ""
        for ch in s {
            if (chunk + String(ch)).utf8.count > 45 {
                words.append(chunk)
                chunk = ""
            }
            chunk.append(ch)
        }
        if !chunk.isEmpty { words.append(chunk) }
        return words.map { "=?UTF-8?B?\(Data($0.utf8).base64EncodedString())?=" }.joined(separator: "\r\n ")
    }

    private static func padded(_ s: String) -> String {
        let rem = s.count % 4
        return rem == 0 ? s : s + String(repeating: "=", count: 4 - rem)
    }

    private static func qDecode(_ s: String) -> Data {
        var out = Data()
        var bytes = Array(s.utf8)[...]
        while let b = bytes.popFirst() {
            if b == UInt8(ascii: "_") {
                out.append(UInt8(ascii: " "))
            } else if b == UInt8(ascii: "="), bytes.count >= 2,
                      let v = UInt8(String(decoding: bytes.prefix(2), as: UTF8.self), radix: 16) {
                out.append(v)
                bytes = bytes.dropFirst(2)
            } else {
                out.append(b)
            }
        }
        return out
    }
}
