import AppKit

final class ControlApp: NSObject, NSApplicationDelegate {
    private let prefs = SpanPreferences()
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 440),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    private let enabled = NSButton(checkboxWithTitle: "Enabled", target: nil, action: nil)
    private let menuBar = NSButton(checkboxWithTitle: "Show in menu bar", target: nil, action: nil)
    private let status = NSTextField(wrappingLabelWithString: "")
    private let permissions = NSButton(title: "Permissions…", target: nil, action: nil)
    private let game = NSPopUpButton()
    private let offhand = NSPopUpButton()
    private let side = NSPopUpButton()
    private let preview = NSTextField(wrappingLabelWithString: "")
    private let applyLayout = NSButton(title: "Apply Layout", target: nil, action: nil)
    private let automatic = NSButton(title: "Use Automatic Layout", target: nil, action: nil)
    private let gameInstall = NSTextField(wrappingLabelWithString: "")
    private let chooseInstall = NSButton(title: "Choose…", target: nil, action: nil)
    private let forgetInstall = NSButton(title: "Use Automatic", target: nil, action: nil)
    private var displays: [SpanDisplay] = []
    private var loadedSelection: DisplaySelection?
    private var loaded = false
    private var editingLayout = false
    /// The install Spotlight found. Looking it up is slow, so it happens off the main thread.
    private var discoveredInstall: URL?
    private var discovering = false
    private var directory: URL { Bundle.main.bundleURL.deletingLastPathComponent() }
    private var helperRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: SpanPreferences.domain).isEmpty
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit WowSpan Control", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let root = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        root.addItem(appItem)
        NSApp.mainMenu = root

        enabled.target = self; enabled.action = #selector(toggleEnabled)
        menuBar.target = self; menuBar.action = #selector(toggleMenuBar)
        permissions.target = self; permissions.action = #selector(openPermissions)
        let reveal = NSButton(title: "Reveal WowSpan.app", target: self, action: #selector(revealApp))
        let log = NSButton(title: "Reveal run.log", target: self, action: #selector(revealLog))
        for button in [permissions, reveal, log] { button.bezelStyle = .rounded }
        let buttons = NSStackView(views: [permissions, reveal, log])
        buttons.spacing = 8

        let heading = NSTextField(labelWithString: "Control WowSpan")
        heading.font = .boldSystemFont(ofSize: 20)
        let explanation = NSTextField(wrappingLabelWithString: "Off releases the virtual display and stops mirroring. You can keep this window available even if you hide the menu bar item.")
        explanation.textColor = .secondaryLabelColor
        for (picker, label) in [(game, "Game display"), (offhand, "Offhand display"), (side, "Game position")] {
            picker.setAccessibilityLabel(label)
            picker.target = self
            picker.action = #selector(editLayout)
        }
        side.addItems(withTitles: ["Left", "Right"])
        applyLayout.target = self; applyLayout.action = #selector(saveLayout)
        automatic.target = self; automatic.action = #selector(useAutomatic)
        chooseInstall.target = self; chooseInstall.action = #selector(pickGameInstall)
        forgetInstall.target = self; forgetInstall.action = #selector(forgetGameInstall)
        for button in [chooseInstall, forgetInstall] { button.bezelStyle = .rounded }
        let installButtons = NSStackView(views: [chooseInstall, forgetInstall])
        installButtons.spacing = 8
        let layoutButtons = NSStackView(views: [applyLayout, automatic])
        layoutButtons.spacing = 8
        let fields = NSGridView(views: [
            [NSTextField(labelWithString: "Game display"), game],
            [NSTextField(labelWithString: "Offhand display"), offhand],
            [NSTextField(labelWithString: "Game position"), side]
        ])
        fields.column(at: 0).xPlacement = .trailing
        fields.column(at: 1).xPlacement = .leading
        let installLabel = NSTextField(labelWithString: "Game install")
        let stack = NSStackView(views: [heading, enabled, menuBar, explanation, fields, preview, layoutButtons,
                                        installLabel, gameInstall, installButtons, status, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        let content = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -18),
            explanation.widthAnchor.constraint(equalTo: stack.widthAnchor),
            preview.widthAnchor.constraint(equalTo: stack.widthAnchor),
            gameInstall.widthAnchor.constraint(equalTo: stack.widthAnchor),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        let events = DistributedNotificationCenter.default()
        events.addObserver(self, selector: #selector(update(_:)), name: SpanPreferences.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(update(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(windowActivated(_:)),
                                               name: NSWindow.didBecomeKeyNotification, object: window)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(update(_:)), name: name, object: nil)
        }
        window.title = "WowSpan Control"
        window.isReleasedWhenClosed = false
        window.contentView = content
        window.center()
        refresh()
        window.makeKeyAndOrderFront(nil)
        refreshDiscovery()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        refreshDiscovery()
        return true
    }

    @objc private func update(_ note: Notification) {
        prefs.defaults.synchronize()
        refresh()
    }
    @objc private func windowActivated(_ note: Notification) { refreshDiscovery() }
    @objc private func toggleEnabled() { prefs.setEnabled(enabled.state == .on); refresh() }
    @objc private func toggleMenuBar() { prefs.setShowsMenuBar(menuBar.state == .on); refresh() }

    private var gameOnLeft: Bool { side.indexOfSelectedItem != 1 }
    private var draft: DisplaySelection? {
        guard let gameID = game.selectedItem?.representedObject as? String,
              let offhandID = offhand.selectedItem?.representedObject as? String else { return nil }
        return DisplaySelection(game: gameID, offhand: offhandID, gameOnLeft: gameOnLeft)
    }

    private func populate(_ picker: NSPopUpButton, selection: String?) {
        picker.removeAllItems()
        picker.addItem(withTitle: "Choose a display…")
        for (index, display) in displays.enumerated() {
            picker.addItem(withTitle: "\(index + 1). \(display.title)")
            picker.lastItem?.representedObject = display.uuid
        }
        if let selection {
            if let index = displays.firstIndex(where: { $0.uuid == selection }) {
                picker.selectItem(at: index + 1)
            } else {
                picker.addItem(withTitle: "Saved display disconnected")
                picker.lastItem?.representedObject = selection
                picker.select(picker.lastItem)
            }
        }
    }

    @objc private func editLayout() {
        editingLayout = true
        updatePreview()
    }

    private func updatePreview() {
        automatic.isEnabled = prefs.displaySelection != nil && displays.count == 2
        guard let draft else {
            preview.stringValue = displays.count < 2 ? "Connect two displays to use WowSpan." : "Choose the two displays you want to include."
            applyLayout.isEnabled = false
            return
        }
        guard let layout = DisplayLayout(selection: draft, in: displays) else {
            preview.stringValue = draft.game == draft.offhand
                ? "Choose a different display for each role." : "Reconnect the saved display or choose a replacement."
            applyLayout.isEnabled = false
            return
        }
        let geometry = layout.geometry
        let seam = Double(geometry.slices[layout.gameIndex].width / geometry.size.width)
        let arrangement = draft.gameOnLeft ? "[ Game ]  [ Offhand ]" : "[ Offhand ]  [ Game ]"
        preview.stringValue = "\(arrangement)   ·   \(Int(geometry.size.width))×\(Int(geometry.size.height))   ·   Offhand seam: \(seam.formatted(.percent.precision(.fractionLength(1))))"
        applyLayout.isEnabled = draft != prefs.displaySelection
    }

    @objc private func saveLayout() {
        guard let draft, DisplayLayout(selection: draft, in: displays) != nil else { return }
        prefs.setDisplaySelection(draft)
        refresh()
    }

    @objc private func useAutomatic() {
        prefs.setDisplaySelection(nil)
        refresh()
    }

    @objc private func pickGameInstall() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select"
        panel.message = "Choose the folder that contains World of Warcraft.app and the WTF folder."
        panel.directoryURL = GameInstall.resolved() ?? FileManager.default.homeDirectoryForCurrentUser
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.acceptGameInstall(url)
        }
    }

    private func acceptGameInstall(_ url: URL) {
        guard let valid = GameInstall.validated(url) else {
            let alert = NSAlert()
            alert.messageText = "That folder is not a World of Warcraft install"
            alert.informativeText = "It needs a WTF folder with an Account folder inside, next to World of Warcraft.app."
            alert.beginSheetModal(for: window)
            return
        }
        do {
            try GameInstall.store(valid)
        } catch {
            // The previous choice stays: the watcher must keep using an install that works.
            let alert = NSAlert()
            alert.messageText = "That folder could not be saved"
            alert.informativeText = error.localizedDescription
            alert.beginSheetModal(for: window)
            return
        }
        refresh()
        refreshDiscovery()
    }

    @objc private func forgetGameInstall() {
        try? GameInstall.store(nil)
        refresh()
        refreshDiscovery()
    }
    @objc private func openPermissions() {
        DistributedNotificationCenter.default().postNotificationName(SpanPreferences.openPermissions,
                                                                      object: nil, userInfo: nil, deliverImmediately: true)
    }
    @objc private func revealApp() { reveal(directory.appendingPathComponent("WowSpan.app")) }
    @objc private func revealLog() { reveal(directory.appendingPathComponent("run.log")) }

    private func reveal(_ url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let alert = NSAlert()
            alert.messageText = "\(url.lastPathComponent) was not found"
            alert.informativeText = "Look in the folder where you installed WowSpan."
            alert.beginSheetModal(for: window)
        }
    }

    private func refresh() {
        enabled.state = prefs.enabled ? .on : .off
        menuBar.state = prefs.showsMenuBar ? .on : .off
        let running = helperRunning
        permissions.isEnabled = running
        status.stringValue = running ? "WowSpan helper is running." : "WowSpan helper is not running. Changes apply when it starts."
        let connected = SpanDisplay.connected()
        let saved = prefs.displaySelection
        if !loaded || saved != loadedSelection || displays != connected {
            if saved != loadedSelection { editingLayout = false }
            let suggested = saved ?? DisplaySelection.automatic(in: connected)
            let gameID = editingLayout ? game.selectedItem?.representedObject as? String : suggested?.game
            let offhandID = editingLayout ? offhand.selectedItem?.representedObject as? String : suggested?.offhand
            let left = editingLayout ? gameOnLeft : (suggested?.gameOnLeft ?? true)
            displays = connected
            loadedSelection = saved
            loaded = true
            populate(game, selection: gameID)
            populate(offhand, selection: offhandID)
            side.selectItem(at: left ? 0 : 1)
        }
        updatePreview()
        updateGameInstall()
    }

    private func updateGameInstall() {
        let chosen = GameInstall.stored()
        let saved = GameInstall.savedPath()
        // A saved path that no longer points at an install is not usable, but the user can
        // still reset it.
        forgetInstall.isEnabled = saved != nil
        if let chosen {
            gameInstall.stringValue = "Using \(chosen.path)"
            gameInstall.textColor = .labelColor
        } else if let found = discoveredInstall {
            gameInstall.stringValue = "Found \(found.path)"
            gameInstall.textColor = .labelColor
        } else if let saved {
            gameInstall.stringValue = "The install at \(saved) is gone. Choose it again, or use automatic."
            gameInstall.textColor = .systemRed
        } else {
            gameInstall.stringValue = "World of Warcraft was not found. Choose its install folder so WowSpan can start the canvas before the game launches."
            gameInstall.textColor = .systemRed
        }
    }

    // Ask Spotlight where the game is.
    //
    // Spotlight is slow and the answer is not needed right away, so the lookup runs off the
    // main thread and the result comes back on it.
    private func refreshDiscovery() {
        guard !discovering else { return }
        discovering = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = GameInstall.discovered()
            DispatchQueue.main.async {
                guard let self else { return }
                self.discovering = false
                self.discoveredInstall = found
                self.updateGameInstall()
            }
        }
    }
}

let app = NSApplication.shared
let delegate = ControlApp()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
