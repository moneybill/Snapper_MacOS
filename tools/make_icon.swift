// Draws the app icon: a snapper in a viewfinder. Run from the project's folder: swift tools/make_icon.swift
import AppKit

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255,
            alpha: 1)
}

/// On a 1024 x 1024 canvas.
func drawIcon() {
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: color(0x0B3C5D), ending: color(0x1C86A8))!.draw(in: plate, angle: 90)

    let corners = NSBezierPath()
    let low: CGFloat = 236, high: CGFloat = 788, arm: CGFloat = 130
    for (x, y, dx, dy) in [(low, low, arm, arm), (high, low, -arm, arm), (low, high, arm, -arm), (high, high, -arm, -arm)] {
        corners.move(to: NSPoint(x: x + dx, y: y))
        corners.line(to: NSPoint(x: x, y: y))
        corners.line(to: NSPoint(x: x, y: y + dy))
    }
    corners.lineWidth = 40
    corners.lineCapStyle = .round
    corners.lineJoinStyle = .round
    NSColor.white.setStroke()
    corners.stroke()

    let fin = NSBezierPath()
    fin.move(to: NSPoint(x: 420, y: 600))
    fin.curve(to: NSPoint(x: 610, y: 590), controlPoint1: NSPoint(x: 470, y: 720), controlPoint2: NSPoint(x: 560, y: 690))
    fin.close()
    let tail = NSBezierPath()
    tail.move(to: NSPoint(x: 600, y: 512))
    tail.curve(to: NSPoint(x: 752, y: 632), controlPoint1: NSPoint(x: 660, y: 540), controlPoint2: NSPoint(x: 700, y: 600))
    tail.curve(to: NSPoint(x: 752, y: 392), controlPoint1: NSPoint(x: 715, y: 550), controlPoint2: NSPoint(x: 715, y: 474))
    tail.curve(to: NSPoint(x: 600, y: 512), controlPoint1: NSPoint(x: 700, y: 424), controlPoint2: NSPoint(x: 660, y: 484))
    tail.close()
    color(0xE0482F).setFill()
    fin.fill()
    tail.fill()

    let body = NSBezierPath()
    body.move(to: NSPoint(x: 284, y: 500))
    body.curve(to: NSPoint(x: 665, y: 512), controlPoint1: NSPoint(x: 350, y: 660), controlPoint2: NSPoint(x: 540, y: 660))
    body.curve(to: NSPoint(x: 284, y: 500), controlPoint1: NSPoint(x: 540, y: 364), controlPoint2: NSPoint(x: 350, y: 370))
    body.close()
    NSGradient(starting: color(0xFF9A76), ending: color(0xF4593B))!.draw(in: body, angle: 90)

    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: 356, y: 508, width: 60, height: 60)).fill()
    color(0x0B2B40).setFill()
    NSBezierPath(ovalIn: NSRect(x: 368, y: 520, width: 34, height: 34)).fill()
}

for pixels in [16, 32, 64, 128, 256, 512, 1024] {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    let scale = NSAffineTransform()
    scale.scale(by: CGFloat(pixels) / 1024)
    scale.concat()
    drawIcon()
    NSGraphicsContext.current?.flushGraphics()
    let file = "Snapper/Assets.xcassets/AppIcon.appiconset/icon_\(pixels).png"
    try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
}
