// Draws the app icon (a CPU-style ring gauge on a dark rounded square) and writes an .iconset.
// Run: swift scripts/make-icon.swift Resources/AppIcon.iconset && iconutil -c icns Resources/AppIcon.iconset
import AppKit

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // Standard macOS icon grid: artwork inset ~10% with a continuous-corner rounded square.
    let inset = s * 0.1
    let body = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    NSGradient(colors: [NSColor(white: 0.20, alpha: 1), NSColor(white: 0.08, alpha: 1)])!.draw(in: path, angle: -90)

    let c = NSPoint(x: s / 2, y: s / 2)
    let r = body.width * 0.30, w = body.width * 0.095
    func arc(_ from: CGFloat, _ to: CGFloat, _ color: NSColor) {
        let p = NSBezierPath()
        p.appendArc(withCenter: c, radius: r, startAngle: from, endAngle: to, clockwise: true)
        p.lineWidth = w; p.lineCapStyle = .round; color.setStroke(); p.stroke()
    }
    let track = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))   // track
    track.lineWidth = w; NSColor(white: 1, alpha: 0.12).setStroke(); track.stroke()
    arc(90, 90 - 0.72 * 360, NSColor(calibratedRed: 0.27, green: 0.62, blue: 1.0, alpha: 1)) // 72% fill
    // Three small bars in the middle, like a tiny graph.
    let heights: [CGFloat] = [0.45, 0.8, 0.6]
    let bw = body.width * 0.05, gap = body.width * 0.035, maxH = body.width * 0.2
    let total = 3 * bw + 2 * gap
    for (i, h) in heights.enumerated() {
        let x = c.x - total / 2 + CGFloat(i) * (bw + gap)
        let rect = NSRect(x: x, y: c.y - maxH / 2, width: bw, height: maxH * h)
        NSColor.white.withAlphaComponent(0.92).setFill()
        NSBezierPath(roundedRect: rect, xRadius: bw / 2, yRadius: bw / 2).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
