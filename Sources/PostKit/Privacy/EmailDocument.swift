import Foundation

/// Builds the full HTML page a message is shown in: the sanitized body inside a page with a strict
/// Content-Security-Policy and post's own base styles.
public enum EmailDocument {
    public struct Options: Sendable {
        public var sanitize: SanitizeOptions
        /// See `Config.DarkMail`.
        public var dark: Config.DarkMail
        /// Hide the quoted earlier messages (gmail_quote, blockquote type=cite, "> " lines).
        public var hideQuotes: Bool
        /// post's own colors, for mail drawn in them.
        public var colors: Colors
        public init(sanitize: SanitizeOptions, dark: Config.DarkMail = .auto, hideQuotes: Bool = true, colors: Colors = .dark) {
            self.sanitize = sanitize; self.dark = dark; self.hideQuotes = hideQuotes; self.colors = colors
        }
    }

    /// The colors of post's theme, as CSS values.
    public struct Colors: Sendable, Equatable {
        public var background, text, muted, border, link, selection: String
        /// A dark theme. In a light one, designed mail is never darkened.
        public var dark: Bool
        public init(background: String, text: String, muted: String, border: String, link: String, selection: String, dark: Bool) {
            self.background = background; self.text = text; self.muted = muted; self.border = border
            self.link = link; self.selection = selection; self.dark = dark
        }
        public static let dark = Colors(background: "#161817", text: "#dcdcd8", muted: "#9fa39f", border: "#3a3e3b",
                                        link: "#ef8a73", selection: "#4a2a22", dark: true)
        /// Part of a render cache key.
        public var key: String { [background, text, link].joined() }
    }

    public struct Rendered: Sendable {
        public var html: String
        public var info: SanitizedHTML
        public var isPlain: Bool
        public var hasQuotedText: Bool
        /// Shown dark: mostly-text HTML in post's colors, or designed mail darkened.
        public var isDark: Bool = false
        /// The sender gave it backgrounds of its own: a newsletter or a receipt.
        public var isDesigned: Bool = false
    }

    public static func render(html: String?, text: String?, options: Options) -> Rendered {
        if let html, !html.trimmed.isEmpty {
            return renderHTML(html, options: options)
        }
        return renderPlain(text ?? "", options: options)
    }

    // MARK: HTML mail

    static func renderHTML(_ raw: String, options: Options) -> Rendered {
        // The sanitizer drops the mail's own <html>, <head> and <body> and keeps its <style> blocks
        // in place, so the whole document goes in as it came.
        var info = HTMLSanitizer.sanitize(raw, options: options.sanitize)
        let hasQuotes = info.hasQuotedText
        // Mostly-text mail (no backgrounds of its own) is drawn in post's colors, like plain text.
        // Designed mail is left as its sender made it, or its colors turned dark when you've asked for that.
        let designed = isDesigned(info.html)
        let native = options.dark != .off && !designed
        let darkened = options.dark == .always && designed && options.colors.dark
        if darkened {
            var sanitize = options.sanitize
            sanitize.darken = DarkColors(background: options.colors.background)
            info = HTMLSanitizer.sanitize(raw, options: sanitize)
        }
        let theme = native ? nativeCSS(options.colors) : darkened ? darkCSS(options.colors) : ""

        let page = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(csp(options.sanitize.allowRemote))">
        <meta name="color-scheme" content="\(native && options.colors.dark ? "dark" : "light")">
        <style>\(baseHTMLCSS)\(designed ? fullWidthCSS : "")\(theme)\(options.hideQuotes ? hideQuotesCSS : "")</style>
        </head><body><div class="post-mail">\(info.html)</div></body></html>
        """
        return Rendered(html: page, info: info, isPlain: false, hasQuotedText: hasQuotes, isDark: native || darkened, isDesigned: designed)
    }

    private static let designMarks = NSRegularExpression(
        #"bgcolor\s*=|\sbackground\s*=|background(-color|-image)?\s*:\s*(?!\s*(transparent|none|inherit|initial|#fff\b|#ffffff\b|white\b|rgb\(\s*255\s*,\s*255\s*,\s*255\s*\)))"#,
        [.caseInsensitive])

    /// Whether the sender gave the mail backgrounds of its own (other than plain white): a newsletter or
    /// a receipt, made to be seen in its colors. Text colors alone don't count; post overrides those.
    static func isDesigned(_ html: String) -> Bool { designMarks.first(in: html) != nil }

    // MARK: plain text

    private static let bareURL = NSRegularExpression("\\bhttps?://[^\\s<>\"']+[^\\s<>\"'.,;:!?)\\]]", [.caseInsensitive])

    static func renderPlain(_ text: String, options: Options) -> Rendered {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        // The trailing quote: an "On … wrote:" line (or the first "> " line) and everything after it,
        // as long as everything after it is quoted or blank.
        var cut = lines.count
        var i = lines.count - 1
        while i >= 0 {
            let l = lines[i].trimmed
            if l.hasPrefix(">") || l.isEmpty { cut = i; i -= 1; continue }
            if l.hasSuffix("wrote:") || l.hasPrefix("-----Original Message") || l.hasPrefix("---------- Forwarded") {
                if l.hasSuffix("wrote:") { cut = i }
            }
            break
        }
        // Only a real quote counts, not a message that just ends in blank lines.
        let tail = lines[cut...]
        let hasQuotes = tail.contains { $0.trimmed.hasPrefix(">") }
        if !hasQuotes { cut = lines.count }

        func html(_ part: ArraySlice<String>) -> String {
            let escaped = HTMLText.escape(part.joined(separator: "\n"))
            return bareURL.replace(in: escaped) { m, ns in
                let u = ns.substring(with: m.range)
                return "<a href=\"\(u)\">\(u)</a>"
            }
        }
        var bodyHTML = "<div class=\"plain\">\(html(lines[..<cut]).trimmed)</div>"
        if hasQuotes {
            bodyHTML += "<div class=\"plain quote gmail_quote\">\(html(lines[cut...]))</div>"
        }
        let info = HTMLSanitizer.sanitize(bodyHTML, options: options.sanitize)
        let page = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(csp(false))">
        <meta name="color-scheme" content="\(options.colors.dark ? "dark" : "light")">
        <style>\(plainCSS(options.colors))\(options.hideQuotes ? hideQuotesCSS : "")</style>
        </head><body>\(info.html)</body></html>
        """
        return Rendered(html: page, info: info, isPlain: true, hasQuotedText: hasQuotes)
    }

