import AppKit
import SidecarCore

/// Searchable `/` slash-command picker for Notion-AI-style quick actions.
final class QuickActionPickerViewController: NSViewController, NSTableViewDataSource,
                                             NSTableViewDelegate, NSSearchFieldDelegate {
    var onQuery: ((String) -> [QuickAction])?
    var onPick: ((QuickAction) -> Void)?
    var onCancel: (() -> Void)?

    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let scroll = NSScrollView()
    private var rows: [QuickAction] = []

    override func loadView() {
        searchField.placeholderString = L10n.t("quick.search_placeholder")
        searchField.font = .systemFont(ofSize: 12)
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        tableView.headerView = nil
        tableView.rowHeight = 40
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.backgroundColor = .clear
        tableView.addTableColumn(NSTableColumn(identifier: .init("action")))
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
        [searchField, scroll].forEach(container.addSubview)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 300),
            container.heightAnchor.constraint(equalToConstant: 280),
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
            self.refresh()
        }
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    private func refresh() {
        rows = onQuery?(searchField.stringValue) ?? []
        tableView.reloadData()
        if !rows.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            tableView.scrollRowToVisible(0)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let action = rows[row]
        let cell = NSTableCellView()

        let cmd = NSTextField(labelWithString: action.command)
        cmd.font = .monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        cmd.textColor = DesignTokens.accent
        cmd.setContentHuggingPriority(.required, for: .horizontal)

        let title = NSTextField(labelWithString: action.title)
        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.textColor = DesignTokens.textPrimary
        title.lineBreakMode = .byTruncatingTail

        let top = NSStackView(views: [cmd, title])
        top.orientation = .horizontal
        top.spacing = 6
        top.alignment = .firstBaseline

        let sub = NSTextField(labelWithString: action.subtitle)
        sub.font = .systemFont(ofSize: 10.5)
        sub.textColor = DesignTokens.textTertiary
        sub.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [top, sub])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    @objc private func rowClicked() { pick(row: tableView.clickedRow) }

    private func pick(row: Int) {
        guard rows.indices.contains(row) else { return }
        onPick?(rows[row])
    }

    private func moveSelection(by delta: Int) {
        guard !rows.isEmpty else { return }
        let current = tableView.selectedRow >= 0 ? tableView.selectedRow : (delta > 0 ? -1 : rows.count)
        let next = min(max(current + delta, 0), rows.count - 1)
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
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
}
