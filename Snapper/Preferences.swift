import AppKit
import ServiceManagement
import StoreKit

/// The folder that captures are saved to: Documents/Snapper, unless the user picks another. The App Store's sandbox only
/// lets Snapper into folders that the user has picked, so even that one takes a click the first time, and a bookmark is what keeps that permission from one launch to the next.
@MainActor
enum DataFolder {
    static var defaults = UserDefaults.standard
    private static let key = "dataFolderBookmark"
    private static var opened: URL?

    /// Nil until the user has allowed one, or if it's gone.
    static var url: URL? {
        if let opened, isUsable(opened) { return opened }
        opened = nil
        var isStale = false
        guard let bookmark = defaults.data(forKey: key),
              let folder = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope,
                                    bookmarkDataIsStale: &isStale),
              folder.startAccessingSecurityScopedResource() else { return nil }
        guard isUsable(folder) else {
            folder.stopAccessingSecurityScopedResource()
            return nil
        }
        opened = folder
        if isStale { try? use(folder) }
        return folder
    }

    /// Bookmarks follow a folder that's moved, into the Trash too.
    private static func isUsable(_ folder: URL) -> Bool {
        !folder.pathComponents.contains(".Trash") && FileManager.default.isWritableFile(atPath: folder.path)
    }

    static func use(_ folder: URL) throws {
        guard isUsable(folder) else { throw CocoaError(.fileWriteNoPermission) }
        defaults.set(try folder.bookmarkData(options: .withSecurityScope), forKey: key)
        opened = folder
    }

    /// The user's own Documents folder. In the sandbox, FileManager gives one that's private to Snapper.
    static var documents: URL {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Documents", isDirectory: true)
    }

    static var standard: URL { documents.appendingPathComponent("Snapper", isDirectory: true) }

    static func makePanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        return panel
    }

    /// Asks for leave to use Documents/Snapper, which one click gives; the user can also pick another place for the Snapper
    /// folder. Nil if they cancel.
    static func askForFirst() -> URL? {
        let panel = makePanel()
        panel.directoryURL = documents
        panel.prompt = "Save Here"
        panel.message = "Snapper keeps your captures in Documents/Snapper. Click Save Here to allow that, or choose another place for the "
            + "Snapper folder."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let place = panel.url else { return nil }
        do {
            return try makeFolder(in: place)
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Snapper couldn't use that folder."
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return nil
        }
    }

    static func makeFolder(in place: URL) throws -> URL {
        let folder = place.lastPathComponent == "Snapper"
            ? place : place.appendingPathComponent("Snapper", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try use(folder)
        return folder
    }
}

/// The Preferences dialog: its sections are the icons along the top.
@MainActor
final class PreferencesController: NSWindowController {
    let tabs = NSTabViewController()

    init(openFolder: @escaping () -> Void) {
        tabs.tabStyle = .toolbar
        for (title, symbol, page) in [("General", "gearshape", GeneralPage(openFolder: openFolder)),
                                      ("Donate", "cup.and.saucer", DonatePage()),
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
        showFolder()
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
        let folder = DataFolder.url ?? DataFolder.standard  // which the first capture asks for
        let menu = NSMenu()
        let current = menu.addItem(withTitle: folder.path, action: nil, keyEquivalent: "")
        let icon = NSWorkspace.shared.icon(for: .folder)
        icon.size = NSSize(width: 16, height: 16)
        current.image = icon
        menu.addItem(.separator())
        menu.addItem(withTitle: "Choose Folder…", action: #selector(chooseFolder), keyEquivalent: "").target = self
        if folder.path != DataFolder.standard.path {
            menu.addItem(withTitle: "Use Documents/Snapper…", action: #selector(useStandardFolder), keyEquivalent: "")
                .target = self
        }
        folderMenu.menu = menu
        folderMenu.select(current)
        folderMenu.toolTip = folder.path
    }

    @objc private func chooseFolder() {
        showFolder()  // puts the menu back on the current folder, in case the user cancels
        guard let window = view.window else { return }
        let panel = DataFolder.makePanel()
        panel.directoryURL = DataFolder.url ?? DataFolder.documents
        panel.prompt = "Choose"
        panel.message = "Choose where Snapper saves your captures."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            panel.orderOut(nil)
            self?.use(url)
        }
    }

    @objc private func useStandardFolder() {
        _ = DataFolder.askForFirst()
        showFolder()
    }

    /// Captures already made stay where they are.
    func use(_ folder: URL) {
        do {
            try DataFolder.use(folder)
        } catch {
            showProblem("Snapper can't save to that folder.", "Choose one that you're allowed to change.")
        }
        showFolder()
    }

    @objc private func open() {
        openFolder()
        showFolder()  // it asks for a folder if there is none yet
    }

    private func showProblem(_ title: String, _ detail: String) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.beginSheetModal(for: window)
    }
}

// MARK: - Donate

@MainActor
final class DonatePage: NSViewController {
    enum State { case loading, ready, buying, thanks, pending, unavailable }

