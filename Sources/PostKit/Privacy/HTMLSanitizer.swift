import Foundation

/// A link in a message, as found and as it will be opened.
public struct LinkRef: Hashable, Sendable {
    /// Where the link really goes, after cleaning.
    public var url: URL?
    /// The href as the sender wrote it.
    public var original: String
    /// The link's visible text.
    public var text: String
    /// The text names one site and the link goes to another.
    public var claimedHost: String?
    /// The link passes through a click tracker before the real destination.
    public var trackerHost: String?

    public var isSuspicious: Bool { claimedHost != nil }
}

public struct TrackerHit: Hashable, Sendable {
    public var host: String
}

public struct SanitizeOptions: Sendable {
    public var allowRemote: Bool
    public var blockTrackers: Bool
    public var cleanLinks: Bool
    /// `cid:` → `data:` URI, for images that came with the message.
    public var inlineImages: [String: String]
    /// Turns the mail's own colors dark.
    var darken: DarkColors?

    public init(allowRemote: Bool = false, blockTrackers: Bool = true, cleanLinks: Bool = true, inlineImages: [String: String] = [:]) {
        self.allowRemote = allowRemote; self.blockTrackers = blockTrackers; self.cleanLinks = cleanLinks
        self.inlineImages = inlineImages
    }
}

public struct SanitizedHTML: Sendable {
    public var html: String
    public var links: [LinkRef]
    /// It holds an earlier message quoted the way mail apps mark it (gmail_quote, blockquote type=cite, …).
    public var hasQuotedText = false
    /// Remote images and backgrounds that were not loaded.
    public var blockedRemote: Int
    public var trackers: [TrackerHit]
}

/// Makes an email's HTML safe to show. One of three layers: the web view also runs with JavaScript off,
/// a Content-Security-Policy and a content blocker, so a miss here still can't phone home.
///
/// It works on tokens, not text patterns: the mail is tokenized the way WebKit reads it, then rebuilt
/// from an allowlist. Tags not on the list lose their tag (their text stays); dangerous ones lose their
/// content too. Attributes not on the list are dropped, so `on*`, `ping`, `lowsrc`, `formaction` and
/// whatever comes next are gone by construction. URLs are judged after decoding, as the browser would
/// decode them (`&#106;avascript:`, `java\tscript:`, CSS `u\72l(`), and only http(s), mailto, cid and
/// data:image survive. Every link points at `post-link:N`, so the app sees each click first.
public enum HTMLSanitizer {
    static let allowedTags: Set<String> = [
        "a", "abbr", "address", "b", "bdi", "bdo", "big", "blockquote", "br", "caption", "center", "cite", "code",
        "col", "colgroup", "dd", "del", "details", "dfn", "div", "dl", "dt", "em", "figcaption", "figure", "font",
        "h1", "h2", "h3", "h4", "h5", "h6", "hr", "i", "img", "ins", "kbd", "li", "main", "mark", "ol", "p", "pre",
        "q", "s", "samp", "section", "article", "header", "footer", "nav", "aside", "small", "span", "strike",
        "strong", "sub", "summary", "sup", "table", "tbody", "td", "tfoot", "th", "thead", "time", "tr", "tt", "u",
        "ul", "var", "wbr", "label", "style",
    ]
    /// Gone with everything inside them.
    static let droppedWithContent: Set<String> = [
        "script", "iframe", "object", "embed", "applet", "frame", "frameset", "noframes", "noembed", "svg", "math",
        "template", "title", "textarea", "select", "canvas", "audio", "video", "xmp", "plaintext", "portal",
    ]
    static let voidTags: Set<String> = ["br", "hr", "img", "wbr", "col", "area", "base", "embed", "input", "link", "meta", "source", "track", "param", "keygen"]
    /// Not `name`: `<img name="body">` takes the place of `document.body`, which post measures the mail by.
    static let allowedAttrs: Set<String> = [
        "style", "class", "id", "align", "valign", "width", "height", "bgcolor", "color", "border", "cellpadding",
        "cellspacing", "colspan", "rowspan", "dir", "lang", "title", "alt", "face", "size", "nowrap", "span", "start",
        "type", "reversed", "headers", "scope", "abbr", "hspace", "vspace", "frame", "rules", "summary", "datetime",
        "role", "open", "data-post-blocked",
    ]
    static let quoteClasses = ["gmail_quote", "yahoo_quoted", "moz-cite-prefix"]
    static let quoteIds: Set<String> = ["divrplyfwdmsg", "appendonsend"]

