import AppKit
import AVKit
@preconcurrency import ScreenCaptureKit

/// A borderless window that floats over every app and never makes Snapper the active app, so that what is being
/// recorded keeps its focus.
@MainActor
final class OverlayPanel: NSPanel {
    var takesKeys = false
    override var canBecomeKey: Bool { takesKeys }

    init(frame: NSRect, view: NSView) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        canHide = false  // an area can be chosen while Snapper's own windows are hidden
        isOpaque = false
        backgroundColor = .clear
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = view
        setFrame(frame, display: false)
    }
}

// MARK: - Taking a picture

/// The size in pixels that a capture of an area comes out at.
func pixelSize(of size: NSSize, scale: CGFloat, isVideo: Bool) -> (width: Int, height: Int) {
    guard isVideo else { return (Int(size.width * scale), Int(size.height * scale)) }
    // H.264, which plays everywhere, goes no larger than about 4096 x 2304, so bigger areas are scaled down. It also
    // needs even sizes.
    let scale = min(scale, 4096 / size.width, 2304 / size.height)
    return (Int(size.width * scale) / 2 * 2, Int(size.height * scale) / 2 * 2)
}

/// What to capture of a screen and how, with the windows in `excluded` left out.
@MainActor
private func captureSetup(_ area: ScreenArea, excluding excluded: [NSWindow] = [],
                          isVideo: Bool = false) async throws -> (SCContentFilter, SCStreamConfiguration) {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    let screen = area.screen
    let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    guard let display = content.displays.first(where: { $0.displayID == id }) else {
        throw CocoaError(.featureUnsupported)
    }
    let numbers = excluded.map { CGWindowID($0.windowNumber) }
    let filter = SCContentFilter(display: display,
                                 excludingWindows: content.windows.filter { numbers.contains($0.windowID) })

    let config = SCStreamConfiguration()
    let rect = area.rect
    // From the screen's top left corner, where AppKit counts from the bottom left.
    config.sourceRect = CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY,
                               width: rect.width, height: rect.height)
    (config.width, config.height) = pixelSize(of: rect.size, scale: CGFloat(filter.pointPixelScale), isVideo: isVideo)
    config.scalesToFit = true
    config.captureResolution = .best
    return (filter, config)
}

/// A PNG of the area, at the screen's full resolution and without the pointer.
@MainActor
func takeScreenshot(of area: ScreenArea) async throws -> Data {
    let (filter, config) = try await captureSetup(area)
    config.showsCursor = false
    let image = NSBitmapImageRep(cgImage: try await SCScreenshotManager.captureImage(contentFilter: filter,
                                                                                     configuration: config))
    image.size = area.rect.size  // marks a Retina picture as one
    guard let data = image.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return data
}

// MARK: - Choosing an area

/// A rectangle, in global coordinates, on one screen.
@MainActor
struct ScreenArea {
    let screen: NSScreen
    let rect: NSRect
}

/// Dims every screen and lets the user drag out a rectangle on one of them. Esc cancels.
@MainActor
final class AreaSelector {
    private(set) var panels: [OverlayPanel] = []
    private let isVideo: Bool
    private var continuation: CheckedContinuation<ScreenArea?, Never>?

    init(isVideo: Bool) { self.isVideo = isVideo }

    /// Nil if cancelled.
    func select() async -> ScreenArea? {
        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let view = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.scale = screen.backingScaleFactor
            view.isVideo = isVideo
            if screen.hasMouse {
                view.pointer = NSPoint(x: mouse.x - screen.frame.minX, y: mouse.y - screen.frame.minY)
            }
            view.onDone = { [weak self] rect in
                self?.finish(rect.map {
                    ScreenArea(screen: screen, rect: $0.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY))
                })
            }
            let panel = OverlayPanel(frame: screen.frame, view: view)
            panel.level = .screenSaver
            panel.takesKeys = true
            panel.orderFrontRegardless()
            panel.makeFirstResponder(view)
            panels.append(panel)
            if screen.hasMouse { panel.makeKey() }
        }
        return await withCheckedContinuation { continuation = $0 }
    }

    private func finish(_ result: ScreenArea?) {
        panels.forEach { $0.close() }
        panels = []
        continuation?.resume(returning: result)
        continuation = nil
    }
}

/// The dimmed screen that an area is dragged out on, with lines through the pointer and, beside it, the size that the
/// picture or video will have.
@MainActor
final class SelectionView: NSView {
    var onDone: (NSRect?) -> Void = { _ in }
    /// The screen's pixels to a point, and what the area is for: both go into the size shown.
    var scale: CGFloat = 1
    var isVideo = false
    /// Nil while the pointer is on another screen.
    var pointer: NSPoint? { didSet { needsDisplay = true } }
    private var start: NSPoint?
    private(set) var selection = NSRect.zero

