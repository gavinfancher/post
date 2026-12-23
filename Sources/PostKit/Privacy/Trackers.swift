import Foundation

/// Known email-tracking hosts and the shapes of tracking pixels. Not exhaustive: it backs up the main
/// defence, which is that nothing remote loads until you ask.
public enum Trackers {
    /// Hosts (and their subdomains) that serve open-tracking pixels or click redirects.
    public static let hosts: [String] = [
        "list-manage.com", "mailchimp.com", "mailchi.mp", "sendgrid.net", "sendgrid.com", "mandrillapp.com",
        "mailgun.org", "mailgun.net", "mailjet.com", "sparkpostmail.com", "spgo.io", "hubspot.com",
        "hubspotemail.net", "hubspotlinks.com", "hs-analytics.net", "hsms06.com", "pardot.com", "exacttarget.com",
        "exct.net", "rs6.net", "createsend.com", "createsend1.com", "cmail19.com", "cmail20.com",
        "customeriomail.com", "customer.io", "intercom.io", "intercom-mail.com", "intercomcdn.com",
        "mixpanel.com", "google-analytics.com", "doubleclick.net", "mailtrack.io", "mixmax.com",
        "yesware.com", "bananatag.com", "streak.com", "superhuman.com", "getnotify.com", "mailstat.us",
        "awstrack.me", "pstmrk.it", "emltrk.com", "returnpath.net", "salesloft.com", "outreach.io",
        "mailbutler.io", "cirrusinsight.com", "klclick.com", "klclick1.com", "klaviyomail.com",
        "braze.com", "appboy.com", "iterable.com", "links.iterable.com", "mktoweb.com", "mkto-",
        "constantcontact.com", "click.email.", "trk.", "track.", "tracking.", "pixel.", "open.",
        "convertkit-mail.com", "ck.page", "substackcdn.com/open", "beehiiv.com/open", "mlsend.com",
        "sendibt3.com", "sendinblue.com", "brevo.com", "omnisend.com", "activehosted.com",
        "acemlna.com", "acemlnb.com", "e.customeriomail.com", "mailerlite.com", "tinyletter.com",
    ]

    private static let pathPattern = NSRegularExpression(
        "(/wf/open|/track/open|/e/o/|/o/|/open\\.php|/open\\.aspx|/open/|/opened|/pixel|/beacon|/o\\.gif|/t\\.gif|/1x1|/spacer\\.gif\\?|[?&](open|opened)=)",
        [.caseInsensitive]
    )

    /// The tracking host a URL belongs to, if it's a known one.
    public static func knownHost(_ url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let full = host + url.path.lowercased()
        for h in hosts {
            if h.hasSuffix(".") || h.hasSuffix("-") {
                if host.hasPrefix(h) || host.contains("." + h) { return host }
            } else if h.contains("/") {
                if full.contains(h) { return host }
            } else if host == h || host.hasSuffix("." + h) {
                return host
            }
        }
        return nil
    }

    /// Is this `<img>` a tracking pixel? Looks at the host, the path and whether it's tiny or hidden.
    static func isPixel(width: String?, height: String?, style: String?, url: URL) -> Bool {
        if knownHost(url) != nil { return true }
        let w = width.flatMap { Int($0.replacingOccurrences(of: "px", with: "").trimmed) }
        let h = height.flatMap { Int($0.replacingOccurrences(of: "px", with: "").trimmed) }
        if let w, let h, w <= 2, h <= 2 { return true }
        let style = (style ?? "").lowercased().replacingOccurrences(of: " ", with: "")
        if style.contains("display:none") || style.contains("visibility:hidden") || style.contains("opacity:0;")
            || style.hasSuffix("opacity:0") { return true }
        if (style.contains("width:1px") || style.contains("width:0")) && (style.contains("height:1px") || style.contains("height:0")) {
            return true
        }
        let s = url.absoluteString
        return pathPattern.first(in: s) != nil
    }
}

/// Cleans links before they're shown or opened: unwraps redirect wrappers and drops tracking parameters.
public enum LinkCleaner {
    static let exactParams: Set<String> = [
        "fbclid", "gclid", "dclid", "gclsrc", "msclkid", "yclid", "igshid", "twclid", "ttclid", "li_fat_id",
        "mc_cid", "mc_eid", "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp", "hsctatracking", "mkt_tok",
        "oly_anon_id", "oly_enc_id", "vero_id", "vero_conv", "wickedid", "_openstat", "rb_clickid", "s_cid",
        "ss_email_id", "ref_src", "ref_url", "trk", "trkcampaign", "trkinfo", "sc_campaign", "sc_channel",
        "sc_content", "sc_medium", "sc_outcome", "sc_geo", "sc_country", "ml_subscriber", "ml_subscriber_hash",
        "ck_subscriber_id", "_kx", "spm", "si", "ncid", "cmpid", "elqtrackid", "elqtrack", "eloqua",
        "ga_source", "ga_medium", "ga_campaign", "ga_content", "ga_term", "_branch_match_id", "mbid",
        // LinkedIn's email links
        "lipi", "midtoken", "midsig", "trkemail", "otptoken", "eid", "loid", "lgcta", "lgtemp", "trackingid", "refid",
    ]
    static let prefixes = ["utm_", "hsa_", "pk_", "mtm_", "matomo_", "stm_", "itm_", "__s"]

