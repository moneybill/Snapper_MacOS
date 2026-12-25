import AppKit
import ServiceManagement

/// Where captures are saved: ~/Documents/Snapper, unless the user has chosen another folder.
@MainActor
enum DataFolder {
    static var defaults = UserDefaults.standard
    private static let key = "dataFolder"

    static let standard = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Snapper", isDirectory: true)

    static var url: URL {
        get { defaults.string(forKey: key).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? standard }
        set {
            if newValue.standardizedFileURL.path == standard.standardizedFileURL.path {
                defaults.removeObject(forKey: key)
            } else {
                defaults.set(newValue.path, forKey: key)
            }
        }
    }
}

/// The Preferences dialog: its sections are the icons along the top.
@MainActor
final class PreferencesController: NSWindowController {
    let tabs = NSTabViewController()

    init(openFolder: @escaping () -> Void) {
        tabs.tabStyle = .toolbar
        for (title, symbol, page) in [("General", "gearshape", GeneralPage(openFolder: openFolder)),
                                      ("Credits", "info.circle", CreditsPage())] as [(String, String, NSViewController)] {
            page.title = title  // the window's title while the section shows
            let item = NSTabViewItem(viewController: page)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// The same size for every section, so that the window doesn't jump between them.
private let pageSize = NSSize(width: 560, height: 190)

@MainActor
private func makePage(_ content: NSView) -> NSView {
    let page = NSView(frame: NSRect(origin: .zero, size: pageSize))
    content.translatesAutoresizingMaskIntoConstraints = false
    page.addSubview(content)
    NSLayoutConstraint.activate([
        page.widthAnchor.constraint(equalToConstant: pageSize.width),
        page.heightAnchor.constraint(equalToConstant: pageSize.height),
        content.centerXAnchor.constraint(equalTo: page.centerXAnchor),
        content.centerYAnchor.constraint(equalTo: page.centerYAnchor),
    ])
    return page
}

// MARK: - General

@MainActor
final class GeneralPage: NSViewController {
    let startup = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let folderMenu = NSPopUpButton()
    let openButton = NSButton()
    private let startupNote = NSTextField(labelWithString: "Allow Snapper in System Settings > General > Login Items.")
    private let openFolder: () -> Void

    init(openFolder: @escaping () -> Void) {
        self.openFolder = openFolder
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        startup.target = self
        startup.action = #selector(changeStartup)
        startup.setAccessibilityLabel("Launch at Startup")
        startupNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        startupNote.textColor = .secondaryLabelColor
        let startupRow = NSStackView(views: [startup, startupNote])

        folderMenu.widthAnchor.constraint(equalToConstant: 330).isActive = true
        folderMenu.setAccessibilityLabel("Snapper Data Folder")
        (folderMenu.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingMiddle

        openButton.title = "Open Folder"
        openButton.bezelStyle = .rounded
        openButton.target = self
        openButton.action = #selector(open)

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Launch at Startup:"), startupRow],
            [NSTextField(labelWithString: "Snapper Data Folder:"), folderMenu],
            [NSGridCell.emptyContentView, openButton],
        ])
        grid.rowSpacing = 14
        grid.columnSpacing = 8
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        view = makePage(grid)

        showFolder()
        showStartup()
        // Login items can be changed in System Settings too, so look again on coming back to Snapper.
        NotificationCenter.default.addObserver(self, selector: #selector(showStartup),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        showStartup()
    }

    // MARK: Startup

    @objc private func showStartup() {
        let status = SMAppService.mainApp.status
        startup.state = status == .enabled || status == .requiresApproval ? .on : .off
        startupNote.isHidden = status != .requiresApproval
    }

    /// Adds Snapper to the user's login items, or takes it out.
    @objc private func changeStartup() {
        let service = SMAppService.mainApp
        do {
            if startup.state == .on {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            // Turning it on can also fail for want of the user's approval, which the note explains.
            if service.status != .requiresApproval {
                showProblem("Snapper couldn't change its startup setting.", error.localizedDescription)
            }
        }
        if startup.state == .on && service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        showStartup()
    }

    // MARK: Folder

    private func showFolder() {
        let folder = DataFolder.url
        let menu = NSMenu()
        let current = menu.addItem(withTitle: folder.path, action: nil, keyEquivalent: "")
        let icon = NSWorkspace.shared.icon(for: .folder)
        icon.size = NSSize(width: 16, height: 16)
        current.image = icon
        menu.addItem(.separator())
        menu.addItem(withTitle: "Choose Folder…", action: #selector(chooseFolder), keyEquivalent: "").target = self
        if folder != DataFolder.standard {
            menu.addItem(withTitle: "Use Documents/Snapper", action: #selector(useStandardFolder), keyEquivalent: "")
                .target = self
        }
        folderMenu.menu = menu
        folderMenu.select(current)
        folderMenu.toolTip = folder.path
    }

    @objc private func chooseFolder() {
        showFolder()  // puts the menu back on the current folder, in case the user cancels
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = DataFolder.url
        panel.prompt = "Choose"
        panel.message = "Choose where Snapper saves your captures."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            panel.orderOut(nil)
            self?.use(url)
        }
    }

    @objc private func useStandardFolder() { use(DataFolder.standard) }

    /// Captures already made stay where they are.
    func use(_ folder: URL) {
        let isStandard = folder == DataFolder.standard  // made when it's needed, so it may not be there yet
        if isStandard || FileManager.default.isWritableFile(atPath: folder.path) {
            DataFolder.url = folder
        } else {
            showProblem("Snapper can't save to that folder.", "Choose one that you're allowed to change.")
        }
        showFolder()
    }

    @objc private func open() { openFolder() }

    private func showProblem(_ title: String, _ detail: String) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.beginSheetModal(for: window)
    }
}

// MARK: - Credits

@MainActor
final class CreditsPage: NSViewController {
    override func loadView() {
        let image = NSImageView(image: NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: nil)!)
        image.symbolConfiguration = .init(pointSize: 40, weight: .regular)
        let name = NSTextField(labelWithString: "Snapper")
        name.font = .systemFont(ofSize: 18, weight: .semibold)
        let copyright = NSTextField(labelWithString: "Copyright © 2027 Rainy Street Software")
        copyright.isSelectable = true
        let stack = NSStackView(views: [image, name, copyright])
        stack.orientation = .vertical
        stack.spacing = 8
        view = makePage(stack)
    }
}
