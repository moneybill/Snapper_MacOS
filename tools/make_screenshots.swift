// Draws the App Store screenshots into store/screenshots, and the in-app purchase's into store, 2880 x 1800 each. The editor, the stop bar, the countdown, the
// selection and Preferences are Snapper's own views; the desktop, the page being captured and the menu are drawn here.
// Run tools/make_screenshots.sh.
import AppKit

let canvas = NSSize(width: 1440, height: 900)  // points, drawn at 2x

@MainActor
func render(_ size: NSSize, _ draw: () -> Void) -> NSBitmapImageRep {
    let context = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: 2, y: 2)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    let image = NSBitmapImageRep(cgImage: context.makeImage()!)
    image.size = size
    return image
}

/// For the see-through views, which draw themselves without any controls in them.
@MainActor
func drawing(of view: NSView) -> NSBitmapImageRep { render(view.bounds.size) { view.draw(view.bounds) } }

/// Over what's there already: a plain draw(in:) would replace it, see-through parts and all.
@MainActor
func overlay(_ image: NSImageRep, in rect: NSRect) {
    _ = image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
}

/// Lets the windows' controls draw at 2x, whatever the screen they're on.
final class SharpWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

@MainActor
func sharpen(_ view: NSView) {
    view.layer?.contentsScale = 2
    view.viewDidChangeBackingProperties()
    view.needsDisplay = true
    view.subviews.forEach(sharpen)
}

@MainActor
func picture(of view: NSView) -> NSBitmapImageRep {
    let size = view.bounds.size
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
    image.size = size
    view.cacheDisplay(in: view.bounds, to: image)
    return image
}

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255,
            alpha: alpha)
}

@MainActor
func text(_ string: String, _ point: NSPoint, _ size: CGFloat, _ weight: NSFont.Weight = .regular,
          _ ink: NSColor = color(0x22303A), centered: Bool = false) {
    let styled = NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                                 .foregroundColor: ink])
    styled.draw(at: NSPoint(x: centered ? point.x - styled.size().width / 2 : point.x, y: point.y))
}

@MainActor
func box(_ rect: NSRect, _ radius: CGFloat, _ fill: NSColor) {
    fill.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
}

@MainActor
func withShadow(_ blur: CGFloat, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.4)
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = NSSize(width: 0, height: -blur / 3)
    shadow.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

/// Draws a picture with round corners and a shadow, as a window.
@MainActor
func place(_ image: NSImageRep, in rect: NSRect, radius: CGFloat) {
    withShadow(40) { box(rect, radius, .white) }
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
    image.draw(in: rect)
    NSGraphicsContext.restoreGraphicsState()
}

// MARK: - The made-up page

let cafeSize = NSSize(width: 860, height: 500)

/// A week at an invented café.
@MainActor
func drawPage() {
    color(0xFBF7F0).setFill()
    NSRect(origin: .zero, size: cafeSize).fill()
    text("Harbor Lane Café", NSPoint(x: 40, y: 432), 28, .bold)
    text("This week at a glance", NSPoint(x: 40, y: 408), 15, .regular, color(0x7A868E))
    for (index, card) in [("Cups served", "1,284"), ("Pastries", "612"), ("New regulars", "37")].enumerated() {
        let x = 40 + CGFloat(index) * 266
        box(NSRect(x: x, y: 308, width: 248, height: 80), 12, .white)
        text(card.0, NSPoint(x: x + 18, y: 356), 13, .medium, color(0x7A868E))
        text(card.1, NSPoint(x: x + 18, y: 318), 28, .bold)
    }
    box(NSRect(x: 40, y: 32, width: 780, height: 256), 12, .white)
    text("Cups by day", NSPoint(x: 60, y: 256), 14, .semibold)
    let days: [(String, CGFloat)] = [("Mon", 92), ("Tue", 104), ("Wed", 88), ("Thu", 121), ("Fri", 146), ("Sat", 172), ("Sun", 139)]
    for (index, day) in days.enumerated() {
        let x = 88 + CGFloat(index) * 102
        box(NSRect(x: x, y: 66, width: 56, height: day.1), 6, day.0 == "Sat" ? color(0xF4593B) : color(0x1C86A8))
        text(day.0, NSPoint(x: x + 28, y: 42), 13, .medium, color(0x7A868E), centered: true)
    }
}

