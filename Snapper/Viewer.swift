import AppKit

extension NSScreen {
    static var underMouse: NSScreen? {
        screens.first(where: \.hasMouse) ?? main
    }

    /// The pointer at a screen's top edge is at the frame's maxY, which contains() counts as outside, or on the screen
    /// above. NSMouseInRect counts it as inside, and the bottom edge as outside.
    var hasMouse: Bool { NSMouseInRect(NSEvent.mouseLocation, frame, false) }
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

/// Something drawn on the image, in the image's own points. Marks never change once made: an edit puts a new one in the
/// old one's place, which is what lets undo simply go back to the earlier list.
@MainActor
protocol Mark: AnyObject {
    func draw()
}

/// One line drawn with the pen.
@MainActor
final class Stroke: Mark {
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

/// One line of text. `origin` is its bottom left corner.
@MainActor
final class TextMark: Mark {
    let text: String
    let color: NSColor
    let size: CGFloat
    let origin: NSPoint

    init(text: String, color: NSColor, size: CGFloat, origin: NSPoint) {
        self.text = text
        self.color = color
        self.size = size
        self.origin = origin
    }

    static func font(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .semibold) }

    private var string: NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: Self.font(size), .foregroundColor: color])
    }

    var frame: NSRect { NSRect(origin: origin, size: string.size()) }
    func draw() { string.draw(at: origin) }

    func moved(by offset: NSSize) -> TextMark {
        TextMark(text: text, color: color, size: size,
                 origin: NSPoint(x: origin.x + offset.width, y: origin.y + offset.height))
    }
}

enum Tool { case move, pen, text }

/// The image with its marks over it. The pen draws. The text tool types where the user clicks, moves a text that is
/// dragged and edits one that is clicked. With neither, dragging moves the image.
@MainActor
final class CanvasView: NSView, NSTextFieldDelegate {
    let image: NSBitmapImageRep
    private(set) var marks: [Mark] = []
    var onChange: () -> Void = {}

    var tool = Tool.pen {
        didSet {
            endTyping()
            window?.invalidateCursorRects(for: self)
        }
    }
    var color = NSColor.systemRed { didSet { styleField() } }
    var textSize: CGFloat = 24 { didSet { styleField() } }

    /// Undo for the marks, and a separate one for the letters of a text while it's being typed.
    private let marksUndo = UndoManager()
    private let typingUndo = UndoManager()
    override var undoManager: UndoManager? { field == nil ? marksUndo : typingUndo }

    private var stroke: Stroke?
    private var dragged: (mark: TextMark, start: NSPoint, offset: NSSize, hasMoved: Bool)?
    private(set) var field: NSTextField?
    private var edited: TextMark?  // the text that the field is a new version of

    var hasTypedText: Bool { field.map { !typedText($0).isEmpty } ?? false }

