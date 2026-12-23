import Foundation
import ImageIO
import CoreGraphics

/// Black logos on a see-through background can't be seen in dark mail. This finds them by their pixels and
/// lightens just the black: an orange mark beside black lettering stays orange.
public enum DarkLogo {
    static let maxPixels = 4_000_000

    /// The picture as a PNG with its black parts made light, or nil when it isn't that kind of logo:
    /// photos, anything with a solid background, and logos that can be seen already.
    public static func lightened(_ data: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) == 1,
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= maxPixels, h <= maxPixels, w * h <= maxPixels,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let raw = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)

        func color(_ i: Int) -> DarkColors.RGBA {
            let a = Double(p[i + 3])
            return .init(r: min(1, Double(p[i]) / a), g: min(1, Double(p[i + 1]) / a), b: min(1, Double(p[i + 2]) / a))
        }
        func isDark(_ c: DarkColors.RGBA) -> Bool { max(c.r, c.g, c.b) < 0.43 && c.luminance < 0.05 }

        var clear = 0, seen = 0, dark = 0, light = 0, mid = 0
        var levels = [Int](repeating: 0, count: 256)
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            guard p[i + 3] > 25 else { clear += 1; continue }
            guard p[i + 3] > 200 else { continue } // soft edges say little about the shape's color
            seen += 1
            let c = color(i), hi = max(c.r, c.g, c.b), lo = min(c.r, c.g, c.b)
            if isDark(c) { dark += 1; levels[Int(hi * 255)] += 1 }
            else if lo > 0.78 { light += 1 }
            else if hi - lo < 0.15 { mid += 1 }
        }
        guard seen > 0, clear * 10 >= w * h,         // see-through around it
              dark * 100 >= seen * 15,               // a good part of it is black
              light * 20 <= seen, mid * 10 <= seen   // no light part the black sits on, no shading
        else { return nil }
        // Drawn, not photographed: nearly all the black is one or two flat colors.
        let flat = (0..<224).map { levels[$0..<($0 + 32)].reduce(0, +) }.max() ?? 0
        guard flat * 10 >= dark * 8 else { return nil }

        for i in stride(from: 0, to: w * h * 4, by: 4) where p[i + 3] > 0 {
            let c = color(i)
            guard isDark(c) else { continue }
            let (hue, s, l) = c.hsl, n = DarkColors.RGBA(h: hue, s: s, l: min(0.94, 1 - l)), a = Double(p[i + 3])
            p[i] = UInt8((n.r * a).rounded()); p[i + 1] = UInt8((n.g * a).rounded()); p[i + 2] = UInt8((n.b * a).rounded())
        }
        let out = NSMutableData()
        guard let made = ctx.makeImage(), let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, made, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