    public static func sanitize(_ input: String, options: SanitizeOptions = SanitizeOptions()) -> SanitizedHTML {
        let tz = HTMLTokenizer(input)
        var out = ""
        out.reserveCapacity(input.utf8.count)
        var links: [LinkRef] = []
        var blocked = 0
        var trackers: [TrackerHit] = []
        var quoted = false

        var skip: (name: String, depth: Int)?
        var openLink: (index: Int, href: URL?, original: String, text: String)?
        var inStyle = false

        func closeLink() {
            guard let l = openLink else { return }
            let text = l.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            links[l.index].text = text
            links[l.index].claimedHost = l.href.flatMap { LinkCleaner.claimedHostMismatch(text: text, url: $0) }
            openLink = nil
        }

        for tok in tz.tokens() {
            if let sk = skip {
                switch tok {
                case .start(let name, _, let sc) where name == sk.name && !sc && !voidTags.contains(name):
                    skip = (sk.name, sk.depth + 1)
                case .end(let name) where name == sk.name:
                    skip = sk.depth <= 1 ? nil : (sk.name, sk.depth - 1)
                default: break
                }
                continue
            }
            switch tok {
            case .text(let r):
                let t = tz.string(r)
                out += t.contains("<") ? t.replacingOccurrences(of: "<", with: "&lt;") : t
                if openLink != nil, openLink!.text.count < 2_000 { openLink!.text += HTMLText.decodeEntities(t) }

            case .raw(let name, let r):
                if name == "style", inStyle {
                    let css = cleanCSS(tz.string(r), allowRemote: options.allowRemote, blocked: &blocked)
                    out += (options.darken?.css(css) ?? css)
                        .replacingOccurrences(of: "<", with: "\\3c ")
                }

            case .end(let name):
                if name == "style" {
                    if inStyle { out += "</style>"; inStyle = false }
                    continue
                }
                if name == "a" { closeLink() }
                if allowedTags.contains(name), !voidTags.contains(name) { out += "</\(name)>" }

            case .start(let name, let attrs, let selfClosing):
                if droppedWithContent.contains(name) {
                    // Raw-text ones end on their own (their content is one token); the rest nest.
                    if !HTMLTokenizer.rawText.contains(name), !selfClosing, !voidTags.contains(name) { skip = (name, 1) }
                    continue
                }
                if name == "style" { out += "<style>"; inStyle = true; continue }
                guard allowedTags.contains(name) else { continue }
                if name == "a" { closeLink() }

                var kept: [(String, String)] = []
                var values: [String: String] = [:]
                for a in attrs { values[a.name] = HTMLText.decodeEntities(a.value ?? "") }

                for a in attrs {
                    let v = values[a.name] ?? ""
                    if a.name == "style" {
                        let css = cleanCSS(v, allowRemote: options.allowRemote, blocked: &blocked)
                        kept.append(("style", options.darken?.css(css) ?? css))
                    } else if let dark = options.darken, a.name == "bgcolor" || a.name == "color" {
                        kept.append((a.name, dark.attribute(v, a.name == "color" ? .text : .background)))
                    } else if allowedAttrs.contains(a.name) || a.name.hasPrefix("aria-") {
                        kept.append((a.name, v))
                    }
                    if a.name == "class", quoteClasses.contains(where: { v.contains($0) }) { quoted = true }
                    if a.name == "id", quoteIds.contains(v.lowercased()) { quoted = true }
                    if a.name == "type", name == "blockquote", v.lowercased() == "cite" { quoted = true }
                }

                switch name {
                case "img":
                    guard let img = image(values, kept: kept, options: options, blocked: &blocked, trackers: &trackers) else { continue }
                    kept = img
                case "a":
                    kept.removeAll { $0.0 == "title" || $0.0 == "name" }
                    if let raw = values["href"], let url = safeURL(raw), ["http", "https", "mailto"].contains(url.scheme ?? "") {
                        let cleaned = options.cleanLinks ? LinkCleaner.clean(url) : url
                        let index = links.count
                        links.append(LinkRef(url: cleaned, original: raw.trimmed, text: "", claimedHost: nil,
                                             trackerHost: LinkCleaner.unwrap(url) == nil ? Trackers.knownHost(url) : nil))
                        openLink = (index, cleaned, raw, "")
                        kept.insert(("href", "post-link:\(index)"), at: 0)
                        kept.insert(("title", cleaned.absoluteString), at: 1)
                    }
                case "table", "td", "th", "tr", "tbody", "thead", "tfoot":
                    if let raw = values["background"] {
                        if let url = safeURL(raw), url.scheme == "http" || url.scheme == "https" {
                            if options.allowRemote { kept.append(("background", url.absoluteString)) } else { blocked += 1 }
                        }
                    }
                default: break
                }

                out += "<" + name
                for (k, v) in kept { out += " \(k)=\"\(HTMLText.escape(v))\"" }
                out += ">"
            }
        }
        closeLink()
        if inStyle { out += "</style>" }
        return SanitizedHTML(html: out, links: links, hasQuotedText: quoted, blockedRemote: blocked, trackers: trackers)
    }