    private static let highlight = NSColor(srgbRed: 1, green: 0.54, blue: 0.41, alpha: 1)

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate,
                                                              .activeAlways, .inVisibleRect], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }

    /// What the label beside the pointer says.
    var labelText: String {
        guard !selection.isEmpty else { return "Drag to select an area  ·  Esc to cancel" }
        let size = pixelSize(of: selection.size, scale: scale, isVideo: isVideo)
        return "\(size.width) × \(size.height)"
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.45).setFill()
        bounds.fill()
        if !selection.isEmpty {
            // Not wholly clear: a clear part of a window lets clicks through to what is under it.
            NSColor.black.withAlphaComponent(0.01).setFill()
            selection.fill(using: .copy)
        }
        if let pointer { drawGuides(through: pointer) }
        if !selection.isEmpty { drawOutline() }
        if let pointer { drawLabel(beside: pointer) }
    }

    /// Lines across the whole screen, which stop at the selection so that they don't cross what's being captured.
    private func drawGuides(through point: NSPoint) {
        NSGraphicsContext.saveGraphicsState()
        if !selection.isEmpty {
            let outside = NSBezierPath(rect: bounds)
            outside.appendRect(selection)
            outside.windingRule = .evenOdd
            outside.addClip()
        }
        Self.highlight.withAlphaComponent(0.8).setFill()
        NSRect(x: bounds.minX, y: point.y - 0.5, width: bounds.width, height: 1).fill(using: .sourceOver)
        NSRect(x: point.x - 0.5, y: bounds.minY, width: 1, height: bounds.height).fill(using: .sourceOver)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Bright dashes on black, just outside the area, to show on any background.
    private func drawOutline() {
        let outline = NSBezierPath(rect: selection.insetBy(dx: -1, dy: -1))
        outline.lineWidth = 2
        NSColor.black.setStroke()
        outline.stroke()
        outline.setLineDash([8, 5], count: 2, phase: 0)
        Self.highlight.setStroke()
        outline.stroke()
    }

    /// Below and to the right of the pointer, or on its other side near the screen's edges.
    private func drawLabel(beside point: NSPoint) {
        let text = NSAttributedString(string: labelText, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white])
        let size = NSSize(width: text.size().width + 20, height: text.size().height + 10)
        let gap: CGFloat = 14
        var box = NSRect(x: point.x + gap, y: point.y - gap - size.height, width: size.width, height: size.height)
        if box.maxX > bounds.maxX { box.origin.x = point.x - gap - size.width }
        if box.minY < bounds.minY { box.origin.y = point.y + gap }
        NSColor.black.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        text.draw(at: NSPoint(x: box.minX + 10, y: box.minY + 5))
    }

    // MARK: Mouse and keys

    /// Where the pointer is, kept on this screen though a drag may go past its edge.
    private func location(of event: NSEvent) -> NSPoint {
        let point = convert(event.locationInWindow, from: nil)
        return NSPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
    }

    override func mouseEntered(with event: NSEvent) { pointer = location(of: event) }
    override func mouseMoved(with event: NSEvent) { pointer = location(of: event) }
    override func mouseExited(with event: NSEvent) { if start == nil { pointer = nil } }

    override func mouseDown(with event: NSEvent) {
        pointer = location(of: event)
        start = pointer
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let end = location(of: event)
        pointer = end
        selection = NSRect(x: min(start.x, end.x), y: min(start.y, end.y),
                           width: abs(end.x - start.x), height: abs(end.y - start.y)).integral.intersection(bounds)
    }

    override func mouseUp(with event: NSEvent) {
        start = nil
        if selection.width >= 16 && selection.height >= 16 {
            onDone(selection)
        } else {  // a click or a slip: let the user drag again
            selection = .zero
            needsDisplay = true
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onDone(nil) }  // Esc
    }
}

// MARK: - What shows while recording

/// Works on the first click though Snapper isn't the active app.
final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class CountdownView: NSView {
    var number = 3 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 24, yRadius: 24).fill()
        let text = NSAttributedString(string: "\(number)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 80, weight: .bold), .foregroundColor: NSColor.white])
        let size = text.size()
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}

/// A red line just outside the area being recorded.
final class BorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemRed.setStroke()
        let path = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
        path.lineWidth = 2
        path.stroke()
    }
}

// MARK: - Recording

/// One recording, from its countdown to its finished MP4. The bar, the countdown and the border are left out of it.
@MainActor
final class VideoRecording: NSObject {
    private enum Phase { case countdown, starting, recording, stopping }

    let bar: OverlayPanel
    let stopButton = FirstClickButton()
    private let label = NSTextField(labelWithString: "")
    private let dot = NSImageView()
    private let countdownView = CountdownView()
    private let countdown: OverlayPanel
    private let border: OverlayPanel?

    private let area: ScreenArea
    private let file: URL
    private var phase = Phase.countdown
    private var stopRequested = false
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var outcome: Result<Void, Error>?
    private var waiting: CheckedContinuation<Void, Error>?

