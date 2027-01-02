import AppKit
import AVFoundation

/// Snapper: a menu bar app that saves screenshots and screen recordings to a folder the user chooses.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var isCapturing = false
    private var viewers: [ViewerController] = [] { didSet { updateDockIcon() } }
    private var players: [PlayerController] = [] { didSet { updateDockIcon() } }
    private var recording: VideoRecording?
    private var isQuitting = false
    private var dockIconChanged = ContinuousClock.now

    private lazy var preferences = PreferencesController(openFolder: { [weak self] in self?.openFolder() })
    private var isPreferencesOpen = false { didSet { updateDockIcon() } }

    func applicationDidFinishLaunching(_ notification: Notification) {
        TipJar.finishLateTips()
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
        add("Preferences…", #selector(openPreferences), to: menu)
        add("Quit Snapper", #selector(quit), to: menu)
        statusItem.menu = menu
        NSApp.mainMenu = makeMainMenu()
    }

    /// While a capture or Preferences is open, Snapper is in the Dock and the app switcher, so that there's a way back
    /// to it.
    private func updateDockIcon() {
        let isNeeded = !viewers.isEmpty || !players.isEmpty || isPreferencesOpen
        let policy: NSApplication.ActivationPolicy = isNeeded ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        dockIconChanged = .now
    }

    /// Brings a window just opened to the front. Soon after Snapper gets its Dock icon macOS would leave the last app's
    /// menus showing, so this waits for that first.
    private func present(_ window: NSWindow?) async {
        try? await Task.sleep(until: dockIconChanged + .milliseconds(150))
        window?.bringToFront()
    }

    @objc private func preferencesClosed() {
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: preferences.window)
        isPreferencesOpen = false
    }

    /// Seen only while Snapper is in the Dock, but its keyboard shortcuts always work.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        @discardableResult
        func add(_ title: String, _ items: [(String, Selector, String)?]) -> NSMenu {
            let menu = NSMenu(title: title)
            for item in items {
                if let (title, action, key) = item {
                    menu.addItem(withTitle: title, action: action, keyEquivalent: key)
                } else {
                    menu.addItem(.separator())
                }
            }
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        add("Snapper", [
            ("Preferences…", #selector(openPreferences), ","),
            nil,
            ("Hide Snapper", #selector(NSApplication.hide), "h"),
            nil,
            ("Quit Snapper", #selector(quit), "q"),
        ])
        add("File", [
            ("Save Copy", #selector(ViewerController.saveDrawing), "s"),
            ("Open Snapper Folder", #selector(openFolder), ""),
            nil,
            ("Close", #selector(NSWindow.performClose), "w"),
        ])
        add("Edit", [
            ("Undo", Selector(("undo:")), "z"),
            ("Redo", Selector(("redo:")), "Z"),
            nil,
            ("Cut", #selector(NSText.cut), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste), "v"),
            ("Select All", #selector(NSText.selectAll), "a"),
        ])
        let view = add("View", [
            ("Zoom In", #selector(ViewerController.zoomIn), "+"),
            ("Zoom Out", #selector(ViewerController.zoomOut), "-"),
            ("Actual Size", #selector(ViewerController.zoomActualSize), "0"),
            ("Zoom to Fit", #selector(ViewerController.zoomToFit), "9"),
        ])
        // Command and the + key without Shift.
        let zoomIn = view.addItem(withTitle: "Zoom In", action: #selector(ViewerController.zoomIn), keyEquivalent: "=")
        zoomIn.isHidden = true
        zoomIn.allowsKeyEquivalentWhenHidden = true
        // macOS lists the open captures in this one.
        NSApp.windowsMenu = add("Window", [
            ("Minimize", #selector(NSWindow.performMiniaturize), "m"),
            ("Bring All to Front", #selector(NSApplication.arrangeInFront), ""),
        ])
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

    private func showViewer(for file: URL) async {
        guard let viewer = ViewerController(file: file) else {
            showError("Snapper couldn't open the capture.", "It was saved as \(file.path).")
            return
        }
        viewer.onClose = { [weak self, weak viewer] in self?.viewers.removeAll { $0 === viewer } }
        viewers.append(viewer)
        await present(viewer.window)
    }

    private func add(_ title: String, _ action: Selector, to menu: NSMenu) {
        menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let captures = [#selector(captureScreen), #selector(captureArea), #selector(recordScreen), #selector(recordArea)]
        return !(isCapturing && captures.contains { $0 == item.action })
    }

    // MARK: - Menu actions

    /// Captures the whole of the display the pointer is on.
    @objc private func captureScreen() {
        guard let screen = NSScreen.underMouse, isReadyToCapture() else { return }
        isCapturing = true
        Task {
            // Give the menu time to fade, so that it isn't in the picture.
            try? await Task.sleep(for: .milliseconds(300))
            await capture(ScreenArea(screen: screen, rect: screen.frame))
            isCapturing = false
        }
    }

    /// Lets the user drag out a rectangle and captures that.
    @objc private func captureArea() {
        guard isReadyToCapture() else { return }
        isCapturing = true
        Task {
            if let area = await AreaSelector(isVideo: false).select() {
                // Time for the dimming to go.
                try? await Task.sleep(for: .milliseconds(150))
                await capture(area)
            }
            isCapturing = false
        }
    }

    @objc private func openFolder() {
        guard let folder = DataFolder.url ?? DataFolder.askForFirst() else { return }
        NSWorkspace.shared.open(folder)
    }

    @objc private func openPreferences() {
        if !isPreferencesOpen {
            NotificationCenter.default.addObserver(self, selector: #selector(preferencesClosed),
                                                   name: NSWindow.willCloseNotification, object: preferences.window)
            isPreferencesOpen = true
        }
        Task { await present(preferences.window) }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Capturing

    /// Whether a capture can start: none is under way, macOS allows it and there is a folder to save to.
    private func isReadyToCapture() -> Bool {
        guard !isCapturing else { return false }
        guard CGPreflightScreenCaptureAccess() else {
            // Shows the system's prompt the first time; after that only System Settings can change it.
            if !CGRequestScreenCaptureAccess() { showPermissionHelp() }
            return false
        }
        return DataFolder.url != nil || DataFolder.askForFirst() != nil
    }

    private func capture(_ area: ScreenArea) async {
        do {
            let file = try newFileURL("png")
            try await takeScreenshot(of: area).write(to: file)
            await showViewer(for: file)
        } catch {
            showError("Snapper couldn't save the capture.", error.localizedDescription)
        }
    }

    // MARK: - Recording

    /// Records the whole of the display the pointer is on.
    @objc private func recordScreen() {
        guard let screen = NSScreen.underMouse, isReadyToCapture() else { return }
        isCapturing = true
        Task {
            await record(ScreenArea(screen: screen, rect: screen.frame), isWholeScreen: true)
            isCapturing = false
        }
    }

    /// Lets the user drag out a rectangle and records that.
    @objc private func recordArea() {
        guard isReadyToCapture() else { return }
        isCapturing = true
        Task {
            if let picked = await AreaSelector(isVideo: true).select() { await record(picked, isWholeScreen: false) }
            isCapturing = false
        }
    }

    private func record(_ area: ScreenArea, isWholeScreen: Bool) async {
        var failure: Error?
        var saved: URL?
        do {
            let file = try newFileURL("mp4")
            let recording = VideoRecording(area: area, isWholeScreen: isWholeScreen, file: file)
            self.recording = recording
            if try await recording.run() { saved = file }
        } catch {
            failure = error
        }
        recording = nil

        if let failure { showError("Snapper couldn't record the video.", failure.localizedDescription) }
        if isQuitting {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else if let saved {
            await showPlayer(for: saved)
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
        await present(player.window)
    }

    // MARK: - Files

    /// A name from the date and time, numbered if there's already a capture from the same second.
    private func newFileURL(_ type: String) throws -> URL {
        guard let folder = DataFolder.url else { throw CocoaError(.fileNoSuchFile) }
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