// MARK: - The made-up desktop

let desktopSize = NSSize(width: 1180, height: 690)
let pageOrigin = NSPoint(x: 120, y: 64)

@MainActor
func drawDesktop() {
    NSGradient(colors: [color(0xF7C59F), color(0xE98A6D), color(0x7D5A7A)])!
        .draw(in: NSRect(origin: .zero, size: desktopSize), angle: 60)
    color(0xFFFFFF, 0.55).setFill()
    NSRect(x: 0, y: desktopSize.height - 30, width: desktopSize.width, height: 30).fill()
    text("Tue 12 Jan  9:41 AM", NSPoint(x: desktopSize.width - 150, y: desktopSize.height - 23), 13, .medium)
    let symbols = ["camera.viewfinder", "wifi", "battery.100percent", "magnifyingglass"]
    for (index, name) in symbols.enumerated() {
        let style = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium).applying(.init(paletteColors: [color(0x22303A)]))
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(style)!
        let center = menuIconX + CGFloat(index) * 38
        symbol.draw(in: NSRect(x: center - symbol.size.width / 2, y: desktopSize.height - 15 - symbol.size.height / 2,
                               width: symbol.size.width, height: symbol.size.height))
    }
    let window = NSRect(x: pageOrigin.x, y: pageOrigin.y, width: cafeSize.width, height: cafeSize.height + 34)
    withShadow(30) { box(window, 12, color(0xEFEBE4)) }
    for (index, hex) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        color(hex).setFill()
        NSBezierPath(ovalIn: NSRect(x: window.minX + 14 + CGFloat(index) * 20, y: window.maxY - 23, width: 12, height: 12)).fill()
    }
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: window, xRadius: 12, yRadius: 12).addClip()
    let move = NSAffineTransform()
    move.translateX(by: pageOrigin.x, yBy: pageOrigin.y)
    move.concat()
    NSRect(origin: .zero, size: cafeSize).clip()
    drawPage()
    NSGraphicsContext.restoreGraphicsState()
}

let menuIconX: CGFloat = 890

/// The menu as macOS shows it, with the same items as main.swift.
@MainActor
func drawMenu() {
    let items = ["Capture Screen", "Capture Area", "-", "Video Capture Screen", "Video Capture Area", "-",
                 "Open Snapper Folder", "-", "Preferences…", "Quit Snapper"]
    let height = items.reduce(16) { $0 + ($1 == "-" ? 11 : 26) }
    let menu = NSRect(x: menuIconX - 18, y: desktopSize.height - 34 - CGFloat(height), width: 230, height: CGFloat(height))
    box(NSRect(x: menuIconX - 18, y: desktopSize.height - 28, width: 36, height: 26), 6, color(0x000000, 0.16))
    withShadow(24) { box(menu, 12, color(0xF6F4F2)) }
    var y = menu.maxY - 8
    for item in items {
        if item == "-" {
            y -= 11
            color(0x000000, 0.12).setFill()
            NSRect(x: menu.minX + 14, y: y + 5, width: menu.width - 28, height: 1).fill()
        } else {
            y -= 26
            let isChosen = item == "Capture Area"
            if isChosen { box(NSRect(x: menu.minX + 6, y: y, width: menu.width - 12, height: 26), 7, color(0x0A7AFF)) }
            text(item, NSPoint(x: menu.minX + 16, y: y + 5), 14, .regular, isChosen ? .white : color(0x1D1D1F))
        }
    }
}

// MARK: - The screenshots

