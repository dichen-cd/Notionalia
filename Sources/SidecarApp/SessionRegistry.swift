import Foundation

/// One session this panel created, persisted so history survives restarts.
struct PanelSessionRecord: Codable, Equatable {
    var id: String
    /// Session name: OpenCode's LLM summary, or the page name until it arrives.
    var title: String
    /// The Notion page the session was started on. Kept separately so history
    /// can show both the session name and the page name.
    var pageTitle: String?
    var pageID: String?
    var agent: String
    var model: String?
    var updated: Double
    var injected: Bool
    var compacted: Bool
    /// Last thing the user typed; used as the row label in history.
    var preview: String?
    var modelID: String?
    var modelProvider: String?
}

/// Sidecar-owned session list. `opencode serve` is the source of truth for the
/// conversation itself; this file only remembers which sessions belong to the
/// panel (never TUI/CLI sessions) and which page they were about.
final class SessionRegistry {
    private let url: URL
    private(set) var records: [PanelSessionRecord] = []

    init(directory: URL) {
        url = directory.appendingPathComponent("sessions.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([PanelSessionRecord].self, from: data) {
            records = decoded
            // Older records used the page name as the session title. Keep the
            // page label and leave `title` equal to it; the history row then
            // falls back to the preview instead of repeating the header.
            for index in records.indices where records[index].pageTitle == nil {
                records[index].pageTitle = records[index].title
            }
        }
    }

    var sorted: [PanelSessionRecord] {
        records.sorted { $0.updated > $1.updated }
    }

    func record(id: String) -> PanelSessionRecord? {
        records.first { $0.id == id }
    }

    func upsert(_ record: PanelSessionRecord) {
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            records[index] = record
        } else {
            records.append(record)
        }
        if records.count > 100 {
            records = Array(records.sorted { $0.updated > $1.updated }.prefix(100))
        }
        save()
    }

    func update(id: String, _ mutate: (inout PanelSessionRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        mutate(&records[index])
        save()
    }

    func remove(id: String) {
        records.removeAll { $0.id == id }
        save()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