    /// An `<img>`'s attributes after deciding about its source; nil drops the image (a blocked tracker).
    private static func image(_ values: [String: String], kept: [(String, String)], options: SanitizeOptions,
                              blocked: inout Int, trackers: inout [TrackerHit]) -> [(String, String)]? {
        var kept = kept
        guard let raw = values["src"] else { return kept }
        let src = stripped(raw)
        let lower = src.lowercased()
        if lower.hasPrefix("cid:") {
            let cid = String(src.dropFirst(4)).trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            if let data = options.inlineImages[cid] ?? options.inlineImages[cid.removingPercentEncoding ?? cid] {
                kept.insert(("src", data), at: 0)
            }
            return kept
        }
        if isInlineImage(src) {
            kept.insert(("src", src), at: 0)
            return kept
        }
        guard let url = safeURL(raw), url.scheme == "http" || url.scheme == "https" else { return kept }
        if Trackers.isPixel(width: values["width"], height: values["height"], style: values["style"], url: url) {
            trackers.append(TrackerHit(host: Trackers.knownHost(url) ?? url.host ?? "unknown"))
            if options.blockTrackers { return nil }
        }
        if options.allowRemote {
            kept.insert(("src", url.absoluteString), at: 0)
            if let set = values["srcset"], set.split(separator: ",").allSatisfy({ safeURL(String($0).trimmed.split(separator: " ").first.map(String.init) ?? "").map { $0.scheme == "https" || $0.scheme == "http" } ?? false }) {
                kept.append(("srcset", set))
            }
            return kept
        }
        blocked += 1
        kept.insert(("data-post-blocked", "1"), at: 0)
        return kept
    }

    private static let inlineImage = NSRegularExpression("^data:image/(png|gif|jpe?g|webp|bmp|avif);base64,[A-Za-z0-9+/=\\s]*$", [.caseInsensitive])

    /// A `data:` image post will show: base64 of a raster format, nothing else in it (no SVG, which can carry markup).
    static func isInlineImage(_ s: String) -> Bool { inlineImage.first(in: s) != nil }

    /// A URL as the browser would read it: tabs and newlines removed anywhere, spaces and control
    /// characters trimmed, `//host` taken as https. nil when it won't parse.
    static func safeURL(_ raw: String) -> URL? {
        var s = stripped(raw)
        if s.hasPrefix("//") { s = "https:" + s }
        guard let u = URL(string: s) ?? URL(string: s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "") else { return nil }
        guard let scheme = u.scheme?.lowercased() else { return nil }
        if scheme != u.scheme { return URL(string: scheme + s.dropFirst(scheme.count)) }
        return u
    }

    private static func stripped(_ raw: String) -> String {
        let noBreaks = raw.unicodeScalars.filter { $0 != "\t" && $0 != "\n" && $0 != "\r" }
        return String(String.UnicodeScalarView(noBreaks)).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
    }

    // MARK: CSS

    /// Inline and `<style>` CSS: comments out, escapes of plain ASCII decoded (nobody escapes `url` but
    /// to hide it), then, unless remote content is allowed, `@import`, `url(…)` other than data: and
    /// quoted remote URLs (image-set) are removed and counted.
    static func cleanCSS(_ css: String, allowRemote: Bool, blocked: inout Int) -> String {
        var s = stripComments(css)
        if s.contains("\\") { s = decodeASCIIEscapes(s) }
        guard !allowRemote else { return s }
        let lower = s.lowercased()
        guard lower.contains("url(") || lower.contains("@import") || lower.contains("//") else { return s }
        // Removing one thing can join what was around it into another (`'` + `@import …;` + `//host`
        // leaves `'//host`), so repeat until a pass changes nothing. Each pass is linear; two is typical.
        var passes = 0
        while passes < 8 {
            let next = blockRemote(s, blocked: &blocked)
            passes += 1
            if next == s { break }
            s = next
        }
        return s
    }

