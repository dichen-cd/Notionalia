import Foundation
import AppKit

public enum ScreenState {
    /// True when the session is locked or no user session is frontmost.
    /// AppKit reports `loginwindow` as frontmost in both cases.
    public static var isLocked: Bool {
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if frontmost == "com.apple.loginwindow" { return true }
        if let dict = CGSessionCopyCurrentDictionary() as? [String: Any],
           let locked = dict["CGSSessionScreenIsLocked"] as? Bool {
            return locked
        }
        return false
    }
}
