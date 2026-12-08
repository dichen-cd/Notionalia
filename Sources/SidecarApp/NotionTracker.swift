import AppKit
import SidecarCore

/// Locates the Notion process, its focused window and its title.
final class NotionTracker {
    static let bundleID = "notion.id"

    var pid: pid_t? {
        NSWorkspace.shared.runningApplications
            .first { $0.bundleIdentifier == Self.bundleID }?
            .processIdentifier
    }

    var isRunning: Bool { pid != nil }

    var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.bundleID
    }

    /// Accessibility rectangle (top-left origin). Nil when Notion is absent,
    /// locked, or the AX tree is degenerate.
    func focusedWindowFrame() -> CGRect? {
        guard let pid else { return nil }
        guard let frame = AX.windowFrame(pid: pid), frame.width > 40, frame.height > 40 else {
            return nil
        }
        return frame
    }

    func focusedWindowTitle() -> String? {
        guard let pid else { return nil }
        return AX.windowTitle(pid: pid)
    }
}
