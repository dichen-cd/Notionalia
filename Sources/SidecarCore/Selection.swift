import Foundation
import AppKit
import CoreGraphics

/// Captures the current selection by sending ⌘C to Notion and restoring the
/// pasteboard afterwards. Only valid while Notion still has focus: the caller
/// must not activate Notion just to make this work.
public enum SelectionCapture {

    public struct Result {
        public let text: String?
        public let ms: Double
        public let changeCount: Int
        public let restored: Bool
    }

    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    public static func capture(pid: pid_t,
                               timeout: TimeInterval = 0.8,
                               restore: Bool = true) -> Result {
        let started = Date()
        let pasteboard = NSPasteboard.general
        let snapshot = restore ? snapshotItems(of: pasteboard) : []
        let before = pasteboard.changeCount

        postCopy(to: pid)

        var text: String?
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if pasteboard.changeCount != before {
                usleep(20_000) // let the writer finish declaring all types
                text = pasteboard.string(forType: .string)
                break
            }
            usleep(25_000)
        }

        if restore {
            restoreItems(snapshot, to: pasteboard)
        }

        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Result(text: (trimmed?.isEmpty ?? true) ? nil : trimmed,
                      ms: Date().timeIntervalSince(started) * 1000,
                      changeCount: pasteboard.changeCount - before,
                      restored: restore)
    }

    // MARK: Events

    private static func postCopy(to pid: pid_t) {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: false) else {
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        usleep(8_000)
        up.postToPid(pid)
    }

    // MARK: Pasteboard snapshot / restore

    static func snapshotItems(of pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.map { item in
            var out: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    out[type] = data
                }
            }
            return out
        }
    }

    static func restoreItems(_ snapshot: [[NSPasteboard.PasteboardType: Data]],
                             to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }
        var objects: [NSPasteboardItem] = []
        for dict in snapshot {
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            // Tell clipboard managers (Paste, Maccy, Raycast) to skip the restore write.
            item.setData(Data(), forType: transientType)
            objects.append(item)
        }
        pasteboard.writeObjects(objects)
    }
}
