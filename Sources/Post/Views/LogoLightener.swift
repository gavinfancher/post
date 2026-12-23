import Foundation
import WebKit
import PostKit

/// Finds the black see-through logos in an email shown dark, and swaps in light ones (`DarkLogo`).
/// The page can't read pixels of a picture from another site, so post fetches the likely ones itself: only
/// small ones the page has already loaded, so never one you haven't allowed, and with no cookies.
@MainActor
enum LogoLightener {
    /// By address: the light version, or empty when there's nothing to change. In memory only.
    private static let known: NSCache<NSString, NSString> = {
        let c = NSCache<NSString, NSString>(); c.totalCostLimit = 8 * 1_048_576; return c
    }()

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 10
        return URLSession(configuration: c)
    }()

    private static let find = """
    return {agent: navigator.userAgent, images: Array.from(document.images).filter(e => {
      const r = e.getBoundingClientRect(), s = e.currentSrc || e.src;
      return e.naturalWidth >= 12 && e.naturalHeight >= 12 && r.height > 0 && r.height <= 240 && r.width <= 720
        && s.length < 3000000 && /^(https?:|data:image\\/)/i.test(s) && !/^data:image\\/jpe?g|\\.jpe?g($|[?#])/i.test(s);
    }).slice(0, 16).map(e => e.currentSrc || e.src)};
    """
    private static let swap = """
    for (const e of Array.from(document.images)) if ((e.currentSrc || e.src) === from) { e.removeAttribute('srcset'); e.src = to; }
    """

    static func run(_ web: WKWebView, allowRemote: Bool, isCurrent: @escaping @MainActor () -> Bool) async {
        guard let found = try? await web.callAsyncJavaScript(find, arguments: [:], in: nil, contentWorld: .defaultClient) as? [String: Any],
              let images = found["images"] as? [String] else { return }
        let agent = found["agent"] as? String
        for src in Set(images) {
            guard isCurrent(), !Task.isCancelled else { return }
            let isRemote = !src.lowercased().hasPrefix("data:")
            if isRemote, !allowRemote { continue }
            var light = known.object(forKey: src as NSString) as String?
            if light == nil {
                guard let data = await bytes(src, agent: agent) else { continue }
                let png = await Task.detached(priority: .userInitiated) { DarkLogo.lightened(data) }.value
                let made = png.map { "data:image/png;base64," + $0.base64EncodedString() } ?? ""
                known.setObject(made as NSString, forKey: src as NSString, cost: made.utf8.count + src.utf8.count)
                light = made
            }
            guard let light, !light.isEmpty, isCurrent(), !Task.isCancelled else { continue }
            _ = try? await web.callAsyncJavaScript(swap, arguments: ["from": src, "to": light], in: nil, contentWorld: .defaultClient)
        }
    }

    private static func bytes(_ src: String, agent: String?) async -> Data? {
        if src.lowercased().hasPrefix("data:") {
            return src.firstIndex(of: ",").flatMap { Data(base64Encoded: String(src[src.index(after: $0)...]), options: .ignoreUnknownCharacters) }
        }
        guard let url = URL(string: src) else { return nil }
        var r = URLRequest(url: url)
        r.setValue("image/*", forHTTPHeaderField: "Accept")
        if let agent { r.setValue(agent, forHTTPHeaderField: "User-Agent") } // the same as the page's own request
        guard let (data, res) = try? await session.data(for: r), (res as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