    init(image: NSBitmapImageRep) {
        self.image = image
        super.init(frame: NSRect(origin: .zero, size: image.size))
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds)
        for mark in marks where mark !== edited {
            if let dragged, dragged.mark === mark { dragged.mark.moved(by: dragged.offset).draw() } else { mark.draw() }
        }
        stroke?.draw()
    }

    override func resetCursorRects() {
        let cursor: NSCursor = switch tool {
        case .move: .openHand
        case .pen: .crosshair
        case .text: .iBeam
        }
        addCursorRect(visibleRect, cursor: cursor)
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if field != nil {  // a click outside the text being typed only finishes it
            endTyping()
            return
        }
        switch tool {
        case .move: break
        case .pen:
            stroke = Stroke(color: color, start: point)
            needsDisplay = true
        case .text:
            let hit = marks.reversed().lazy.compactMap { $0 as? TextMark }.first { $0.frame.contains(point) }
            if let hit {
                dragged = (hit, point, .zero, false)
            } else {
                let height = TextMark(text: " ", color: color, size: textSize, origin: .zero).frame.height
                startTyping("", at: NSPoint(x: point.x, y: point.y - height / 2))
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let stroke {
            stroke.path.line(to: point)
            needsDisplay = true
        } else if var dragged {
            dragged.offset = NSSize(width: point.x - dragged.start.x, height: point.y - dragged.start.y)
            // A shaky click isn't a drag.
            let distance = hypot(dragged.offset.width, dragged.offset.height) * (enclosingScrollView?.magnification ?? 1)
            if distance > 3 { dragged.hasMoved = true }
            guard dragged.hasMoved else { return }
            self.dragged = dragged
            needsDisplay = true
        } else if tool == .move, let scroll = enclosingScrollView {
            let clip = scroll.contentView
            var origin = clip.bounds.origin
            origin.x -= event.deltaX / scroll.magnification
            origin.y += event.deltaY / scroll.magnification
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let stroke {
            self.stroke = nil
            setMarks(marks + [stroke])
        } else if let dragged {
            self.dragged = nil
            if dragged.hasMoved {
                replace(dragged.mark, with: dragged.mark.moved(by: dragged.offset))
            } else {
                edit(dragged.mark)
            }
        }
    }

    // MARK: - Typing

    /// Opens a text that's already on the image for editing.
    private func edit(_ mark: TextMark) {
        color = mark.color
        textSize = mark.size
        edited = mark
        startTyping(mark.text, at: mark.origin)
        onChange()
        needsDisplay = true
    }

    private func startTyping(_ text: String, at origin: NSPoint) {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = "Text"
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setFrameOrigin(NSPoint(x: origin.x - Self.fieldInset, y: origin.y))
        self.field = field
        styleField()
        addSubview(field)
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
    }

    /// How far a text field sets its text in from its left edge.
    private static let fieldInset: CGFloat = 2

    private func typedText(_ field: NSTextField) -> String { field.currentEditor()?.string ?? field.stringValue }

    private func styleField() {
        guard let field else { return }
        field.font = TextMark.font(textSize)
        field.textColor = color
        (field.currentEditor() as? NSTextView)?.insertionPointColor = color
        let text = typedText(field)
        let size = TextMark(text: text.isEmpty ? "Text" : text, color: color, size: textSize, origin: .zero).frame.size
        field.setFrameSize(NSSize(width: size.width + textSize + 2 * Self.fieldInset, height: size.height))
    }

    /// Puts the typed text on the image, or with `keep` false drops the change. An edited text left empty is removed.
    func endTyping(keep: Bool = true) {
        guard let field else { return }
        let text = typedText(field).trimmingCharacters(in: .whitespacesAndNewlines)
        let old = edited
        self.field = nil
        edited = nil
        field.delegate = nil
        if field.currentEditor() != nil { window?.makeFirstResponder(self) }
        let origin = NSPoint(x: field.frame.minX + Self.fieldInset, y: field.frame.minY)
        field.removeFromSuperview()
        typingUndo.removeAllActions()

        let new = text.isEmpty ? nil : TextMark(text: text, color: color, size: textSize, origin: origin)
        let isSame = old != nil && old?.text == text && old?.color == color && old?.size == textSize
        if keep && !isSame && (old != nil || new != nil) { replace(old, with: new) }
        needsDisplay = true
        onChange()
    }

    func controlTextDidChange(_ notification: Notification) {
        styleField()
        onChange()
    }

    func controlTextDidEndEditing(_ notification: Notification) { endTyping() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline): endTyping()
        case #selector(NSResponder.cancelOperation): endTyping(keep: false)
        default: return false
        }
        return true
    }

    // MARK: - Marks

    /// Puts `new` where `old` was, or on top without an `old`. Without a `new`, `old` is removed.
    private func replace(_ old: Mark?, with new: Mark?) {
        var list = marks
        if let index = list.firstIndex(where: { $0 === old }) {
            list.remove(at: index)
            if let new { list.insert(new, at: index) }
        } else if let new {
            list.append(new)
        }
        setMarks(list)
    }

    private func setMarks(_ new: [Mark]) {
        let old = marks
        marksUndo.registerUndo(withTarget: self) { canvas in
            MainActor.assumeIsolated { canvas.setMarks(old) }
        }
        marks = new
        needsDisplay = true
        onChange()
    }

    /// The image with the marks drawn in, at its full resolution.
    func rendered() -> NSBitmapImageRep? {
        guard let cg = image.cgImage else { return nil }
        let space = cg.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        context.scaleBy(x: CGFloat(cg.width) / bounds.width, y: CGFloat(cg.height) / bounds.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        marks.forEach { $0.draw() }
        NSGraphicsContext.restoreGraphicsState()
        guard let result = context.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: result)
        rep.size = image.size  // keeps the Retina resolution in the file
        return rep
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

/// A window that shows one capture, with a pen, a text tool and zoom controls. Saving writes a copy beside the capture, named
/// "… edited.png", so that the capture itself is never changed.
@MainActor
final class ViewerController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let canvas: CanvasView
    let scroll = NSScrollView()
    let editedFile: URL
    var onClose: () -> Void = {}

    private let penButton = NSButton()
    private let textButton = NSButton()
    private let sizeMenu = NSPopUpButton()
    private let colorWell = NSColorWell(style: .minimal)
    private let zoomLabel = NSTextField(labelWithString: "100%")
    private let saveButton = NSButton()
    private var savedMarks: [Mark] = []

    var hasUnsavedDrawing: Bool { canvas.hasTypedText || !canvas.marks.elementsEqual(savedMarks, by: { $0 === $1 }) }

    init?(file: URL) {
        guard let data = try? Data(contentsOf: file), let image = NSBitmapImageRep(data: data),
              image.size.width > 0, image.size.height > 0 else { return nil }
        canvas = CanvasView(image: image)
        editedFile = file.deletingLastPathComponent()
            .appendingPathComponent(file.deletingPathExtension().lastPathComponent + " edited.png")

        let barHeight: CGFloat = 44
        let area = NSScreen.underMouse?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let size = NSSize(width: min(max(image.size.width + 40, 680), area.width * 0.8),
                          height: min(max(image.size.height + 40 + barHeight, 360), area.height * 0.8))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Opens on the desktop in use, over a full-screen app too.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.title = file.deletingPathExtension().lastPathComponent
        window.contentMinSize = NSSize(width: 640, height: 240)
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

        let menu = NSMenu()
        menu.addItem(withTitle: "Copy Image", action: #selector(copy(_:)), keyEquivalent: "").target = self
        canvas.menu = menu
        canvas.onChange = { [weak self] in self?.drawingChanged() }
        window.makeFirstResponder(canvas)
        zoomToFit(nil)
        drawingChanged()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func makeBar() -> NSView {
        setUp(penButton, "Pen", "pencil.tip", "Draw on the image.")
        setUp(textButton, "Text", "textformat", "Click the image to type. Drag a text to move it, click it to edit it.")
        penButton.state = .on

        for size in [12, 18, 24, 36, 48, 72, 96] {
            sizeMenu.addItem(withTitle: "\(size) pt")
            sizeMenu.lastItem?.tag = size
        }
        sizeMenu.selectItem(withTag: Int(canvas.textSize))
        sizeMenu.toolTip = "Text size"
        sizeMenu.target = self
        sizeMenu.action = #selector(pickSize)

        colorWell.color = canvas.color
        colorWell.toolTip = "Pen and text color"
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
        bar.addView(textButton, in: .leading)
        bar.addView(colorWell, in: .leading)
        bar.addView(sizeMenu, in: .leading)
        bar.addView(symbolButton("minus.magnifyingglass", "Zoom Out", #selector(zoomOut)), in: .center)
        bar.addView(zoomLabel, in: .center)
        bar.addView(symbolButton("plus.magnifyingglass", "Zoom In", #selector(zoomIn)), in: .center)
        bar.addView(fit, in: .center)
        bar.addView(saveButton, in: .trailing)
        return bar
    }

    private func setUp(_ button: NSButton, _ title: String, _ symbol: String, _ help: String) {
        button.setButtonType(.pushOnPushOff)
        button.bezelStyle = .rounded
        button.title = title
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.toolTip = help + " With Pen and Text both off, drag to move the image."
        button.target = self
        button.action = #selector(pickTool)
    }

    private func symbolButton(_ symbol: String, _ name: String, _ action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)!
        let button = NSButton(image: image, target: self, action: action)
        button.toolTip = name
        return button
    }

    // MARK: - Pen and text

    /// Pen and Text turn each other off; turning off the one that's on leaves neither.
    @objc private func pickTool(_ sender: NSButton) {
        select(sender.state == .off ? .move : sender === penButton ? .pen : .text)
    }

    func select(_ tool: Tool) {
        penButton.state = tool == .pen ? .on : .off
        textButton.state = tool == .text ? .on : .off
        canvas.tool = tool
    }

    @objc private func pickColor() {
        canvas.color = colorWell.color
        if canvas.tool == .move { select(.pen) }
    }

    @objc private func pickSize() {
        canvas.textSize = CGFloat(sizeMenu.selectedTag())
        if canvas.tool != .text { select(.text) }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { canvas.undoManager }

    private func drawingChanged() {
        // Opening a text for editing picks its color and size.
        if colorWell.color != canvas.color { colorWell.color = canvas.color }
        sizeMenu.selectItem(withTag: Int(canvas.textSize))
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

    // MARK: - Copying

    /// Cmd+C comes here too, except while a text is being typed: then the text field takes it, for its own letters.
    @objc func copy(_ sender: Any?) {
        if !copyImage(to: .general) { NSSound.beep() }
    }

    /// Copies the image with its marks, as PNG and, for apps that don't take that, TIFF.
    func copyImage(to pasteboard: NSPasteboard) -> Bool {
        canvas.endTyping()
        guard let image = canvas.rendered(), let png = image.representation(using: .png, properties: [:]) else {
            return false
        }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = image.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    // MARK: - Saving and closing

    @objc func saveDrawing(_ sender: Any?) { _ = save() }

    private func save() -> Bool {
        canvas.endTyping()
        do {
            guard let data = canvas.rendered()?.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: editedFile, options: .atomic)
            savedMarks = canvas.marks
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
