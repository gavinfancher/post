import Foundation

/// The ways a mailing list says you can leave it (RFC 2369 List-Unsubscribe, RFC 8058 one-click).
public struct UnsubscribeOptions: Hashable, Sendable {
    public var mailto: URL?
    public var web: URL?
    /// The sender supports a one-click POST, so post can unsubscribe without opening a page.
    public var oneClick: Bool

    public var isEmpty: Bool { mailto == nil && web == nil }

    private static let angle = NSRegularExpression("<([^>]+)>", [])

    public static func parse(header: String?, post: String?) -> UnsubscribeOptions? {
        guard let header, !header.trimmed.isEmpty else { return nil }
        var opts = UnsubscribeOptions(mailto: nil, web: nil, oneClick: false)
        for m in Self.angle.all(in: header) {
            guard let raw = m.group(1, in: header as NSString)?.trimmed, let url = URL(string: raw) else { continue }
            switch url.scheme?.lowercased() {
            case "mailto": if opts.mailto == nil { opts.mailto = url }
            case "https": if opts.web == nil { opts.web = url }
            case "http": if opts.web == nil { opts.web = url }
            default: break
            }
        }
        opts.oneClick = opts.web?.scheme == "https" && (post ?? "").lowercased().contains("list-unsubscribe=one-click")
        return opts.isEmpty ? nil : opts
    }

    /// Parts of a mailto: link: address, subject and body.
    public static func mailtoParts(_ url: URL) -> (to: String, subject: String, body: String) {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let to = (comps?.path ?? "").removingPercentEncoding ?? ""
        let subject = comps?.queryItems?.first { $0.name.lowercased() == "subject" }?.value ?? ""
        let body = comps?.queryItems?.first { $0.name.lowercased() == "body" }?.value ?? ""
        return (to, subject, body)
    }
}