    init(area: ScreenArea, isWholeScreen: Bool, file: URL) {
        self.area = area
        self.file = file

        let around = area.rect
        countdown = OverlayPanel(frame: NSRect(x: around.midX - 70, y: around.midY - 70, width: 140, height: 140),
                                 view: countdownView)
        countdown.ignoresMouseEvents = true
        border = isWholeScreen ? nil : OverlayPanel(frame: around.insetBy(dx: -2, dy: -2), view: BorderView())
        border?.ignoresMouseEvents = true

        let size = NSSize(width: 230, height: 44)
        let visible = area.screen.visibleFrame
        var origin = NSPoint(x: around.midX - size.width / 2, y: visible.minY + 24)
        if !isWholeScreen {
            if around.minY - size.height - 12 >= visible.minY {
                origin.y = around.minY - size.height - 12
            } else if around.maxY + 12 + size.height <= visible.maxY {
                origin.y = around.maxY + 12
            }
        }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)

        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        bar = OverlayPanel(frame: NSRect(origin: origin, size: size), view: background)
        bar.hasShadow = true
        bar.isMovableByWindowBackground = true
        super.init()

        dot.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Recording")
        dot.contentTintColor = .secondaryLabelColor
        label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        stopButton.title = "Cancel"
        stopButton.bezelStyle = .rounded
        stopButton.target = self
        stopButton.action = #selector(stop)
        let row = NSStackView()
        row.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 12)
        row.addView(dot, in: .leading)
        row.addView(label, in: .leading)
        row.addView(stopButton, in: .trailing)
        row.frame = background.bounds
        row.autoresizingMask = [.width, .height]
        background.addSubview(row)
    }

    /// Runs the recording to its end. False if it was cancelled during the countdown.
    func run() async throws -> Bool {
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled],
                                                             reason: "Recording the screen")
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            [bar, countdown, border].forEach { $0?.close() }
        }
        label.stringValue = "Starting in 3"
        [border, countdown, bar].forEach { $0?.orderFrontRegardless() }
        let stream = try await makeStream()

        for number in [3, 2, 1] {
            countdownView.number = number
            label.stringValue = "Starting in \(number)"
            let end = ContinuousClock.now + .seconds(1)
            while ContinuousClock.now < end {
                if stopRequested { return false }
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        if stopRequested { return false }
        countdown.orderOut(nil)

        phase = .starting
        stopButton.title = "Stop"
        label.stringValue = "0:00"
        try await stream.startCapture()
        phase = .recording
        dot.contentTintColor = .systemRed
        if stopRequested { stop() }

        let began = ContinuousClock.now
        let clock = Task { [weak self] in
            while !Task.isCancelled {
                let seconds = Int((ContinuousClock.now - began).components.seconds)
                self?.label.stringValue = String(format: "%d:%02d", seconds / 60, seconds % 60)
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { clock.cancel() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            if let outcome { done.resume(with: outcome) } else { waiting = done }
        }
        return true
    }

    /// Cancels during the countdown; after it, ends the recording and finishes its file.
    @objc func stop() {
        stopRequested = true
        guard phase == .recording, let stream else { return }
        phase = .stopping
        stopButton.isEnabled = false
        Task {
            do {
                try await stream.stopCapture()
            } catch {
                finish(.failure(error))
            }
            await finishLate(.failure(CocoaError(.fileWriteUnknown)), after: .seconds(15))
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        guard outcome == nil else { return }
        outcome = result
        waiting?.resume(with: result)
        waiting = nil
    }

    /// Ends with `result` unless the recorder reports its own end first.
    private func finishLate(_ result: Result<Void, Error>, after delay: Duration) async {
        try? await Task.sleep(for: delay)
        finish(result)
    }

    private func makeStream() async throws -> SCStream {
        let (filter, config) = try await captureSetup(area, excluding: [bar, countdown, border].compactMap { $0 },
                                                      isVideo: true)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.showsCursor = true

        let recording = SCRecordingOutputConfiguration()
        recording.outputURL = file
        recording.outputFileType = .mp4
        recording.videoCodecType = .h264
        let output = SCRecordingOutput(configuration: recording, delegate: self)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addRecordingOutput(output)
        self.output = output
        self.stream = stream
        return stream
    }
}

extension VideoRecording: SCStreamDelegate, SCRecordingOutputDelegate {
    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in finish(.success(())) }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in finish(.failure(error)) }
    }

    /// Also called when the user stops the recording from macOS's own menu bar item, which isn't a failure.
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let byUser = (error as? SCStreamError)?.code == .userStopped
        // The file is finished just after this, which normally ends the recording first.
        Task { @MainActor in await finishLate(byUser ? .success(()) : .failure(error), after: .seconds(3)) }
    }
}

// MARK: - Playing it back

/// A window that plays a finished recording.
@MainActor
final class PlayerController: NSWindowController, NSWindowDelegate {
    var onClose: () -> Void = {}
    private let player: AVPlayer

    init(file: URL, videoSize: NSSize) {
        player = AVPlayer(url: file)
        let area = NSScreen.underMouse?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let scale = min(1, area.width * 0.8 / videoSize.width, area.height * 0.8 / videoSize.height)
        let size = NSSize(width: max(videoSize.width * scale, 480), height: max(videoSize.height * scale, 270))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.title = file.deletingPathExtension().lastPathComponent
        window.contentMinSize = NSSize(width: 320, height: 180)
        // Not in contentRect, which counts from the main screen whichever screen it lies on.
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        super.init(window: window)
        window.delegate = self
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        window.contentView = view
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        player.pause()
        onClose()
    }
}