    private static func stripComments(_ s: String) -> String {
        guard s.contains("/*") else { return s }
        var out = ""
        var rest = Substring(s)
        while let open = rest.range(of: "/*") {
            out += rest[..<open.lowerBound]
            guard let close = rest[open.upperBound...].range(of: "*/") else { return out }
            rest = rest[close.upperBound...]
        }
        return out + rest
    }

    private static func decodeASCIIEscapes(_ s: String) -> String {
        let u = Array(s.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        while i < u.count {
            guard u[i] == "\\", i + 1 < u.count else { out.append(u[i]); i += 1; continue }
            var j = i + 1
            var hex = ""
            while j < u.count, hex.count < 6, u[j].properties.isASCIIHexDigit { hex.unicodeScalars.append(u[j]); j += 1 }
            if !hex.isEmpty, let v = UInt32(hex, radix: 16), let c = Unicode.Scalar(v) {
                if j < u.count, u[j] == " " || u[j] == "\n" || u[j] == "\t" { j += 1 }
                // Only letters, digits and URL punctuation are decoded; anything else keeps its escape.
                if c.isASCII, c.properties.isAlphabetic || c.properties.numericType != nil || "():/@.-_".unicodeScalars.contains(c) {
                    out.append(c); i = j; continue
                }
            } else if hex.isEmpty, u[i + 1].isASCII, u[i + 1].properties.isAlphabetic {
                out.append(u[i + 1]); i += 2; continue
            }
            out.append(u[i]); i += 1
        }
        return String(out)
    }

    private static func blockRemote(_ s: String, blocked: inout Int) -> String {
        let u = Array(s.unicodeScalars)
        var out = String.UnicodeScalarView()
        out.reserveCapacity(u.count)
        var i = 0
        func at(_ k: Int, _ word: String) -> Bool {
            var k = k
            for c in word.unicodeScalars {
                guard k < u.count, Character(u[k]).lowercased() == String(c) else { return false }
                k += 1
            }
            return true
        }
        while i < u.count {
            if u[i] == "@", at(i, "@import") {
                var j = i
                while j < u.count, u[j] != ";" { j += 1 }
                blocked += 1
                i = j + 1
                continue
            }
            if (u[i] == "u" || u[i] == "U"), at(i, "url(") {
                var j = i + 4
                var quote: Unicode.Scalar?
                var inner = String.UnicodeScalarView()
                while j < u.count {
                    let c = u[j]
                    if c == "\\", j + 1 < u.count { inner.append(u[j + 1]); j += 2; continue }
                    if let q = quote {
                        if c == q { quote = nil } else if c == "\n" { break } else { inner.append(c) }
                    }
                    else if c == "\"" || c == "'" { quote = c }
                    else if c == ")" { break }
                    else { inner.append(c) }
                    j += 1
                }
                let target = String(inner).trimmingCharacters(in: .whitespaces).lowercased()
                // Only an embedded image with a clean body is kept; anything else in url() goes.
                if (target.hasPrefix("data:image/") && !target.contains(where: { $0.isWhitespace || $0 == "@" || $0 == "<" })) || target.hasPrefix("#") {
                    out.append(contentsOf: u[i..<min(u.count, j + 1)])
                } else {
                    blocked += 1
                    out.append(contentsOf: "none".unicodeScalars)
                }
                i = j + 1
                continue
            }
            if u[i] == "\"" || u[i] == "'" {
                // A quoted remote URL outside url(), as image-set() takes them. Strings are not skipped:
                // `url(` and `@import` are looked for inside them too, which costs nothing but safety.
                var j = i + 1
                while j < u.count, j - i < 16, u[j].properties.isWhitespace || u[j].value < 0x20 { j += 1 }
                let head = String(String.UnicodeScalarView(u[j..<min(u.count, j + 8)])).lowercased()
                if head.hasPrefix("http:") || head.hasPrefix("https:") || head.hasPrefix("//") {
                    let q = u[i]
                    var k = j
                    while k < u.count, u[k] != q, u[k] != "\n" { k += u[k] == "\\" ? 2 : 1 }
                    blocked += 1
                    out.append(contentsOf: "none".unicodeScalars) // no quotes left to misread on another pass
                    i = min(u.count, k + 1)
                    continue
                }
            }
            out.append(u[i])
            i += 1
        }
        return String(out)
    }
}