    let button = NSButton()
    let note = NSTextField(labelWithString: " ")
    private var product: Product?

    override func loadView() {
        let message = NSTextField(wrappingLabelWithString: "Snapper: Screen Capture is completely free to use. If you find "
            + "it useful and wish to buy us a coffee, please think about donating. Thanks!")
        message.alignment = .center
        message.isSelectable = false
        message.preferredMaxLayoutWidth = 420
        message.widthAnchor.constraint(equalToConstant: 420).isActive = true

        button.image = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.target = self
        button.action = #selector(donate)
        note.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [message, button, note])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(18, after: message)
        view = makePage(stack)
        show(.loading, price: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        Task { await load() }
    }

    func load() async {
        guard product == nil else { return }
        product = await TipJar.coffee()
        show(product == nil ? .unavailable : .ready, price: product?.displayPrice)
    }

    /// The price is Apple's, in the customer's own currency.
    func show(_ state: State, price: String?) {
        button.title = "Buy us a Coffee" + (price.map { " · \($0)" } ?? "")
        button.isEnabled = [.ready, .thanks, .pending].contains(state)
        note.stringValue = switch state {
        case .loading, .ready, .buying: " "  // keeps its line, so that nothing moves
        case .thanks: "Thank you for the coffee!"
        case .pending: "Thank you! Your donation is waiting for approval."
        case .unavailable: "Donations aren't available right now. Please try again later."
        }
    }

    @objc private func donate() { Task { await buy() } }

    func buy() async {
        guard let product else { return }
        show(.buying, price: product.displayPrice)
        do {
            let state: State = switch try await TipJar.buy(product) {
            case .thanks: .thanks
            case .pending: .pending
            case .cancelled: .ready
            }
            show(state, price: product.displayPrice)
        } catch {
            show(.ready, price: product.displayPrice)
            guard let window = view.window else { return }
            let alert = NSAlert()
            alert.messageText = "The donation didn't go through."
            alert.informativeText = error.localizedDescription
            await alert.beginSheetModal(for: window)
        }
    }
}

// MARK: - Credits

@MainActor
final class CreditsPage: NSViewController {
    static let privacyPolicy = URL(string: "https://www.raineystreetsoftware.com/snapper/snapper-privacy-policy")!
    let privacyButton = NSButton()

    override func loadView() {
        let image = NSImageView(image: NSApp.applicationIconImage)
        image.widthAnchor.constraint(equalToConstant: 72).isActive = true
        image.heightAnchor.constraint(equalToConstant: 72).isActive = true
        let name = NSTextField(labelWithString: "Snapper")
        name.font = .systemFont(ofSize: 18, weight: .semibold)
        let copyright = NSTextField(labelWithString: "Copyright © 2027 Rainey Street Software")
        copyright.isSelectable = true
        privacyButton.title = "Privacy Policy"
        privacyButton.bezelStyle = .rounded
        privacyButton.toolTip = Self.privacyPolicy.absoluteString
        privacyButton.target = self
        privacyButton.action = #selector(openPrivacyPolicy)
        let stack = NSStackView(views: [image, name, copyright, privacyButton])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(12, after: copyright)
        view = makePage(stack)
    }

    /// Opens the page in the user's browser.
    @objc private func openPrivacyPolicy() { NSWorkspace.shared.open(Self.privacyPolicy) }
}
