import AppKit

extension NSScreen {
    static var underMouse: NSScreen? {
        let mouse = NSEvent.mouseLocation
        return screens.first { $0.frame.contains(mouse) } ?? main
    }
}

extension NSWindow {
    /// Puts the window in front of every other app's and gives it the keyboard. macOS may turn down a menu bar app's
    /// plain activate(), so the window is also ordered to the front regardless of which app is active.
    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }
}

/// One line drawn with the pen, in the image's own points.
@MainActor
final class Stroke {
    let color: NSColor
    let path = NSBezierPath()

    init(color: NSColor, start: NSPoint) {
        self.color = color
        path.lineWidth = 4
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: start)
        path.line(to: start)  // so that a click alone leaves a dot
    }

    func draw() {
        color.setStroke()
        path.stroke()
    }
}

/// The image with the pen's strokes over it. With the pen off, dragging moves the image instead.
@MainActor
final class CanvasView: NSView {
    let image: NSBitmapImageRep
    private(set) var strokes: [Stroke] = []
    private var current: Stroke?
    var penColor = NSColor.systemRed
    var isPenOn = true { didSet { window?.invalidateCursorRects(for: self) } }
    var onChange: () -> Void = {}

    init(image: NSBitmapImageRep) {
        self.image = image
        super.init(frame: NSRect(origin: .zero, size: image.size))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds)
        strokes.forEach { $0.draw() }
        current?.draw()
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: isPenOn ? .crosshair : .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard isPenOn else { return }
        current = Stroke(color: penColor, start: convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        if let current {
            current.path.line(to: convert(event.locationInWindow, from: nil))
            needsDisplay = true
        } else if !isPenOn, let scroll = enclosingScrollView {
            let clip = scroll.contentView
            var origin = clip.bounds.origin
            origin.x -= event.deltaX / scroll.magnification
            origin.y += event.deltaY / scroll.magnification
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let stroke = current else { return }
        current = nil
        setStrokes(strokes + [stroke])
    }

    private func setStrokes(_ new: [Stroke]) {
        let old = strokes
        undoManager?.registerUndo(withTarget: self) { canvas in
            MainActor.assumeIsolated { canvas.setStrokes(old) }
        }
        strokes = new
        needsDisplay = true
        onChange()
    }

    /// The image with the strokes drawn in, at its full resolution.
    func pngData() -> Data? {
        guard let cg = image.cgImage else { return nil }
        let space = cg.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        context.scaleBy(x: CGFloat(cg.width) / bounds.width, y: CGFloat(cg.height) / bounds.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        strokes.forEach { $0.draw() }
        NSGraphicsContext.restoreGraphicsState()
        guard let result = context.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: result)
        rep.size = image.size  // keeps the Retina resolution in the file
        return rep.representation(using: .png, properties: [:])
    }
}

/// Keeps an image smaller than the window in the middle of it.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let frame = documentView?.frame else { return rect }
        if rect.width > frame.width { rect.origin.x = frame.midX - rect.width / 2 }
        if rect.height > frame.height { rect.origin.y = frame.midY - rect.height / 2 }
        return rect
    }
}