@MainActor
func save(_ name: String, _ title: String, _ subtitle: String, in folder: String = "store/screenshots",
          _ draw: () -> Void) {
    let image = render(canvas) {
        NSGradient(starting: color(0x0B3C5D), ending: color(0x1C86A8))!.draw(in: NSRect(origin: .zero, size: canvas), angle: 90)
        text(title, NSPoint(x: canvas.width / 2, y: 800), 50, .bold, .white, centered: true)
        text(subtitle, NSPoint(x: canvas.width / 2, y: 758), 23, .regular, color(0xFFFFFF, 0.85), centered: true)
        draw()
    }
    // Without an alpha channel, which App Store Connect refuses.
    let flat = CGContext(data: nil, width: image.pixelsWide, height: image.pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    flat.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: image.pixelsWide, height: image.pixelsHigh))
    let file = URL(fileURLWithPath: "\(folder)/\(name).png")
    try! NSBitmapImageRep(cgImage: flat.makeImage()!).representation(using: .png, properties: [:])!.write(to: file)
}

@MainActor
func saveDesktop(_ name: String, _ title: String, _ subtitle: String, _ extra: () -> Void) {
    let desktop = render(desktopSize) {
        drawDesktop()
        extra()
    }
    save(name, title, subtitle) {
        place(desktop, in: NSRect(origin: NSPoint(x: (canvas.width - desktopSize.width) / 2, y: 40), size: desktopSize), radius: 18)
    }
}

@MainActor
func settle(_ seconds: Double = 0.1) { RunLoop.main.run(until: Date() + seconds) }

@MainActor
func mouse(_ type: NSEvent.EventType, _ point: NSPoint, in view: NSView) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                       windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}

@MainActor
func drag(_ points: [NSPoint], in view: NSView) {
    view.mouseDown(with: mouse(.leftMouseDown, points[0], in: view))
    points.dropFirst().forEach { view.mouseDragged(with: mouse(.leftMouseDragged, $0, in: view)) }
    view.mouseUp(with: mouse(.leftMouseUp, points.last!, in: view))
    settle()
}

@MainActor
func windowPicture(_ window: NSWindow) -> NSBitmapImageRep {
    window.bringToFront()  // so that it's drawn as the window in use
    settle(0.5)
    if !window.isKeyWindow { print("warning: \(window.title) isn't the active window, so it's drawn greyed") }
    let frameView = window.contentView!.superview!
    // Only while it's drawn: macOS keeps its own observers in the window's class.
    let original: AnyClass = object_getClass(window)!
    object_setClass(window, SharpWindow.self)
    sharpen(frameView)
    window.displayIfNeeded()
    let image = picture(of: frameView)
    object_setClass(window, original)
    window.orderOut(nil)
    return image
}

