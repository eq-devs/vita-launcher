// Draws the app icon and writes an .iconset folder: glass bubbles floating over a flowing
// light wave on a deep blue tile (the launcher's own look; no third-party marks).
// Usage: swift scripts/make-icon.swift <out.iconset>
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
func grad(_ cs: [CGColor], _ ls: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: space, colors: cs as CFArray, locations: ls)! }

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // The tile: macOS icon grid (824 of 1024), continuous-looking corners. CG is y-up.
    let inset = s * 0.098
    let tile = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: tile.width * 0.225, cornerHeight: tile.width * 0.225, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: c(0x000818, 0.45))
    ctx.addPath(tilePath); ctx.setFillColor(c(0x06163a)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(tilePath); ctx.clip()
    ctx.drawLinearGradient(grad([c(0x041033), c(0x0b2f6e), c(0x1173b5), c(0x3fb4dc)], [0, 0.42, 0.78, 1]),
                           start: CGPoint(x: tile.minX, y: tile.minY), end: CGPoint(x: tile.maxX * 0.7, y: tile.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // A flowing band of light, two soft ribbons.
    func ribbon(_ y0: CGFloat, _ amp: CGFloat, _ phase: CGFloat, _ width: CGFloat, _ color: CGColor) {
        let p = CGMutablePath()
        let steps = 48
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let x = tile.minX + t * tile.width
            let y = y0 + sin(t * .pi * 1.6 + phase) * amp
            i == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
        }
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: width * 2.2, color: color)
        ctx.addPath(p); ctx.setStrokeColor(color); ctx.setLineWidth(width); ctx.setLineCap(.round); ctx.strokePath()
        ctx.restoreGState()
    }
    ribbon(s * 0.40, s * 0.06, 0.3, s * 0.035, c(0x8fe6ff, 0.35))
    ribbon(s * 0.36, s * 0.05, 1.1, s * 0.012, c(0xe8fbff, 0.55))
    // A soft light from the top left.
    ctx.drawRadialGradient(grad([c(0xffffff, 0.22), c(0xffffff, 0)], [0, 1]),
                           startCenter: CGPoint(x: tile.minX + tile.width * 0.25, y: tile.maxY - tile.height * 0.15), startRadius: 0,
                           endCenter: CGPoint(x: tile.minX + tile.width * 0.25, y: tile.maxY - tile.height * 0.15), endRadius: tile.width * 0.7, options: [])

    // A glass bubble: tinted body, darker rim, a bright cap at the top, a glow at the bottom.
    func bubble(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ tint: UInt32) {
        let rect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -r * 0.12), blur: r * 0.35, color: c(0x000a28, 0.55))
        ctx.setFillColor(c(tint, 0.95)); ctx.fillEllipse(in: rect)
        ctx.restoreGState()
        ctx.saveGState(); ctx.addEllipse(in: rect); ctx.clip()
        // Depth: lighter in the middle, deeper at the rim.
        ctx.drawRadialGradient(grad([c(0xffffff, 0.18), c(0x000000, 0), c(0x000820, 0.42)], [0, 0.55, 1]),
                               startCenter: CGPoint(x: cx - r * 0.15, y: cy + r * 0.2), startRadius: 0,
                               endCenter: CGPoint(x: cx, y: cy), endRadius: r, options: [])
        // Light coming through, at the bottom.
        ctx.drawRadialGradient(grad([c(0xffffff, 0.45), c(0xffffff, 0)], [0, 1]),
                               startCenter: CGPoint(x: cx + r * 0.1, y: cy - r * 0.78), startRadius: 0,
                               endCenter: CGPoint(x: cx + r * 0.1, y: cy - r * 0.78), endRadius: r * 0.75, options: [])
        // The cap: a bright crescent at the top.
        let cap = CGRect(x: cx - r * 0.68, y: cy + r * 0.12, width: r * 1.36, height: r * 0.8)
        ctx.addEllipse(in: cap); ctx.clip()
        ctx.drawLinearGradient(grad([c(0xffffff, 0.85), c(0xffffff, 0.05)], [0, 1]),
                               start: CGPoint(x: 0, y: cap.maxY), end: CGPoint(x: 0, y: cap.minY), options: [])
        ctx.restoreGState()
        // Rim light and a tiny glint.
        ctx.setStrokeColor(c(0xffffff, 0.55)); ctx.setLineWidth(max(0.6, r * 0.035))
        ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.02, dy: r * 0.02))
        let g = r * 0.12
        ctx.setFillColor(c(0xffffff, 0.95))
        ctx.fillEllipse(in: CGRect(x: cx - r * 0.52 - g / 2, y: cy + r * 0.5 - g / 2, width: g, height: g))
    }
    // Five bubbles, as on a page of the launcher: a big one in front, smaller ones around.
    let small = s < 64
    bubble(s * 0.30, s * 0.66, s * 0.105, 0x34c3a0)
    bubble(s * 0.70, s * 0.68, s * 0.115, 0xf2a33a)
    if !small {
        bubble(s * 0.25, s * 0.33, s * 0.09, 0xb26be8)
        bubble(s * 0.75, s * 0.32, s * 0.095, 0xff5a6e)
    }
    bubble(s * 0.50, s * 0.47, s * 0.165, 0x2f86f6)
    ctx.restoreGState()
    // A fine light edge around the tile.
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: tile.insetBy(dx: s * 0.002, dy: s * 0.002), cornerWidth: tile.width * 0.223, cornerHeight: tile.width * 0.223, transform: nil))
    ctx.setStrokeColor(c(0xffffff, 0.18)); ctx.setLineWidth(max(0.5, s * 0.004)); ctx.strokePath()
    ctx.restoreGState()
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}
for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
