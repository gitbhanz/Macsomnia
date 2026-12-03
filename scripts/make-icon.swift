import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let unit = CGFloat(pixels) / 1024
        let transform = NSAffineTransform()
        transform.scale(by: unit)
        transform.concat()
        let background = NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896), xRadius: 208, yRadius: 208)
        NSGradient(starting: NSColor(red: 0.16, green: 0.24, blue: 0.44, alpha: 1),
                   ending: NSColor(red: 0.05, green: 0.08, blue: 0.18, alpha: 1))!.draw(in: background, angle: -90)
        // Crescent built as a single shape so its cutout preserves the background gradient.
        let moon = NSBezierPath()
        moon.move(to: NSPoint(x: 592, y: 788))
        moon.curve(to: NSPoint(x: 593, y: 257), controlPoint1: NSPoint(x: 230, y: 900), controlPoint2: NSPoint(x: 205, y: 270))
        moon.curve(to: NSPoint(x: 788, y: 440), controlPoint1: NSPoint(x: 694, y: 254), controlPoint2: NSPoint(x: 764, y: 336))
        moon.curve(to: NSPoint(x: 592, y: 788), controlPoint1: NSPoint(x: 491, y: 372), controlPoint2: NSPoint(x: 419, y: 673))
        moon.close()
        NSColor.white.setFill()
        moon.fill()
        let star = NSBezierPath()
        star.move(to: NSPoint(x: 746, y: 790))
        star.line(to: NSPoint(x: 769, y: 718))
        star.line(to: NSPoint(x: 841, y: 695))
        star.line(to: NSPoint(x: 769, y: 672))
        star.line(to: NSPoint(x: 746, y: 600))
        star.line(to: NSPoint(x: 723, y: 672))
        star.line(to: NSPoint(x: 651, y: 695))
        star.line(to: NSPoint(x: 723, y: 718))
        star.close()
        NSColor(red: 1, green: 0.76, blue: 0.30, alpha: 1).setFill()
        star.fill()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