/// A window that shows one capture, with a pen and zoom controls. Saving writes a copy beside the capture, named
/// "… edited.png", so that the capture itself is never changed.
@MainActor
final class ViewerController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let canvas: CanvasView
    let scroll = NSScrollView()
    let editedFile: URL
    var onClose: () -> Void = {}

    private let penButton = NSButton()
    private let colorWell = NSColorWell(style: .minimal)
    private let zoomLabel = NSTextField(labelWithString: "100%")
    private let saveButton = NSButton()
    private var savedStrokes: [Stroke] = []

    var hasUnsavedDrawing: Bool { !canvas.strokes.elementsEqual(savedStrokes, by: ===) }

    init?(file: URL) {
        guard let data = try? Data(contentsOf: file), let image = NSBitmapImageRep(data: data),
              image.size.width > 0, image.size.height > 0 else { return nil }
        canvas = CanvasView(image: image)
        editedFile = file.deletingLastPathComponent()
            .appendingPathComponent(file.deletingPathExtension().lastPathComponent + " edited.png")

        let barHeight: CGFloat = 44
        let area = NSScreen.underMouse?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let size = NSSize(width: min(max(image.size.width + 40, 560), area.width * 0.8),
                          height: min(max(image.size.height + 40 + barHeight, 360), area.height * 0.8))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Opens on the desktop in use, over a full-screen app too.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.title = file.deletingPathExtension().lastPathComponent
        window.contentMinSize = NSSize(width: 480, height: 240)
        super.init(window: window)
        window.delegate = self

        scroll.contentView = CenteringClipView()
        scroll.documentView = canvas
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.1
        scroll.maxMagnification = 8
        scroll.backgroundColor = .underPageBackgroundColor
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(zoomChanged),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)

        let bar = makeBar()
        let content = NSView()
        for view in [bar, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: barHeight),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        content.layoutSubtreeIfNeeded()

        canvas.onChange = { [weak self] in self?.drawingChanged() }
        window.makeFirstResponder(canvas)
        zoomToFit(nil)
        drawingChanged()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func makeBar() -> NSView {
        penButton.setButtonType(.pushOnPushOff)
        penButton.bezelStyle = .rounded
        penButton.title = "Pen"
        penButton.image = NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: nil)
        penButton.imagePosition = .imageLeading
        penButton.state = .on
        penButton.toolTip = "Draw on the image. When off, drag to move the image."
        penButton.target = self
        penButton.action = #selector(togglePen)

        colorWell.color = canvas.penColor
        colorWell.toolTip = "Pen color"
        colorWell.target = self
        colorWell.action = #selector(pickColor)

        saveButton.title = "Save Copy"
        saveButton.bezelStyle = .rounded
        saveButton.toolTip = "Save the image with your drawing as a copy"
        saveButton.target = self
        saveButton.action = #selector(saveDrawing)

        zoomLabel.alignment = .center
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        zoomLabel.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let fit = NSButton(title: "Fit", target: self, action: #selector(zoomToFit))

        let bar = NSStackView()
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        bar.addView(penButton, in: .leading)
        bar.addView(colorWell, in: .leading)
        bar.addView(symbolButton("minus.magnifyingglass", "Zoom Out", #selector(zoomOut)), in: .center)
        bar.addView(zoomLabel, in: .center)
        bar.addView(symbolButton("plus.magnifyingglass", "Zoom In", #selector(zoomIn)), in: .center)
        bar.addView(fit, in: .center)
        bar.addView(saveButton, in: .trailing)
        return bar
    }

    private func symbolButton(_ symbol: String, _ name: String, _ action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)!
        let button = NSButton(image: image, target: self, action: action)
        button.toolTip = name
        return button
    }

    // MARK: - Pen

    @objc private func togglePen() { canvas.isPenOn = penButton.state == .on }

    @objc private func pickColor() {
        canvas.penColor = colorWell.color
        penButton.state = .on
        canvas.isPenOn = true
    }

    private func drawingChanged() {
        saveButton.isEnabled = hasUnsavedDrawing
        window?.isDocumentEdited = hasUnsavedDrawing
    }

    // MARK: - Zoom

    @objc func zoomIn(_ sender: Any?) { zoom(to: scroll.magnification * 1.25) }
    @objc func zoomOut(_ sender: Any?) { zoom(to: scroll.magnification / 1.25) }
    @objc func zoomActualSize(_ sender: Any?) { zoom(to: 1) }

    /// Shows the whole image, never larger than its actual size.
    @objc func zoomToFit(_ sender: Any?) {
        let space = scroll.contentSize
        zoom(to: min(space.width / canvas.frame.width, space.height / canvas.frame.height, 1))
    }

    private func zoom(to magnification: CGFloat) {
        let visible = scroll.contentView.bounds
        scroll.setMagnification(magnification, centeredAt: NSPoint(x: visible.midX, y: visible.midY))
        zoomChanged()
    }

    @objc private func zoomChanged() {
        zoomLabel.stringValue = "\(Int((scroll.magnification * 100).rounded()))%"
    }

    // MARK: - Saving and closing

    @objc func saveDrawing(_ sender: Any?) { _ = save() }

    private func save() -> Bool {
        do {
            guard let data = canvas.pngData() else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: editedFile, options: .atomic)
            savedStrokes = canvas.strokes
            drawingChanged()
            return true
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Snapper couldn't save the drawing."
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return false
        }
    }

    /// Asks what to do with an unsaved drawing. False means that the window should stay open.
    func confirmClose() -> Bool {
        guard hasUnsavedDrawing else { return true }
        window?.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = "Save your drawing?"
        alert.informativeText = "It's saved as a copy. The original capture is kept either way."
        alert.addButton(withTitle: "Save Copy")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmClose() }
    func windowWillClose(_ notification: Notification) { onClose() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(saveDrawing) ? hasUnsavedDrawing : true
    }
}