    /// A clean version of a link: unwrapped, with tracking parameters removed. Links that aren't web links
    /// (mailto:, tel:) come back as they were.
    public static func clean(_ url: URL) -> URL {
        let u = unwrap(url) ?? url
        guard let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var comps = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u }
        // LinkedIn routes email links through /comm/… (the same page, counted): go to the page itself.
        if let h = comps.host?.lowercased(), h == "linkedin.com" || h.hasSuffix(".linkedin.com"), comps.path.hasPrefix("/comm/") {
            comps.path = String(comps.path.dropFirst("/comm".count))
        }
        if let items = comps.queryItems {
            let kept = items.filter { !isTracking($0.name) }
            comps.queryItems = kept.isEmpty ? nil : kept
        }
        // Some senders put utm_ parameters in the fragment (#utm_source=…).
        if let frag = comps.fragment, frag.lowercased().contains("utm_") { comps.fragment = nil }
        return comps.url ?? u
    }

    static func isTracking(_ name: String) -> Bool {
        let n = name.lowercased()
        return exactParams.contains(n) || prefixes.contains { n.hasPrefix($0) }
    }

    public static func isWeb(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased() ?? "") && !(url.host ?? "").isEmpty }

    /// Follows well-known redirect wrappers, whose real destination is right there in the query.
    public static func unwrap(_ url: URL) -> URL? {
        guard let host = url.host?.lowercased(), let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        func q(_ name: String) -> URL? {
            comps.queryItems?.first { $0.name == name }?.value.flatMap(URL.init(string:)).flatMap { $0.scheme == nil ? nil : $0 }
        }
        var inner: URL?
        if (host == "google.com" || host.hasSuffix(".google.com")) && url.path == "/url" { inner = q("q") ?? q("url") }
        else if host.hasSuffix("safelinks.protection.outlook.com") { inner = q("url") }
        else if (host == "l.facebook.com" || host == "lm.facebook.com") && url.path == "/l.php" { inner = q("u") }
        else if host == "out.reddit.com" { inner = q("url") }
        else if host.hasSuffix("youtube.com") && url.path == "/redirect" { inner = q("q") }
        else if host == "l.instagram.com" { inner = q("u") }
        else if host == "slack-redir.net" { inner = q("url") }
        else if host == "href.li" { inner = URL(string: String(url.absoluteString.drop { $0 != "?" }.dropFirst())) }
        // Only another web page: a wrapper can carry anything, and `file:` or `smb:` would open on this Mac.
        guard let found = inner, isWeb(found) else { return nil }
        return unwrap(found) ?? found
    }

    /// The host without "www.", for showing and comparing.
    public static func displayHost(_ url: URL) -> String {
        let h = url.host?.lowercased() ?? ""
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    private static let urlish = NSRegularExpression("^(https?://)?(www\\.)?(([a-z0-9-]+\\.)+[a-z]{2,})(:[0-9]+)?(/\\S*)?$", [.caseInsensitive])

    /// If a link's text looks like an address ("paypal.com/login") but the link goes to a different site,
    /// that's the classic phishing shape. Returns the domain the text claims, when it doesn't match.
    public static func claimedHostMismatch(text: String, url: URL) -> String? {
        let t = text.trimmed
        guard t.count < 300, let m = urlish.first(in: t), let claimed = m.group(3, in: t as NSString)?.lowercased() else { return nil }
        let real = displayHost(url)
        guard !real.isEmpty else { return nil }
        return site(claimed) == site(real) ? nil : claimed
    }

    /// The registrable part of a host, roughly: the last two labels, or three for "co.uk"-style suffixes.
    public static func site(_ host: String) -> String {
        let labels = host.lowercased().split(separator: ".")
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        let sld = labels[labels.count - 2]
        let tld = labels[labels.count - 1]
        let n = (tld.count == 2 && ["co", "com", "org", "net", "ac", "gov", "edu", "ne", "or"].contains(String(sld))) ? 3 : 2
        return labels.suffix(n).joined(separator: ".")
    }
}
