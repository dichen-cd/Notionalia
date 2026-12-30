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

    /// Notion's main content pane in AX coordinates (excluding the top tab bar
    /// and any docked left navigation sidebar).
    func contentCanvasFrame() -> CGRect? {
        guard AX.isTrusted, let pid else { return nil }
        ensureAccessibilityEnabled()
        return AX.contentCanvasFrame(pid: pid)
    }

    /// True when Notion is showing a modal/hover overlay (Quick Find `⌘K`/`⌘P`,
    /// Settings, Trash, etc.) over `canvasFrame` (in AX coordinates).
    func hasContentOverlay(canvasFrame: CGRect) -> Bool {
        guard AX.isTrusted, let pid else { return false }
        return AX.hasContentOverlay(pid: pid, canvasFrame: canvasFrame)
    }

    /// Notion's native bottom-right floating AI button frame in AX coordinates,
    /// used to position Notionalia's minimized orb cleanly above it even as
    /// Notion's bottom bar opens or closes.
    func notionAIButtonFrame() -> CGRect? {
        guard AX.isTrusted, let pid else { return nil }
        ensureAccessibilityEnabled()
        return AX.notionAIButtonFrame(pid: pid)
    }

    /// Activates Notion and forwards a Command-modified keystroke (e.g. ⌘K or ⌘P)
    /// so shortcuts pressed while Canvas holds focus still trigger Notion Search.
    func activateAndSendCommandKey(keyCode: CGKeyCode) {
        guard let app = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == Self.bundleID }) else { return }
        app.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard let source = CGEventSource(stateID: .hidSystemState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
                return
            }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }
}
