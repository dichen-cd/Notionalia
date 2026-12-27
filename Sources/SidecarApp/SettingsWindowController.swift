import AppKit
import SidecarCore

/// Compact settings window: hotkey, default mode (`plan` read-only / `build`
/// read & write), session scope, and launch at login.
final class SettingsWindowController: NSObject {
    private let store: ConfigStore
    private let window: NSWindow
    private let hotkeyField = NSTextField()
    private let agentPopup = NSPopUpButton()
    private let scopePopup = NSPopUpButton()
    private let takeoverCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let loginCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "")
    private let versionLabel = NSTextField(labelWithString: "")

    /// Returns an error string, or nil when saved: (hotkey, agent, scope, takeoverAIChat, login).
    var onSave: ((String, String, String, Bool, Bool) -> String?)?

    init(store: ConfigStore) {
        self.store = store
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 330),
                          styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
        super.init()
        build()
    }

    func show(welcome: String? = nil) {
        hotkeyField.stringValue = store.config.hotkey
        agentPopup.selectItem(at: store.config.agent.default == "build" ? 1 : 0)
        scopePopup.selectItem(at: store.config.session.scope == "global" ? 1 : 0)
        takeoverCheck.state = store.config.panel.takeoverAIChat ? .on : .off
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

        agentPopup.addItems(withTitles: [L10n.t("settings.mode.plan"),
                                         L10n.t("settings.mode.build")])
        agentPopup.font = .systemFont(ofSize: 12.5)

        scopePopup.addItems(withTitles: [L10n.t("settings.scope.page"),
                                         L10n.t("settings.scope.global")])
        scopePopup.font = .systemFont(ofSize: 12.5)

        takeoverCheck.title = L10n.t("settings.takeover_ai_chat")
        takeoverCheck.font = .systemFont(ofSize: 12.5)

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
            row(label: "", control: takeoverCheck),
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
        let agent = agentPopup.indexOfSelectedItem == 1 ? "build" : "plan"
        let scope = scopePopup.indexOfSelectedItem == 1 ? "global" : "page"
        let takeover = takeoverCheck.state == .on
        let login = loginCheck.state == .on
        if let error = onSave?(hotkey, agent, scope, takeover, login) {
            statusLabel.stringValue = error
            statusLabel.textColor = DesignTokens.danger
        } else {
            statusLabel.stringValue = L10n.t("settings.saved")
            statusLabel.textColor = DesignTokens.success
        }
    }

    func saveForSelfCheck(hotkey: String, agent: String, scope: String,
                          takeoverAIChat: Bool = true, login: Bool) {
        hotkeyField.stringValue = hotkey
        agentPopup.selectItem(at: agent == "build" ? 1 : 0)
        scopePopup.selectItem(at: scope == "global" ? 1 : 0)
        takeoverCheck.state = takeoverAIChat ? .on : .off
        loginCheck.state = login ? .on : .off
        saveTapped()
    }

    @objc private func closeTapped() { window.close() }
    @objc private func openConfigTapped() {
        NSWorkspace.shared.activateFileViewerSelecting([store.configURL])
    }
}