@main
@MainActor
struct Screenshots {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .aqua)
        app.finishLaunching()
        FileManager.default.changeCurrentDirectoryPath(CommandLine.arguments[1])
        try! FileManager.default.createDirectory(atPath: "store/screenshots", withIntermediateDirectories: true)

        saveDesktop("1-menu", "Capture from your menu bar", "Pictures and video, always a click away") { drawMenu() }

        let selection = SelectionView(frame: NSRect(origin: .zero, size: desktopSize))
        selection.scale = 2
        let chart = NSRect(x: pageOrigin.x + 28, y: pageOrigin.y + 20, width: 804, height: 280)
        selection.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: chart.minX, y: chart.maxY), in: selection))
        selection.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: chart.maxX, y: chart.minY), in: selection))
        let selected = drawing(of: selection)
        saveDesktop("2-area", "Grab just the part you need", "Drag out an area, and let go to capture it") {
            overlay(selected, in: selection.bounds)
        }

        // The editor, with marks made through its own tools.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Snapper 2027-01-12 at 09.41.00.png")
        try! render(cafeSize) { drawPage() }.representation(using: .png, properties: [:])!.write(to: file)
        let viewer = ViewerController(file: file)!
        let page = viewer.canvas
        drag((0...60).map { step in
            let angle = 1.9 + Double(step) / 60 * 6.6, wobble = 1 + 0.03 * sin(angle * 2.3)
            return NSPoint(x: 626 + 58 * cos(angle) * wobble, y: 146 + 116 * sin(angle) * wobble)
        }, in: page)
        drag([NSPoint(x: 536, y: 263), NSPoint(x: 553, y: 261), NSPoint(x: 571, y: 251)], in: page)
        viewer.select(.text)
        page.textSize = 24
        drag([NSPoint(x: 310, y: 264)], in: page)
        (viewer.window!.firstResponder as! NSTextView).insertText("Best Saturday yet!", replacementRange: NSRange(location: NSNotFound, length: 0))
        page.endTyping()
        viewer.select(.pen)
        let editor = windowPicture(viewer.window!)
        save("3-editor", "Draw on it. Add a note.", "Every picture opens in a simple editor, ready to mark up and copy") {
            let scale = min(1180 / editor.size.width, 690 / editor.size.height)
            let size = NSSize(width: editor.size.width * scale, height: editor.size.height * scale)
            place(editor, in: NSRect(x: (canvas.width - size.width) / 2, y: 40, width: size.width, height: size.height), radius: 16)
        }
        try? FileManager.default.removeItem(at: file)

        // Recording: Snapper's border and bar, as they show while it records.
        let area = NSRect(x: pageOrigin.x, y: pageOrigin.y + 24, width: cafeSize.width, height: cafeSize.height - 24)
        let border = drawing(of: BorderView(frame: NSRect(origin: .zero, size: NSSize(width: area.width + 4, height: area.height + 4))))
        let recording = VideoRecording(area: ScreenArea(screen: NSScreen.main!, rect: NSRect(x: 300, y: 300, width: 500, height: 300)),
                                       isWholeScreen: false, file: file)
        // The words it has during the countdown.
        let row = recording.bar.contentView!.subviews[0] as! NSStackView
        row.views.compactMap { $0 as? NSTextField }.first!.stringValue = "Starting in 3"
        row.layoutSubtreeIfNeeded()
        let bar = picture(of: recording.bar.contentView!)
        let count = CountdownView(frame: NSRect(x: 0, y: 0, width: 140, height: 140))
        let countdown = drawing(of: count)
        saveDesktop("4-video", "Record video, too", "A three-second countdown, then a bar with a Stop button") {
            overlay(border, in: area.insetBy(dx: -2, dy: -2))
            overlay(countdown, in: NSRect(x: area.midX - 70, y: area.midY - 70, width: 140, height: 140))
            let frame = NSRect(x: area.midX - 115, y: area.minY - 56, width: 230, height: 44)
            withShadow(20) { box(frame, 12, .white) }
            NSBezierPath(roundedRect: frame, xRadius: 12, yRadius: 12).addClip()
            overlay(bar, in: frame)
        }

        let preferences = PreferencesController(openFolder: {})
        let general = preferences.tabs.tabViewItems[0].viewController as! GeneralPage
        preferences.window!.bringToFront()
        settle(0.5)
        // An invented path, not the one of whoever runs this.
        let folder = general.folderMenu.itemArray[0]
        folder.title = "/Users/robin/Documents/Snapper"
        let icon = NSWorkspace.shared.icon(for: .folder)
        icon.size = NSSize(width: 16, height: 16)
        folder.image = icon
        general.startup.state = .on
        let dialog = windowPicture(preferences.window!)
        save("5-preferences", "Your captures, your folder", "Ordinary PNG and MP4 files, kept where you choose") {
            let width: CGFloat = 1060, height = width * dialog.size.height / dialog.size.width
            place(dialog, in: NSRect(x: (canvas.width - width) / 2, y: (720 - height) / 2, width: width, height: height), radius: 22)
        }

        // For App Review only, to show where the in-app purchase is. The price is an example of what the App Store gives.
        preferences.tabs.selectedTabViewItemIndex = 1
        preferences.window!.bringToFront()
        settle(2)  // it looks for the App Store, which this program can't sell from
        (preferences.tabs.tabViewItems[1].viewController as! DonatePage).show(.ready, price: "$2.99")
        let donate = windowPicture(preferences.window!)
        save("in-app-purchase", "Buy us a Coffee", "Preferences > Donate", in: "store") {
            let width: CGFloat = 1060, height = width * donate.size.height / donate.size.width
            place(donate, in: NSRect(x: (canvas.width - width) / 2, y: (720 - height) / 2, width: width, height: height), radius: 22)
        }
        exit(0)
    }
}
