import AppKit

/// Searchable model picker for the header menu. 600+ models do not fit a
/// hierarchical NSMenu; a popover with a filter field and a table is the
/// Notion-style command menu equivalent.
final class ModelPickerViewController: NSViewController, NSTableViewDataSource,
                                      NSTableViewDelegate, NSSearchFieldDelegate {
    struct Entry {
        let title: String
        let provider: String
        let key: String
    }

    private var entries: [Entry] = []
    private var filtered: [Entry] = []
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let scroll = NSScrollView()
    private var selectedKey: String?

    var onPick: ((String) -> Void)?
    var onCancel: (() -> Void)?

    init(entries: [Entry], selectedKey: String?, defaultTitle: String) {
        super.init(nibName: nil, bundle: nil)
        self.entries = [Entry(title: defaultTitle, provider: L10n.t("picker.server_default"), key: "")] + entries
        self.selectedKey = selectedKey
        self.filtered = self.entries
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func loadView() {
        searchField.placeholderString = L10n.t("picker.search")
        searchField.font = .systemFont(ofSize: 12)
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: .init("model"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.backgroundColor = .clear
        tableView.allowsMultipleSelection = false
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

        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = DesignTokens.background.cgColor
        container.layer?.cornerRadius = 8
        container.addSubview(searchField)
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 320),
            container.heightAnchor.constraint(equalToConstant: 380),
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
        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        if query.isEmpty {
            filtered = entries
        } else {
            filtered = entries.filter {
                // The default row's hint contains a model name; do not let it
                // shadow real search results unless the user asks for it.
                ($0.key != "" || query.contains("default")) &&
                ($0.title.lowercased().contains(query) || $0.provider.lowercased().contains(query))
            }
        }
        tableView.reloadData()
        selectInitialRow()
    }

    private func selectInitialRow() {
        guard !filtered.isEmpty else { return }
        let index: Int
        if !searchField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty {
            index = filtered.firstIndex { $0.key != "" } ?? 0
        } else {
            index = filtered.firstIndex { $0.key == selectedKey } ?? 0
        }
        tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        tableView.scrollRowToVisible(index)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard filtered.indices.contains(row) else { return nil }
        let entry = filtered[row]
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        let selected = entry.key == selectedKey
        let title = NSMutableAttributedString()
        if selected {
            title.append(NSAttributedString(string: "✓ ", attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: DesignTokens.accent,
            ]))
        }
        title.append(NSAttributedString(string: entry.title, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5),
            .foregroundColor: DesignTokens.textPrimary,
        ]))
        title.append(NSAttributedString(string: "  " + entry.provider, attributes: [
            .font: NSFont.systemFont(ofSize: 10.5),
            .foregroundColor: DesignTokens.textTertiary,
        ]))
        label.attributedStringValue = title
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    @objc private func rowClicked() {
        pick(row: tableView.clickedRow)
    }

    private func pick(row: Int) {
        guard filtered.indices.contains(row) else { return }
        onPick?(filtered[row].key)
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
        guard !filtered.isEmpty else { return }
        let current = tableView.selectedRow >= 0
            ? tableView.selectedRow
            : (delta > 0 ? -1 : filtered.count)
        let next = min(max(current + delta, 0), filtered.count - 1)
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
    }


    var selectedTitle: String? {
        filtered.indices.contains(tableView.selectedRow)
            ? filtered[tableView.selectedRow].title : nil
    }


    var isSearchFocused: Bool {
        view.window?.firstResponder === searchField || searchField.currentEditor() != nil
    }

    var visibleTitles: [String] { filtered.prefix(5).map(\.title) }

}
