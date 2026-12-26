import AppKit

let dir = URL(fileURLWithPath: "build/Scanline.iconset")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(n)/1024, y: CGFloat(n)/1024)
        let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
        NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.62, blue: 0.53, alpha: 1),
                   ending: NSColor(srgbRed: 0.02, green: 0.24, blue: 0.27, alpha: 1))!.draw(in: bg, angle: -90)
        NSColor.white.setStroke()
        for x in [250, 774] {
            for y in [250, 774] {
                let p = NSBezierPath()
                p.lineWidth = 56
                p.lineCapStyle = .round
                p.lineJoinStyle = .round
                p.move(to: NSPoint(x: x < 500 ? x+136 : x-136, y: y))
                p.line(to: NSPoint(x: x, y: y))
                p.line(to: NSPoint(x: x, y: y < 500 ? y+136 : y-136))
                p.stroke()
            }
        }
        NSColor(srgbRed: 0.55, green: 1, blue: 0.83, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 192, y: 480, width: 640, height: 64), xRadius: 32, yRadius: 32).fill()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using: .png, properties: [:])!.write(to:
            dir.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