    // MARK: policy and styles

    /// Nothing loads but inline styles and embedded images, unless remote content is allowed for this message.
    public static func csp(_ allowRemote: Bool) -> String {
        let remote = allowRemote ? " https: http:" : ""
        return "default-src 'none'; img-src data: cid:\(remote); style-src 'unsafe-inline'\(remote); font-src data:\(remote); script-src 'none'; connect-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'"
    }

    static let baseHTMLCSS = """
    html,body{margin:0;padding:0;background:#ffffff;overscroll-behavior:none;}
    body{color:#1b1c1c;font:14px/1.5 -apple-system,system-ui,sans-serif;-webkit-font-smoothing:antialiased;}
    .post-mail{padding:20px 22px;overflow-wrap:break-word;}
    img{max-width:100%;}
    img:not([height]){height:auto;}
    img[height]{object-fit:cover;}
    td img[width],th img[width]{max-width:none;}
    img[data-post-blocked]{min-height:0;}
    pre{white-space:pre-wrap;}
    a{color:#c2492f;}
    """
    // No table rules here: `border-collapse:collapse` makes a table ignore its own padding and rounded
    // corners, and mail draws its boxes with tables.

    /// Designed mail whose outermost table is full width with a background goes to the edges, without
    /// post's white margin around it.
    static let fullWidthCSS = [
        "[bgcolor]", "[style*=\"background\" i]", ">tbody>tr:only-child>td:only-child[bgcolor]",
        ">tbody>tr:only-child>td:only-child[style*=\"background\" i]",
    ].map { ".post-mail:has(>table[width=\"100%\"]\($0))" }.joined(separator: ",") + "{padding:0;}"

    /// Mostly-text HTML mail in post's colors, the same as plain-text mail.
    static func nativeCSS(_ c: Colors) -> String { """
    html,body{background:\(c.background) !important;}
    body{color:\(c.text) !important;line-height:1.6;}
    .post-mail{padding:2px 2px 6px;}
    .post-mail *{color:inherit !important;background-color:transparent !important;border-color:\(c.border) !important;}
    .post-mail a,.post-mail a *{color:\(c.link) !important;text-decoration:none;}
    .post-mail a:hover{text-decoration:underline;}
    hr{border:0;border-top:1px solid \(c.border) !important;}
    blockquote{color:\(c.muted) !important;}
    ::selection{background:\(c.selection);}
    """ }

    /// The defaults under designed mail shown dark; its own colors are rewritten by `DarkColors`.
    static func darkCSS(_ c: Colors) -> String { """
    html,body{background:\(c.background);}
    body{color:#ebebeb;}
    a{color:\(c.link);}
    ::selection{background:\(c.selection);}
    """ }

    static let hideQuotesCSS = """
    .gmail_quote,.yahoo_quoted,blockquote[type="cite"],.moz-cite-prefix,#divRplyFwdMsg,#divRplyFwdMsg ~ *,#appendonsend ~ *{display:none !important;}
    """

    static func plainCSS(_ c: Colors) -> String { """
    html,body{margin:0;padding:0;background:\(c.background);}
    body{color:\(c.text);font:14px/1.65 -apple-system,system-ui,sans-serif;-webkit-font-smoothing:antialiased;padding:2px 2px 6px;}
    .plain{white-space:pre-wrap;overflow-wrap:anywhere;}
    .quote{color:\(c.muted);margin-top:14px;}
    a{color:\(c.link);text-decoration:none;}
    a:hover{text-decoration:underline;}
    ::selection{background:\(c.selection);}
    """ }
}
