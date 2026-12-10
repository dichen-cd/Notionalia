import AppKit
import SidecarCore

/// Compact settings window (prototype): hotkey, default agent, scope and the
/// read-only default. Everything else still lives in config.json.
final class SettingsWindowController: NSObject {
    private let store: ConfigStore
    private let window: NSWindow
    private let hotkeyField = NSTextField()
    private let agentPopup = NSPopUpButton()
    private let scopePopup = NSPopUpButton()
    private let readOnlyCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let loginCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "")
    private let versionLabel = NSTextField(labelWithString: "")

    /// Returns an error string, or nil when saved.
    var onSave: ((String, String, String, Bool, Bool) -> String?)?

    init(store: ConfigStore) {
        self.store = store
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 330),
                          styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
        super.init()
        build()
    }

    func show(welcome: String? = nil) {
        hotkeyField.stringValue = store.config.hotkey
        agentPopup.selectItem(withTitle: store.config.agent.default)
        if agentPopup.indexOfSelectedItem < 0 { agentPopup.selectItem(at: 0) }
        scopePopup.selectItem(at: store.config.session.scope == "global" ? 1 : 0)
        readOnlyCheck.state = store.config.write.defaultMode == "write" ? .off : .on
        loginCheck.state = LoginItem.isEnabled ? .on : .off
        statusLabel.stringValue = welcome ?? ""
        statusLabel.textColor = DesignTokens.textSecondary
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Headless self-check: the text the window is currently showing.
    var statusText: String { statusLabel.stringValue }
    var versionText: String { versionLabel.stringValue }


    private func build() {
        window.title = L10n.t("settings.title")
        window.isReleasedWhenClosed = false

        hotkeyField.placeholderString = L10n.t("settings.hotkey.hint")
        hotkeyField.font = .systemFont(ofSize: 12.5)
        hotkeyField.translatesAutoresizingMaskIntoConstraints = false
        hotkeyField.widthAnchor.constraint(equalToConstant: 150).isActive = true

        agentPopup.addItems(withTitles: ["plan", "build"])
        agentPopup.font = .systemFont(ofSize: 12.5)

        scopePopup.addItems(withTitles: [L10n.t("settings.scope.page"),
                                         L10n.t("settings.scope.global")])
        scopePopup.font = .systemFont(ofSize: 12.5)

        readOnlyCheck.title = L10n.t("settings.readonly")
        readOnlyCheck.font = .systemFont(ofSize: 12.5)

        loginCheck.title = L10n.t("settings.login")
        loginCheck.font = .systemFont(ofSize: 12.5)

        statusLabel.font = .systemFont(ofSize: 11.5)
        statusLabel.textColor = DesignTokens.textSecondary
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 360).isActive = true

        versionLabel.stringValue = L10n.t("settings.version", AppVersion.display)
        versionLabel.font = .systemFont(ofSize: 10.5)
        versionLabel.textColor = DesignTokens.textTertiary

        let rows = NSStackView(views: [
            row(label: L10n.t("settings.hotkey"), control: hotkeyField),
            row(label: L10n.t("settings.agent"), control: agentPopup),
            row(label: L10n.t("settings.scope"), control: scopePopup),
            row(label: "", control: readOnlyCheck),
            row(label: "", control: loginCheck),
        ])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 10

        let close = NSButton(title: L10n.t("settings.close"), target: self,
                             action: #selector(closeTapped))
        let openConfig = NSButton(title: L10n.t("settings.open_config"), target: self,
                                  action: #selector(openConfigTapped))
        let save = NSButton(title: L10n.t("settings.save"), target: self,
                            action: #selector(saveTapped))
        save.keyEquivalent = "\r"
        save.bezelStyle = .rounded
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [close, openConfig, spacer, save])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [rows, statusLabel, buttons, versionLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -16),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
            rows.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        window.contentView = container
    }

    private func row(label: String, control: NSView) -> NSView {
        let name = NSTextField(labelWithString: label)
        name.font = .systemFont(ofSize: 12.5)
        name.textColor = DesignTokens.textSecondary
        name.alignment = .right
        name.translatesAutoresizingMaskIntoConstraints = false
        name.widthAnchor.constraint(equalToConstant: 120).isActive = true
        let row = NSStackView(views: [name, control])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        return row
    }

    @objc private func saveTapped() {
        let hotkey = hotkeyField.stringValue.trimmingCharacters(in: .whitespaces)
        guard HotKeySpec.parse(hotkey) != nil else {
            statusLabel.stringValue = L10n.t("settings.invalid_hotkey")
            statusLabel.textColor = DesignTokens.danger
            return
        }
        let agent = agentPopup.titleOfSelectedItem ?? "plan"
        let scope = scopePopup.indexOfSelectedItem == 1 ? "global" : "page"
        let readOnly = readOnlyCheck.state == .on
        let login = loginCheck.state == .on
        if let error = onSave?(hotkey, agent, scope, readOnly, login) {
            statusLabel.stringValue = error
            statusLabel.textColor = DesignTokens.danger
        } else {
            statusLabel.stringValue = L10n.t("settings.saved")
            statusLabel.textColor = DesignTokens.success
        }
    }

    func saveForSelfCheck(hotkey: String, agent: String, scope: String,
                   readOnly: Bool, login: Bool) {
        hotkeyField.stringValue = hotkey
        agentPopup.selectItem(withTitle: agent)
        scopePopup.selectItem(at: scope == "global" ? 1 : 0)
        readOnlyCheck.state = readOnly ? .on : .off
        loginCheck.state = login ? .on : .off
        saveTapped()
    }

    @objc private func closeTapped() { window.close() }
    @objc private func openConfigTapped() {
        NSWorkspace.shared.activateFileViewerSelecting([store.configURL])
    }
}
