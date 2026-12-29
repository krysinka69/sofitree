// Draws the app icon: swift make-icon.swift <folder.iconset>
import AppKit
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let tiles: [(CGFloat, CGFloat, CGFloat, CGFloat, UInt32)] = [
    (0, 0, 0.56, 0.62, 0x4C8DF0), (0, 0.62, 0.56, 0.38, 0x35B6B0), (0.56, 0, 0.44, 0.36, 0xF2A33A),
    (0.56, 0.36, 0.25, 0.36, 0xE2574C), (0.81, 0.36, 0.19, 0.36, 0x9B6BE0),
    (0.56, 0.72, 0.28, 0.28, 0x5DB85B), (0.84, 0.72, 0.16, 0.28, 0xE56BB0)]
for base in [16, 32, 128, 256, 512] { for scale in [1, 2] {
    let px = CGFloat(base * scale)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px), pixelsHigh: Int(px), bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let body = NSRect(x: px * 0.1, y: px * 0.1, width: px * 0.8, height: px * 0.8)
    NSBezierPath(roundedRect: body, xRadius: px * 0.18, yRadius: px * 0.18).addClip()
    NSColor(white: 0.13, alpha: 1).setFill(); body.fill()
    let gap = max(0.5, px * 0.008)
    for (x, y, w, h, c) in tiles {
        let r = NSRect(x: body.minX + x * body.width, y: body.maxY - (y + h) * body.height,
                       width: w * body.width, height: h * body.height).insetBy(dx: gap, dy: gap)
        let color = NSColor(srgbRed: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255,
                            blue: CGFloat(c & 255) / 255, alpha: 1)
        NSGradient(starting: color.blended(withFraction: 0.25, of: .white)!,
                   ending: color.blended(withFraction: 0.25, of: .black)!)!.draw(in: r, angle: -60)
    }
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + name))
} }
