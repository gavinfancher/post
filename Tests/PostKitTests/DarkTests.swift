import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import PostKit

@Suite struct DarkColorsTests {
    let dark = DarkColors(background: "#161817")

    @Test func changesOnlyTheColors() {
        #expect(dark.css("background-color:#ffffff;padding:4px") == "background-color:#161817;padding:4px")
        #expect(dark.css("background:#DA3038") == "background:#da3038") // a brand's red stays that red
        #expect(dark.css("COLOR : white") == "COLOR : #ffffff")
        #expect(dark.css("color:inherit;background:none") == "color:inherit;background:none")
        // Class names, ids and pictures that look like colors aren't touched.
        for same in [".red{margin:0}#fff{margin:0}", "background-image:url(data:image/png;base64,white;color:red)",
                     "background:url('x;red.png') no-repeat", "font-family:'Black',Gold", "--color-x:red"] {
            #expect(dark.css(same) == same)
        }
        #expect(!dark.css("@media (max-width:600px){.a{color:#000}.b{background:linear-gradient(90deg,#fff,rgb(255,255,255))}}").contains("#000"))
        #expect(dark.css("background:linear-gradient(90deg,#fff,rgb(255 255 255 / 50%))") == "background:linear-gradient(90deg,#161817,rgba(22,24,23,0.500))")
        #expect(dark.attribute("ffffff", .background) == "#161817")
        #expect(dark.attribute("nonsense", .background) == "nonsense")
    }

    @Test func everyTextCanBeReadOnThePageAndGraysKeepTheirOrder() throws {
        var backgrounds: [DarkColors.RGBA] = [], texts: [DarkColors.RGBA] = []
        for r in stride(from: 0, through: 255, by: 51) { for g in stride(from: 0, through: 255, by: 51) { for b in stride(from: 0, through: 255, by: 51) {
            let c = DarkColors.RGBA(r: Double(r) / 255, g: Double(g) / 255, b: Double(b) / 255)
            backgrounds.append(dark.map(c, .background)); texts.append(dark.map(c, .text))
        } } }
        #expect(backgrounds.allSatisfy { $0.luminance <= DarkColors.brightestBackground })
        #expect(texts.allSatisfy { $0.luminance >= DarkColors.dimmestText })
        #expect(texts.allSatisfy { ($0.luminance + 0.05) / (dark.page.luminance + 0.05) >= 4.5 })
        let card = try #require(DarkColors.RGBA(css: "#f9fafb")), frame = try #require(DarkColors.RGBA(css: "#d1d5db"))
        #expect(dark.map(card, .background).luminance < dark.map(frame, .background).luminance)
    }

    @Test func hugeOrBrokenStylesStayQuick() {
        let start = Date()
        for s in ["color:" + String(repeating: "url(", count: 100_000), String(repeating: "color:'", count: 100_000),
                  String(repeating: "color:rgb(", count: 100_000), "color:#" + String(repeating: "f", count: 500_000)] { _ = dark.css(s) }
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test(arguments: HostileHTMLTests.attacks) func darkeningLetsNothingThrough(_ attack: String) {
        let page = "<div style=\"background:#eee\">" + attack + "</div>"
        func render(_ d: Config.DarkMail) -> String {
            EmailDocument.render(html: page, text: nil, options: .init(sanitize: SanitizeOptions(), dark: d)).info.html.lowercased()
        }
        let plain = render(.off), dark = render(.always)
        for s in ["<script", "http:", "https:", "@import", "url(", "javascript:", "<"] {
            #expect(dark.components(separatedBy: s).count == plain.components(separatedBy: s).count)
        }
    }
}

@Suite struct DarkLogoTests {
    /// Draws on a 100×40 see-through picture.
    static func png(_ draw: (CGContext) -> Void) -> Data {
        let c = CGContext(data: nil, width: 100, height: 40, bitsPerComponent: 8, bytesPerRow: 400, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(c)
        let out = NSMutableData(), d = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, c.makeImage()!, nil)
        CGImageDestinationFinalize(d)
        return out as Data
    }
    static func fill(_ c: CGContext, _ r: Double, _ g: Double, _ b: Double, _ rect: CGRect) {
        c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1)); c.fill(rect)
    }
    static func pixel(_ data: Data, _ x: Int, _ y: Int) -> [UInt8] {
        let i = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil)!
        let c = CGContext(data: nil, width: 100, height: 40, bitsPerComponent: 8, bytesPerRow: 400, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: 100, height: 40))
        let p = c.data!.bindMemory(to: UInt8.self, capacity: 16_000), o = y * 400 + x * 4
        return (0..<4).map { p[o + $0] }
    }
    let mark = CGRect(x: 10, y: 10, width: 20, height: 20), word = CGRect(x: 40, y: 10, width: 50, height: 20)

    @Test func blackTurnsLightAndOtherColorsStay() throws {
        let logo = Self.png { Self.fill($0, 1, 0.4, 0, mark); Self.fill($0, 0, 0, 0, word) }
        let light = try #require(DarkLogo.lightened(logo))
        #expect(Self.pixel(light, 60, 20).prefix(3).allSatisfy { $0 > 230 })
        #expect(Self.pixel(light, 20, 20) == Self.pixel(logo, 20, 20))
        #expect(Self.pixel(light, 2, 2)[3] == 0)
    }

    @Test func everythingElseIsLeftAlone() {
        let all = CGRect(x: 0, y: 0, width: 100, height: 40)
        #expect(DarkLogo.lightened(Self.png { Self.fill($0, 1, 1, 1, all); Self.fill($0, 0, 0, 0, word) }) == nil) // its own white background
        #expect(DarkLogo.lightened(Self.png { Self.fill($0, 0.85, 0.19, 0.22, word) }) == nil)                     // a red logo
        #expect(DarkLogo.lightened(Self.png { Self.fill($0, 1, 1, 1, word) }) == nil)                              // white already
        #expect(DarkLogo.lightened(Self.png { Self.fill($0, 1, 1, 1, word); Self.fill($0, 0, 0, 0, word.insetBy(dx: 5, dy: 5)) }) == nil) // black on its own badge
        #expect(DarkLogo.lightened(Self.png { c in for i in 0..<50 { let v = Double(i) / 90; Self.fill(c, v, v, v, CGRect(x: 40 + i, y: 10, width: 1, height: 20)) } }) == nil) // shaded, like a photo
        #expect(DarkLogo.lightened(Data("not a picture".utf8)) == nil)
    }
}
