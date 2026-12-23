import Foundation

/// RFC 2047 "encoded words" (`=?UTF-8?B?...?=`), used for non-ASCII text in headers.
public enum HeaderCoding {
    private static let word = NSRegularExpression("=\\?([^?\\s]+)\\?([BbQq])\\?([^?\\s]*)\\?=", [])
    private static let gap = NSRegularExpression("(\\?=)\\s+(=\\?)", [])

    public static func decode(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        // Whitespace between two encoded words is not part of the text.
        let joined = gap.replace(in: s, with: "$1$2")
        return word.replace(in: joined) { m, ns in
            let charset = m.group(1, in: ns) ?? "utf-8"
            let enc = (m.group(2, in: ns) ?? "B").uppercased()
            let text = m.group(3, in: ns) ?? ""
            let bytes: Data?
            if enc == "B" {
                bytes = Data(base64Encoded: padded(text))
            } else {
                bytes = qDecode(text)
            }
            guard let data = bytes else { return ns.substring(with: m.range) }
            return TextDecoding.decode(data, charset: charset.components(separatedBy: "*").first)
        }
    }

    /// The text on one line, control characters gone. An encoded word can hide a line break, and one that
    /// reached a header post writes would start a header of the sender's choosing (a Bcc, say).
    public static func oneLine(_ s: String) -> String {
        func breaks(_ u: Unicode.Scalar) -> Bool { u.value < 0x20 || (0x7F...0x9F).contains(u.value) || u.value == 0x2028 || u.value == 0x2029 }
        guard s.unicodeScalars.contains(where: breaks) else { return s }
        return String(String.UnicodeScalarView(s.unicodeScalars.map { breaks($0) ? " " : $0 }))
            .split(separator: " ").joined(separator: " ")
    }

    /// Encode a header value if it has anything but ASCII; ASCII is returned as it is (on one line).
    public static func encode(_ text: String) -> String {
        let s = oneLine(text)
        guard s.unicodeScalars.contains(where: { !$0.isASCII }) else { return s }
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
