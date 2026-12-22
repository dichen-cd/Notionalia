import AppKit
import SidecarCore

/// Locates the Notion process, its focused window and its title/URL.
final class NotionTracker {
    static let bundleID = "notion.id"

    private var enabledAXPID: pid_t?

    var pid: pid_t? {
        NSWorkspace.shared.runningApplications
            .first { $0.bundleIdentifier == Self.bundleID }?
            .processIdentifier
    }

    var isRunning: Bool { pid != nil }

    var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.bundleID
    }

    /// Electron/Chromium only exposes the full `AXWebArea` tree (`AXURL`,
    /// viewport text areas, selected text) once `AXManualAccessibility` is set.
    func ensureAccessibilityEnabled() {
        guard AX.isTrusted, let pid else { return }
        if enabledAXPID != pid {
            if AX.enableAccessibility(pid: pid) {
                enabledAXPID = pid
            }
        }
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

    func focusedWindowURL() -> String? {
        guard AX.isTrusted, let pid else { return nil }
        ensureAccessibilityEnabled()
        return AX.webAreaURL(pid: pid)
    }

    func focusedBlockInfo() -> AX.FocusedBlockInfo? {
        guard AX.isTrusted, let pid else { return nil }
        ensureAccessibilityEnabled()
        return AX.focusedBlockInfo(pid: pid)
    }
}
