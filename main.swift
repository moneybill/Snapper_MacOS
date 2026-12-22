import AppKit
import AVFoundation
import ServiceManagement

/// Snapper: a menu bar app that saves screenshots and screen recordings to ~/Documents/Snapper.
/// Screenshots are taken by macOS's own `screencapture` tool, so Capture Area has the system's crosshair
/// (drag to select, Esc to cancel).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var isCapturing = false
    private var viewers: [ViewerController] = []
    private var players: [PlayerController] = []
    private var recording: VideoRecording?
    private var isQuitting = false

    private let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Snapper", isDirectory: true)

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Snapper")

        let menu = NSMenu()
        add("Capture Screen", #selector(captureScreen), to: menu)
        add("Capture Area", #selector(captureArea), to: menu)
        menu.addItem(.separator())
        add("Video Capture Screen", #selector(recordScreen), to: menu)
        add("Video Capture Area", #selector(recordArea), to: menu)
        menu.addItem(.separator())
        add("Open Snapper Folder", #selector(openFolder), to: menu)
        menu.addItem(.separator())
        add("Launch at Startup", #selector(toggleLaunchAtStartup), to: menu)
        add("Quit Snapper", #selector(quit), to: menu)
        statusItem.menu = menu
        NSApp.mainMenu = makeShortcutMenu()
    }

    /// Never seen, as Snapper has no menu bar of its own, but it gives the viewer its keyboard shortcuts.
    private func makeShortcutMenu() -> NSMenu {
        let items: [(String, Selector, String)] = [
            ("Save Copy", #selector(ViewerController.saveDrawing), "s"),
            ("Close", #selector(NSWindow.performClose), "w"),
            ("Undo", Selector(("undo:")), "z"),
            ("Redo", Selector(("redo:")), "Z"),
            ("Cut", #selector(NSText.cut), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste), "v"),
            ("Select All", #selector(NSText.selectAll), "a"),
            ("Zoom In", #selector(ViewerController.zoomIn), "+"),
            ("Zoom In", #selector(ViewerController.zoomIn), "="),
            ("Zoom Out", #selector(ViewerController.zoomOut), "-"),
            ("Actual Size", #selector(ViewerController.zoomActualSize), "0"),
            ("Zoom to Fit", #selector(ViewerController.zoomToFit), "9"),
        ]
        let menu = NSMenu()
        for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
        let main = NSMenu()
        main.addItem(withTitle: "Viewer", action: nil, keyEquivalent: "").submenu = menu
        return main
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for viewer in viewers where !viewer.confirmClose() { return .terminateCancel }
        guard let recording else { return .terminateNow }
        // Finish the recording's file first; record() then lets the app quit.
        isQuitting = true
        recording.stop()
        return .terminateLater
    }

    private func showViewer(for file: URL) {
        guard let viewer = ViewerController(file: file) else {
            showError("Snapper couldn't open the capture.", "It was saved as \(file.path).")
            return
        }
        viewer.onClose = { [weak self, weak viewer] in self?.viewers.removeAll { $0 === viewer } }
        viewers.append(viewer)
        viewer.window?.bringToFront()
    }

    private func add(_ title: String, _ action: Selector, to menu: NSMenu) {
        menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleLaunchAtStartup) {
            // Read each time the menu opens, since it can also be changed in System Settings. A dash means that it's
            // turned on here but not allowed there.
            switch SMAppService.mainApp.status {
            case .enabled: item.state = .on
            case .requiresApproval: item.state = .mixed
            default: item.state = .off
            }
        }
        let captures = [#selector(captureScreen), #selector(captureArea), #selector(recordScreen), #selector(recordArea)]
        return !(isCapturing && captures.contains { $0 == item.action })
    }

    // MARK: - Menu actions

    /// Captures the whole of the display the pointer is on.
    @objc private func captureScreen() {
        guard let point = CGEvent(source: nil)?.location else { return }
        var display = CGMainDisplayID()
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &display, &count)
        let r = CGDisplayBounds(count > 0 ? display : CGMainDisplayID())
        let rect = [r.minX, r.minY, r.width, r.height].map { String(Int($0)) }.joined(separator: ",")
        capture(["-R\(rect)"], cancellable: false)
    }

    /// Lets the user drag out a rectangle and captures that.
    @objc private func captureArea() {
        capture(["-i", "-s"], cancellable: true)
    }

    @objc private func openFolder() {
        do {
            try makeFolder()
            NSWorkspace.shared.open(folder)
        } catch {
            showError("Snapper couldn't open its folder.", error.localizedDescription)
        }
    }

    /// Adds Snapper to the user's login items, or takes it out.
    @objc private func toggleLaunchAtStartup() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            showError("Snapper couldn't change its startup setting.", error.localizedDescription)
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Capturing

    /// Whether a capture can start: none is under way, macOS allows it and the folder is there.
    private func isReadyToCapture() -> Bool {
        guard !isCapturing else { return false }
        guard CGPreflightScreenCaptureAccess() else {
            // Shows the system's prompt the first time; after that only System Settings can change it.
            if !CGRequestScreenCaptureAccess() { showPermissionHelp() }
            return false
        }
        do {
            try makeFolder()
        } catch {
            showError("Snapper couldn't create its folder.", error.localizedDescription)
            return false
        }
        return true
    }

    private func capture(_ arguments: [String], cancellable: Bool) {
        guard isReadyToCapture() else { return }
        isCapturing = true
        let file = newFileURL("png")
        Task {
            defer { isCapturing = false }
            // Give the menu time to fade, so that it isn't in the picture.
            try? await Task.sleep(for: .milliseconds(300))
            do {
                let message = try await runScreencapture(arguments + ["-t", "png", file.path])
                if FileManager.default.fileExists(atPath: file.path) {
                    showViewer(for: file)
                    return
                }
                // No file and no message from an area capture means that the user pressed Esc.
                if cancellable && message.isEmpty { return }
                showError("Snapper couldn't save the capture.", message)
            } catch {
                showError("Snapper couldn't start the capture.", error.localizedDescription)
            }
        }
    }

    /// Runs `screencapture` to its end and returns what it wrote to its error output.
    private func runScreencapture(_ arguments: [String]) async throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { _ in done.resume() }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                done.resume(throwing: error)
            }
        }
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Recording

    /// Records the whole of the display the pointer is on.
    @objc private func recordScreen() {
        guard let screen = NSScreen.underMouse, isReadyToCapture() else { return }
        isCapturing = true
        Task {
            await record(screen: screen, area: nil)
            isCapturing = false
        }
    }

    /// Lets the user drag out a rectangle and records that.
    @objc private func recordArea() {
        guard isReadyToCapture() else { return }
        isCapturing = true
        Task {
            if let picked = await AreaSelector().select() { await record(screen: picked.screen, area: picked.rect) }
            isCapturing = false
        }
    }

    private func record(screen: NSScreen, area: NSRect?) async {
        let file = newFileURL("mp4")
        let recording = VideoRecording(screen: screen, area: area, file: file)
        self.recording = recording
        var failure: Error?
        var isSaved = false
        do { isSaved = try await recording.run() } catch { failure = error }
        self.recording = nil

        if let failure { showError("Snapper couldn't record the video.", failure.localizedDescription) }
        if isQuitting {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else if isSaved {
            await showPlayer(for: file)
        }
    }

    private func showPlayer(for file: URL) async {
        guard let track = try? await AVURLAsset(url: file).loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize), size.width > 0, size.height > 0 else {
            showError("Snapper couldn't open the recording.", "Its file is \(file.path).")
            return
        }
        let player = PlayerController(file: file, videoSize: size)
        player.onClose = { [weak self, weak player] in self?.players.removeAll { $0 === player } }
        players.append(player)
        player.window?.bringToFront()
    }

    // MARK: - Files

    private func makeFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// A name from the date and time, numbered if there's already a capture from the same second.
    private func newFileURL(_ type: String) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "Snapper \(formatter.string(from: Date()))"
        var url = folder.appendingPathComponent("\(name).\(type)")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) (\(number)).\(type)")
            number += 1
        }
        return url
    }

    // MARK: - Alerts

    private func showPermissionHelp() {
        let alert = NSAlert()
        alert.messageText = "Snapper needs permission to record the screen."
        alert.informativeText = "Turn on Snapper in System Settings > Privacy & Security > "
            + "Screen & System Audio Recording, then quit Snapper and open it again."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func showError(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate()
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
