import AppKit
import SidecarCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = ConfigStore()
    private lazy var controller = PanelController(store: store)
    private let hotKeys = HotKeyCenter()
    private var statusItem: NSStatusItem?
    private var showItem: NSMenuItem?
    private var pinItem: NSMenuItem?
    private var workspaceTokens: [NSObjectProtocol] = []
    private lazy var settingsWindow: SettingsWindowController = {
        let controller = SettingsWindowController(store: store)
        controller.onSave = { [weak self] hotkey, agent, scope, takeoverAIChat, login in
            // Do not fold this into `self?.applySettings(...) ?? error`: optional
            // chaining flattens the returned `String?`, so the nil-on-success
            // result would be replaced by the error message.
            guard let self else { return nil }
            return self.applySettings(hotkey: hotkey, agent: agent, scope: scope,
                                      takeoverAIChat: takeoverAIChat, login: login)
        }
        return controller
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        WorkspaceGuard.ensure(server: store.config.mcpServer)
        prepareDirectories()
        LoginItem.reconcile()
        Log.write("notionalia started; config \(store.configURL.path)")

        if !AX.isTrusted {
            Log.write("accessibility not granted; requesting")
            AX.requestTrust()
        }

        _ = controller
        controller.onOpenSettings = { [weak self] in self?.openSettings() }
        Self.installEditMenu()
        buildStatusItem()
        observeWorkspace()
        registerHotKey()

        if NotionTracker().isFrontmost {
            controller.show(focusInput: false)
        } else {
            Log.write("notion not frontmost at launch; panel stays hidden")
        }
        if store.isNew {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.settingsWindow.show(welcome: L10n.t("settings.welcome"))
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeys.unregister()
        let center = NSWorkspace.shared.notificationCenter
        workspaceTokens.forEach { center.removeObserver($0) }
        workspaceTokens.removeAll()
        Log.write("sidecar terminated")
    }

    // MARK: - Setup

    /// The app has no visible menu bar (accessory/LSUIElement), but ⌘C, ⌘V,
    /// ⌘X, ⌘A and undo are menu key equivalents in AppKit. Without an Edit
    /// menu they never reach the composer or the transcript web view, so the
    /// panel would ignore every copy/paste shortcut.
    static func installEditMenu() {
        let edit = NSMenu(title: L10n.t("menu.edit"))
        edit.addItem(withTitle: L10n.t("menu.undo"), action: #selector(UndoManager.undo), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: L10n.t("menu.redo"), action: #selector(UndoManager.redo), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: L10n.t("menu.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L10n.t("menu.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L10n.t("menu.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L10n.t("menu.select_all"), action: #selector(NSStandardKeyBindingResponding.selectAll(_:)), keyEquivalent: "a")

        let main = NSMenu()
        let editItem = NSMenuItem(title: L10n.t("menu.edit"), action: nil, keyEquivalent: "")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApplication.shared.mainMenu = main
    }

    private func prepareDirectories() {
        let logs = store.directory.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        Log.url = logs.appendingPathComponent("notionalia.log")
    }

    private func registerHotKey() {
        guard let spec = HotKeySpec.parse(store.config.hotkey) else {
            Log.write("config: invalid hotkey '\(store.config.hotkey)'; menu still works")
            return
        }
        let ok = hotKeys.register(spec) { [weak self] in
            self?.controller.hotkeyPressed()
        }
        if ok {
            showItem?.title = "\(L10n.t("status.show"))   \(spec.display)"
        }
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceTokens.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundle = app?.bundleIdentifier
            if bundle == NotionTracker.bundleID {
                controller.notionActivated()
            } else if bundle != Bundle.main.bundleIdentifier {
                controller.otherAppActivated(bundleID: bundle)
            }
        })
        workspaceTokens.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == NotionTracker.bundleID else { return }
            self?.controller.notionTerminated()
        })
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.image()
            ?? NSImage(systemSymbolName: "note.text",
                       accessibilityDescription: L10n.t("app.name"))
        item.button?.toolTip = L10n.t("app.name")

        let menu = NSMenu()

        let show = NSMenuItem(title: L10n.t("status.show"),
                              action: #selector(showPanel), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        showItem = show

        let pin = NSMenuItem(title: L10n.t("status.pin"),
                             action: #selector(togglePin), keyEquivalent: "")
        pin.target = self
        pin.state = controller.isPinned ? .on : .off
        menu.addItem(pin)
        pinItem = pin

        menu.addItem(.separator())

        let settings = NSMenuItem(title: L10n.t("status.settings"),
                                  action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let accessibility = NSMenuItem(title: L10n.t("status.accessibility"),
                                       action: #selector(openAccessibility), keyEquivalent: "")
        accessibility.target = self
        menu.addItem(accessibility)

        let config = NSMenuItem(title: L10n.t("status.config"),
                                action: #selector(revealConfig), keyEquivalent: "")
        config.target = self
        menu.addItem(config)

        let diagnostics = NSMenuItem(title: L10n.t("status.diagnostics"),
                                     action: #selector(showDiagnostics), keyEquivalent: "")
        diagnostics.target = self
        menu.addItem(diagnostics)

        menu.addItem(.separator())

        // Read-only row: the quickest way to answer "which build am I on?".
        let version = NSMenuItem(title: L10n.t("status.version", AppVersion.display),
                                 action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)

        let quit = NSMenuItem(title: L10n.t("status.quit"),
                              action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        statusItem = item
    }

    // MARK: - Menu actions

    @objc private func showPanel() {
        controller.show(focusInput: true)
    }

    @objc private func togglePin() {
        controller.togglePin()
        pinItem?.state = controller.isPinned ? .on : .off
    }

    @objc private func openSettings() {
        settingsWindow.show()
    }

    private func applySettings(hotkey: String, agent: String, scope: String,
                               takeoverAIChat: Bool, login: Bool) -> String? {
        guard let spec = HotKeySpec.parse(hotkey) else {
            return L10n.t("settings.invalid_hotkey")
        }
        let previous = store.config.hotkey
        hotKeys.unregister()
        let ok = hotKeys.register(spec) { [weak self] in
            self?.controller.hotkeyPressed()
        }
        guard ok else {
            if let old = HotKeySpec.parse(previous) {
                _ = hotKeys.register(old) { [weak self] in
                    self?.controller.hotkeyPressed()
                }
            }
            return L10n.t("settings.invalid_hotkey")
        }
        let readOnly = agent == "plan"
        store.config.hotkey = hotkey
        store.config.agent.default = agent
        store.config.session.scope = scope
        store.config.panel.takeoverAIChat = takeoverAIChat
        store.config.write.defaultMode = readOnly ? "readonly" : "write"
        store.save()
        do {
            try LoginItem.setEnabled(login)
        } catch {
            return L10n.t("settings.login_failed")
        }
        controller.applySettings(agent: agent, takeoverAIChat: takeoverAIChat)
        showItem?.title = "\(L10n.t("status.show"))   \(spec.display)"
        Log.write("settings: hotkey=\(spec.display) agent=\(agent) scope=\(scope) takeover=\(takeoverAIChat) readonly=\(readOnly)")
        return nil
    }

    @objc private func openAccessibility() {
        PanelController.openAccessibilitySettings()
    }

    @objc private func revealConfig() {
        NSWorkspace.shared.activateFileViewerSelecting([store.configURL])
    }

    @objc private func showDiagnostics() {
        Task { @MainActor in
            let report = await Doctor.report(store: store)
            let alert = NSAlert()
            alert.messageText = L10n.t("status.diagnostics")
            alert.informativeText = report.text
            alert.alertStyle = report.ok ? .informational : .warning
            alert.addButton(withTitle: L10n.t("diagnostics.copy"))
            alert.addButton(withTitle: L10n.t("diagnostics.close"))
            if alert.runModal() == .alertFirstButtonReturn {
                let board = NSPasteboard.general
                board.clearContents()
                board.setString(report.text, forType: .string)
            }
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
