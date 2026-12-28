import AppKit

/// Notion-style layered model picker anchored to the composer's Model pill.
/// Shows an elevated "Auto" row (with the active server default model), optional
/// pinned favorites, and instant search across all OpenCode models.
final class ModelPickerViewController: NSViewController, NSTableViewDataSource,
                                      NSTableViewDelegate, NSSearchFieldDelegate {
    struct Entry {
        let title: String
        let provider: String
        let key: String
    }

    private enum RowItem {
        case auto(hint: String?)
        case section(String)
        case model(Entry)

        var isSelectable: Bool {
            if case .section = self { return false }
            return true
        }

        var key: String? {
            switch self {
            case .auto: return ""
            case .section: return nil
            case .model(let e): return e.key
            }
        }
    }

    private let allEntries: [Entry]
    private let defaultModelHint: String?
    private let pinnedKeys: [String]
    private var selectedKey: String?
    private var rows: [RowItem] = []

    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let scroll = NSScrollView()

    var onPick: ((String) -> Void)?
    var onCancel: (() -> Void)?

    init(entries: [Entry],
         selectedKey: String?,
         defaultTitle: String,
         defaultModelHint: String? = nil,
         pinnedKeys: [String] = []) {
        self.allEntries = entries
        self.selectedKey = selectedKey
        self.pinnedKeys = pinnedKeys
        if let defaultModelHint, !defaultModelHint.isEmpty {
            self.defaultModelHint = defaultModelHint
        } else if let start = defaultTitle.firstIndex(of: "("),
                  let end = defaultTitle.lastIndex(of: ")"),
                  start < end {
            self.defaultModelHint = String(defaultTitle[defaultTitle.index(after: start)..<end])
        } else {
            self.defaultModelHint = nil
        }
        super.init(nibName: nil, bundle: nil)
        rebuildRows(query: "")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func rebuildRows(query rawQuery: String) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out: [RowItem] = []

        if query.isEmpty {
            out.append(.auto(hint: defaultModelHint))

            let pinnedSet = Set(pinnedKeys)
            let pinnedEntries = allEntries.filter {
                pinnedSet.contains($0.key) || pinnedSet.contains($0.title)
            }
            if !pinnedEntries.isEmpty {
                out.append(.section(L10n.t("picker.models.pinned")))
                out.append(contentsOf: pinnedEntries.map { .model($0) })
            }

            if !allEntries.isEmpty {
                out.append(.section(L10n.t("picker.models.all")))
                out.append(contentsOf: allEntries.map { .model($0) })
            }
        } else {
            if "auto".contains(query) || "default".contains(query)
                || (defaultModelHint?.lowercased().contains(query) == true) {
                out.append(.auto(hint: defaultModelHint))
            }
            let matches = allEntries.filter {
                $0.title.lowercased().contains(query)
                    || $0.provider.lowercased().contains(query)
                    || $0.key.lowercased().contains(query)
            }
            out.append(contentsOf: matches.map { .model($0) })
        }

        rows = out
    }

    override func loadView() {
        searchField.placeholderString = L10n.t("picker.search")
        searchField.font = DesignTokens.uiFont()
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: .init("model"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.backgroundColor = .clear
        tableView.allowsMultipleSelection = false
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.translatesAutoresizingMaskIntoConstraints = false

        scroll.documentView = tableView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let container = ThemedView()
        container.fillColor = DesignTokens.background
        container.radius = 12
        container.addSubview(searchField)
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 344),
            container.heightAnchor.constraint(equalToConstant: 400),
            searchField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            searchField.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -6),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        view = container
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.view.window?.makeKey()
            self.view.window?.makeFirstResponder(self.searchField)
            self.selectInitialRow()
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        rebuildRows(query: searchField.stringValue)
        tableView.reloadData()
        selectInitialRow()
    }

    private func selectInitialRow() {
        guard !rows.isEmpty else { return }
        let queryEmpty = searchField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        let index: Int?
        if !queryEmpty {
            index = rows.firstIndex {
                if case .model = $0 { return true }
                return false
            } ?? rows.firstIndex(where: \.isSelectable)
        } else if let selectedKey, !selectedKey.isEmpty {
            index = rows.firstIndex { $0.key == selectedKey } ?? rows.firstIndex(where: \.isSelectable)
        } else {
            index = rows.firstIndex(where: \.isSelectable)
        }
        guard let index else { return }
        tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        tableView.scrollRowToVisible(index)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        rows.indices.contains(row) && rows[row].isSelectable
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows.indices.contains(row) else { return 34 }
        switch rows[row] {
        case .auto: return 54
        case .section: return 26
        case .model: return 34
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        switch rows[row] {
        case .auto(let hint):
            return makeAutoCell(hint: hint, selected: selectedKey == nil || selectedKey == "")
        case .section(let name):
            return makeSectionCell(name)
        case .model(let entry):
            return makeModelCell(entry, selected: entry.key == selectedKey)
        }
    }

    private func makeAutoCell(hint: String?, selected: Bool) -> NSView {
        let cell = NSTableCellView()

        let icon = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        icon.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        icon.contentTintColor = selected ? DesignTokens.accent : DesignTokens.textSecondary
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: L10n.t("model.auto"))
        title.font = DesignTokens.uiFont(weight: .semibold)
        title.textColor = DesignTokens.textPrimary
        title.translatesAutoresizingMaskIntoConstraints = false

        let subText = hint.map { L10n.t("picker.models.auto_desc_with", $0) }
            ?? L10n.t("picker.models.auto_desc")
        let subtitle = NSTextField(labelWithString: subText)
        subtitle.font = DesignTokens.captionFont()
        subtitle.textColor = DesignTokens.textTertiary
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.translatesAutoresizingMaskIntoConstraints = false

        let check = NSImageView()
        let checkCfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        check.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(checkCfg)
        check.contentTintColor = DesignTokens.accent
        check.isHidden = !selected
        check.translatesAutoresizingMaskIntoConstraints = false

        [icon, title, subtitle, check].forEach(cell.addSubview)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            icon.topAnchor.constraint(equalTo: cell.topAnchor, constant: 11),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            title.trailingAnchor.constraint(lessThanOrEqualTo: check.leadingAnchor, constant: -8),
            title.topAnchor.constraint(equalTo: cell.topAnchor, constant: 8),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: check.leadingAnchor, constant: -8),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
            check.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            check.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            check.widthAnchor.constraint(equalToConstant: 14),
            check.heightAnchor.constraint(equalToConstant: 14),
        ])
        return cell
    }

    private func makeSectionCell(_ titleText: String) -> NSView {
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: titleText)
        label.font = DesignTokens.captionFont(weight: .medium)
        label.textColor = DesignTokens.textTertiary
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            label.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -3),
        ])
        return cell
    }

    private func makeModelCell(_ entry: Entry, selected: Bool) -> NSView {
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        let text = NSMutableAttributedString()
        text.append(NSAttributedString(string: entry.title, attributes: [
            .font: DesignTokens.uiFont(weight: selected ? .semibold : .regular),
            .foregroundColor: DesignTokens.textPrimary,
        ]))
        text.append(NSAttributedString(string: "  " + entry.provider, attributes: [
            .font: DesignTokens.captionFont(),
            .foregroundColor: DesignTokens.textTertiary,
        ]))
        label.attributedStringValue = text

        let check = NSImageView()
        let checkCfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        check.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(checkCfg)
        check.contentTintColor = DesignTokens.accent
        check.isHidden = !selected
        check.translatesAutoresizingMaskIntoConstraints = false

        [label, check].forEach(cell.addSubview)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(lessThanOrEqualTo: check.leadingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            check.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            check.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            check.widthAnchor.constraint(equalToConstant: 14),
            check.heightAnchor.constraint(equalToConstant: 14),
        ])
        return cell
    }

    @objc private func rowClicked() {
        pick(row: tableView.clickedRow)
    }

    private func pick(row: Int) {
        guard rows.indices.contains(row), let key = rows[row].key else { return }
        onPick?(key)
    }

    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            pick(row: tableView.selectedRow)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
            return true
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onCancel?()
            return true
        default:
            return false
        }
    }

    private func moveSelection(by delta: Int) {
        guard !rows.isEmpty else { return }
        var index = tableView.selectedRow >= 0
            ? tableView.selectedRow + delta
            : (delta > 0 ? 0 : rows.count - 1)
        while rows.indices.contains(index) && !rows[index].isSelectable {
            index += delta
        }
        guard rows.indices.contains(index) else { return }
        tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        tableView.scrollRowToVisible(index)
    }

    var selectedTitle: String? {
        guard rows.indices.contains(tableView.selectedRow) else { return nil }
        switch rows[tableView.selectedRow] {
        case .auto: return L10n.t("model.auto")
        case .section: return nil
        case .model(let entry): return entry.title
        }
    }

    var isSearchFocused: Bool {
        view.window?.firstResponder === searchField || searchField.currentEditor() != nil
    }

    var visibleTitles: [String] {
        rows.compactMap {
            switch $0 {
            case .auto: return L10n.t("model.auto")
            case .section: return nil
            case .model(let e): return e.title
            }
        }.prefix(5).map { $0 }
    }
}
