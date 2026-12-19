// Draws post's app icon (the pixel envelope on a dark tile) at every size macOS wants.
// usage: swift scripts/make-icon.swift <out.iconset>
import AppKit

let art = [
    "##########",
    "##------##",
    "#-#----#-#",
    "#--#--#--#",
    "#---##---#",
    "#--------#",
    "#--------#",
    "##########",
]
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.1
    let tile = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    NSColor(srgbRed: 0x11 / 255, green: 0x13 / 255, blue: 0x12 / 255, alpha: 1).setFill()
    NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225).fill()
    NSColor(srgbRed: 0x28 / 255, green: 0x2B / 255, blue: 0x29 / 255, alpha: 1).setStroke()
    let border = NSBezierPath(roundedRect: tile.insetBy(dx: s * 0.004, dy: s * 0.004), xRadius: tile.width * 0.22, yRadius: tile.width * 0.22)
    border.lineWidth = max(1, s * 0.008)
    border.stroke()
    let cols = CGFloat(art[0].count), rows = CGFloat(art.count)
    let cell = (tile.width * 0.56 / cols).rounded(.down) > 0 ? (tile.width * 0.56 / cols) : 1
    let ox = tile.midX - cols * cell / 2, oy = tile.midY - rows * cell / 2
    for (y, row) in art.enumerated() {
        for (x, ch) in row.enumerated() {
            let a: CGFloat = ch == "#" ? 1 : ch == "-" ? 0.22 : 0
            guard a > 0 else { continue }
            NSColor(srgbRed: 0xEF / 255, green: 0x8A / 255, blue: 0x73 / 255, alpha: a).setFill()
            NSRect(x: ox + CGFloat(x) * cell, y: oy + (rows - 1 - CGFloat(y)) * cell, width: cell, height: cell).fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try draw(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try draw(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
