import AppKit

// Draws the app icon into an .iconset folder: swift make_icon.swift <output.iconset>
// The trophy is drawn from plain shapes, so the icon doesn't use any Apple or Valve artwork.
guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make_icon.swift <output.iconset>\n".utf8))
    exit(1)
}
let outputFolder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)

func render(pixels: Int) -> Data {
    let size = CGFloat(pixels)
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

    // Rounded-square background with a blue gradient, sized like standard macOS icons.
    let inset = size * 0.08
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let background = NSBezierPath(roundedRect: rect, xRadius: size * 0.2, yRadius: size * 0.2)
    NSGradient(colors: [NSColor(red: 0.18, green: 0.32, blue: 0.52, alpha: 1), NSColor(red: 0.06, green: 0.12, blue: 0.24, alpha: 1)])!
        .draw(in: background, angle: -90)

    // Trophy, designed on a 0...1 grid and scaled to the icon.
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * size, y: y * size) }
    let gold = NSColor(red: 1.0, green: 0.85, blue: 0.35, alpha: 1)
    let goldShadow = NSColor(red: 0.93, green: 0.68, blue: 0.2, alpha: 1)

    // Handles (stroked curves on each side of the cup).
    let handleWidth = size * 0.04
    for mirrored in [false, true] {
        func x(_ value: CGFloat) -> CGFloat { mirrored ? 1 - value : value }
        let handle = NSBezierPath()
        handle.move(to: point(x(0.34), 0.71))
        handle.curve(to: point(x(0.34), 0.57), controlPoint1: point(x(0.19), 0.73), controlPoint2: point(x(0.19), 0.55))
        handle.lineWidth = handleWidth
        handle.lineCapStyle = .round
        goldShadow.setStroke()
        handle.stroke()
    }

    // Cup.
    let cup = NSBezierPath()
    cup.move(to: point(0.30, 0.76))
    cup.line(to: point(0.70, 0.76))
    cup.curve(to: point(0.50, 0.44), controlPoint1: point(0.70, 0.58), controlPoint2: point(0.60, 0.44))
    cup.curve(to: point(0.30, 0.76), controlPoint1: point(0.40, 0.44), controlPoint2: point(0.30, 0.58))
    cup.close()
    gold.setFill()
    cup.fill()

    // Stem and base.
    goldShadow.setFill()
    NSBezierPath(rect: NSRect(x: 0.46 * size, y: 0.33 * size, width: 0.08 * size, height: 0.13 * size)).fill()
    gold.setFill()
    NSBezierPath(roundedRect: NSRect(x: 0.35 * size, y: 0.25 * size, width: 0.30 * size, height: 0.08 * size),
                 xRadius: size * 0.02, yRadius: size * 0.02).fill()

    // A star on the cup.
    let star = NSBezierPath()
    let center = point(0.50, 0.63)
    let outer = size * 0.075
    let inner = outer * 0.42
    for step in 0..<10 {
        let radius = step % 2 == 0 ? outer : inner
        let angle = CGFloat.pi / 2 + CGFloat(step) * CGFloat.pi / 5
        let corner = NSPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        step == 0 ? star.move(to: corner) : star.line(to: corner)
    }
    star.close()
    NSColor(red: 0.06, green: 0.12, blue: 0.24, alpha: 0.85).setFill()
    star.fill()

    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let sizes: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
]
for entry in sizes {
    try render(pixels: entry.pixels).write(to: outputFolder.appendingPathComponent("\(entry.name).png"))
}
