import AppKit

/// A flat label-plus-chevron control that opens a menu, matching Notion's
/// board/agent switchers. `NSPopUpButton` always draws its own arrow (and
/// switches between one and two arrows with width), which reads as a form
/// control rather than inline text.
final class FlatMenuButton: NSButton {
    struct Entry {
        let title: String
        let key: String
    }

    struct Section {
        let title: String
        let entries: [Entry]
    }

    private(set) var items: [String] = []
    private(set) var selectedIndex = 0
    private var sections: [Section] = []
    private var selectedKey: String?
    private var defaultTitle = ""
    private var pickerPopover: NSPopover?
    /// Optional explicit tooltip that `applyTitle()` will not overwrite.
    var customToolTip: String? {
        didSet { if let customToolTip { toolTip = customToolTip } }
    }
    /// Model menus use a searchable popover; small menus (agent) keep NSMenu.
    var usesSearchPicker = false

    /// Called with the chosen index after the user picks an item.
    var onSelect: ((Int) -> Void)?
    /// Grouped mode: the key of the chosen entry, or "" for the default item.
    var onPickKey: ((String) -> Void)?

    var selectedTitle: String? {
        items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    init(identifier: String) {
        super.init(frame: .zero)
        bezelStyle = .inline
        isBordered = false
        setButtonType(.momentaryChange)
        font = .systemFont(ofSize: 12)
        contentTintColor = DesignTokens.textSecondary
        let chevron = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .semibold))
        image = chevron
        imagePosition = .imageTrailing
        imageHugsTitle = true
        imageScaling = .scaleProportionallyDown
        cell?.lineBreakMode = .byTruncatingTail
        target = self
        action = #selector(showMenu)
        setAccessibilityIdentifier(identifier)
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func setItems(_ titles: [String], selected: Int = 0) {
        items = titles
        sections = []
        selectedKey = nil
        selectedIndex = titles.indices.contains(selected) ? selected : 0
        applyTitle()
    }

    func setSections(_ sections: [Section], selectedKey: String?, defaultTitle: String) {
        self.sections = sections
        self.selectedKey = selectedKey
        self.defaultTitle = defaultTitle
        self.items = []
        applyTitle()
    }

    /// Updates the grouped menu's first (default) item without touching the
    /// current selection, so "default (actual model)" can be refreshed.
    func setDefaultTitle(_ title: String) {
        defaultTitle = title
        if selectedKey == nil { applyTitle() }
    }

    func selectKey(_ key: String?) {
        guard !sections.isEmpty else { return }
        selectedKey = key
        applyTitle()
    }

    private var groupedTitle: String? {
        guard let selectedKey else { return nil }
        for section in sections {
            if let entry = section.entries.first(where: { $0.key == selectedKey }) {
                return entry.title
            }
        }
        return nil
    }

    func select(_ index: Int) {
        guard items.indices.contains(index) else { return }
        selectedIndex = index
        applyTitle()
    }

    func select(title: String) {
        guard let index = items.firstIndex(of: title) else { return }
        select(index)
    }

    private func applyTitle() {
        if !sections.isEmpty {
            title = groupedTitle ?? defaultTitle
            toolTip = customToolTip ?? title
        } else {
            title = selectedTitle ?? ""
            toolTip = customToolTip ?? (items.isEmpty ? nil : items.joined(separator: " / "))
        }
        needsLayout = true
    }

    @objc private func showMenu() {
        if !sections.isEmpty {
            if usesSearchPicker {
                presentPicker()
            } else {
                showGroupedMenu()
            }
            return
        }
        guard !items.isEmpty else { return }
        let menu = NSMenu()
        for (index, title) in items.enumerated() {
            let item = NSMenuItem(title: title,
                                  action: #selector(pick(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = index == selectedIndex ? .on : .off
            menu.addItem(item)
        }
        // Non-flipped view: negative y drops the menu just below the control.
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: -3),
                   in: self)
    }

    @objc private func pick(_ sender: NSMenuItem) {
        guard items.indices.contains(sender.tag) else { return }
        select(sender.tag)
        onSelect?(sender.tag)
    }

    private func presentPicker() {
        let entries = sections.flatMap { section in
            section.entries.map {
                ModelPickerViewController.Entry(title: $0.title,
                                                provider: section.title,
                                                key: $0.key)
            }
        }
        let controller = ModelPickerViewController(entries: entries,
                                                   selectedKey: selectedKey,
                                                   defaultTitle: defaultTitle)
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = false
        controller.onCancel = { [weak self] in self?.closePicker() }
        weak var weakPopover = popover
        controller.onPick = { [weak self] key in
            weakPopover?.performClose(nil)
            guard let self else { return }
            self.pickerPopover = nil
            self.selectedKey = key.isEmpty ? nil : key
            self.applyTitle()
            self.onPickKey?(key)
        }
        popover.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
        pickerPopover = popover
    }

    private func showGroupedMenu() {
        let menu = NSMenu()
        let fallback = NSMenuItem(title: defaultTitle, action: #selector(pickDefault), keyEquivalent: "")
        fallback.target = self
        fallback.state = selectedKey == nil ? .on : .off
        menu.addItem(fallback)
        menu.addItem(.separator())
        for section in sections {
            let submenu = NSMenu()
            for entry in section.entries {
                let item = NSMenuItem(title: entry.title, action: #selector(pickKey(_:)),
                                      keyEquivalent: "")
                item.target = self
                item.representedObject = entry.key
                item.state = entry.key == selectedKey ? .on : .off
                submenu.addItem(item)
            }
            let parent = NSMenuItem(title: section.title, action: nil, keyEquivalent: "")
            parent.submenu = submenu
            menu.addItem(parent)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -3), in: self)
    }



    func closePicker() {
        pickerPopover?.performClose(nil)
        pickerPopover = nil
    }

    @objc private func pickDefault() {
        selectedKey = nil
        applyTitle()
        onPickKey?("")
    }

    @objc private func pickKey(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        selectedKey = key
        applyTitle()
        onPickKey?(key)
    }
}
