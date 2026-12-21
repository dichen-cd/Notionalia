import Foundation

/// Remembered panel state, bucketed by app + window size so resizing Notion
/// keeps each layout's tuned offset and width.
public struct PanelMemoryEntry: Codable, Equatable {
    public var offsetX: Double
    public var offsetY: Double
    public var width: Double
    /// `nil` keeps the height derived from the Notion window (75% by default).
    /// Files written before heights were resizable simply omit the key.
    public var height: Double?
    public var collapsed: Bool

    public init(offsetX: Double = 0, offsetY: Double = 0,
                width: Double = 440, height: Double? = nil,
                collapsed: Bool = false) {
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.width = width
        self.height = height
        self.collapsed = collapsed
    }

    public var offset: CGSize { CGSize(width: offsetX, height: offsetY) }
}

public final class PanelMemoryStore {
    public let url: URL
    private var entries: [String: PanelMemoryEntry]

    public init(directory: URL) {
        url = directory.appendingPathComponent("panel-memory.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: PanelMemoryEntry].self, from: data) {
            entries = decoded
        } else {
            entries = [:]
        }
    }

    /// A stable key such as `notion.id:2560x1440` with sizes rounded to the
    /// nearest 100pt, so small window changes do not discard the layout.
    public static func bucketKey(bundleID: String, windowSize: CGSize) -> String {
        let width = Int((max(windowSize.width, 100) / 100).rounded()) * 100
        let height = Int((max(windowSize.height, 100) / 100).rounded()) * 100
        return "\(bundleID):\(width)x\(height)"
    }

    public func entry(for key: String) -> PanelMemoryEntry? {
        entries[key]
    }

    public func save(_ entry: PanelMemoryEntry, for key: String) {
        entries[key] = entry
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(entries) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
