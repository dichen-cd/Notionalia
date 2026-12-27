import Foundation

/// Decides whether activating another app should hide the panel.
///
/// The subtle case is focus: a borderless panel keeps its first responder even
/// after it stops being the key window, so "the input has focus" is only a
/// reason to stay visible while the panel is still key. The controller records
/// that as a one-switch exception which ends when Notion comes back.
public enum VisibilityPolicy {
    public enum Decision: Equatable {
        /// Not visible, nothing to do.
        case stayHidden
        /// Pinned by the user.
        case stayPinned
        /// The user was typing when the switch happened: stay, but only once.
        case stayTyping
        /// Fade out.
        case hide
    }

    public static func onOtherAppActivated(pinned: Bool,
                                           visible: Bool,
                                           isKeyWindow: Bool,
                                           inputFocused: Bool,
                                           isCanvas: Bool = false) -> Decision {
        if !visible { return .stayHidden }
        // Full-content Canvas mode must never float on top of another app,
        // even if the narrow sidebar had pin enabled.
        if isCanvas { return .hide }
        if pinned { return .stayPinned }
        if isKeyWindow, inputFocused { return .stayTyping }
        return .hide
    }

    /// Unpinning takes effect immediately unless the panel is the key window.
    public static func onUnpin(visible: Bool, notionFrontmost: Bool, isKeyWindow: Bool) -> Decision {
        guard visible, !notionFrontmost, !isKeyWindow else { return .stayPinned }
        return .hide
    }
}
