import Foundation

/// Plain-text mail, ready for native text views: links found with NSDataDetector, cleaned, and kept as
/// `LinkRef`s so clicks go through the same checks as HTML links. No web view needed.
public struct PlainBody: Sendable {
    public var main: AttributedString
    /// The trailing quote ("On … wrote:" and the `>` lines), shown on request.
    public var quote: AttributedString?
    /// Cleaned URL string → the link as found.
    public var links: [String: LinkRef]
    public var truncated: Bool
}

public enum PlainText {
    /// Long enough for any real message; beyond this (a pasted log) it's cut and "Show original" has the rest.
    public static let limit = 200_000

    public static func render(_ text: String, cleanLinks: Bool) -> PlainBody {
        var t = text.replacingOccurrences(of: "\r\n", with: "\n")
        let truncated = t.count > limit
        if truncated { t = String(t.prefix(limit)) }
        let (main, quote) = splitQuote(t)
        var links: [String: LinkRef] = [:]
        let a = attributed(main, cleanLinks: cleanLinks, links: &links)
        let q = quote.map { attributed($0, cleanLinks: cleanLinks, links: &links) }
        return PlainBody(main: a, quote: q, links: links, truncated: truncated)
    }

    /// Splits off a trailing quote: an "On … wrote:" line (or the first `>` line) and everything after
    /// it, if everything after it is quoted or blank.
    public static func splitQuote(_ t: String) -> (String, String?) {
        let lines = t.components(separatedBy: "\n")
        var cut = lines.count
        var i = lines.count - 1
        while i >= 0 {
            let l = lines[i].trimmingCharacters(in: .whitespaces)
            if l.hasPrefix(">") || l.isEmpty { cut = i; i -= 1; continue }
            if l.hasSuffix("wrote:") { cut = i }
            break
        }
        guard lines[cut...].contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }) else {
            return (t.trimmingCharacters(in: .whitespacesAndNewlines), nil)
        }
        return (lines[..<cut].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
                lines[cut...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static let detector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func attributed(_ s: String, cleanLinks: Bool, links: inout [String: LinkRef]) -> AttributedString {
        var out = AttributedString(s)
        let ns = s as NSString
        for m in detector.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            guard let url = m.url, let r = Range(m.range, in: out) else { continue }
            let scheme = url.scheme?.lowercased() ?? ""
            guard ["http", "https", "mailto"].contains(scheme) else { continue }
            let cleaned = cleanLinks ? LinkCleaner.clean(url) : url
            out[r].link = cleaned
            let text = ns.substring(with: m.range)
            links[cleaned.absoluteString] = LinkRef(
                url: cleaned, original: url.absoluteString, text: text,
                claimedHost: LinkCleaner.claimedHostMismatch(text: text, url: cleaned),
                trackerHost: LinkCleaner.unwrap(url) == nil ? Trackers.knownHost(url) : nil)
        }
        return out
    }
}
