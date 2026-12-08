import Foundation

/// A parsed global hotkey. The modifier mask uses Carbon's constants so the
/// AppKit layer can pass it straight to `RegisterEventHotKey`.
public struct HotKeySpec: Equatable {
    public enum Modifier: String, CaseIterable {
        case command, shift, option, control

        /// Carbon modifier bit (`cmdKey`, `shiftKey`, `optionKey`, `controlKey`).
        public var carbonMask: UInt32 {
            switch self {
            case .command: return 0x0100
            case .shift: return 0x0200
            case .option: return 0x0800
            case .control: return 0x1000
            }
        }
    }

    public let keyCode: UInt32
    public let modifiers: UInt32
    public let modifiersSet: Set<Modifier>
    public let keyName: String

    /// Human readable form, e.g. `⌥Space` or `⌥⇧Space`.
    public var display: String {
        var text = ""
        if modifiersSet.contains(.control) { text += "⌃" }
        if modifiersSet.contains(.option) { text += "⌥" }
        if modifiersSet.contains(.shift) { text += "⇧" }
        if modifiersSet.contains(.command) { text += "⌘" }
        return text + displayKeyName
    }

    private var displayKeyName: String {
        switch keyName {
        case "space": return "Space"
        case "return", "enter": return "↩"
        case "tab": return "⇥"
        case "escape", "esc": return "⎋"
        case "backspace", "delete": return "⌫"
        case "left": return "←"
        case "right": return "→"
        case "up": return "↑"
        case "down": return "↓"
        default: return keyName.uppercased()
        }
    }

    /// Parses strings such as `alt+space`, `shift+alt+space`, `cmd+shift+p`.
    /// Returns nil for unknown modifiers or keys instead of silently binding
    /// the wrong chord.
    public static func parse(_ raw: String) -> HotKeySpec? {
        let parts = raw
            .lowercased()
            .split(separator: "+", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty else { return nil }

        var modifiers: Set<Modifier> = []
        var key: String?

        for part in parts {
            switch part {
            case "alt", "option", "opt":
                modifiers.insert(.option)
            case "cmd", "command", "meta", "super":
                modifiers.insert(.command)
            case "shift":
                modifiers.insert(.shift)
            case "ctrl", "control":
                modifiers.insert(.control)
            default:
                guard key == nil, keyCodes[part] != nil else { return nil }
                key = part
            }
        }

        guard let key, let keyCode = keyCodes[key] else { return nil }
        let mask = modifiers.reduce(UInt32(0)) { $0 | $1.carbonMask }
        return HotKeySpec(keyCode: keyCode, modifiers: mask,
                          modifiersSet: modifiers, keyName: key)
    }

    private static let keyCodes: [String: UInt32] = {
        var map: [String: UInt32] = [
            "space": 49, "return": 36, "enter": 36, "tab": 48,
            "escape": 53, "esc": 53, "backspace": 51, "delete": 51,
            "left": 123, "right": 124, "down": 125, "up": 126,
            "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96,
            "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
            "f11": 103, "f12": 111,
            "-": 27, "=": 24, "[": 33, "]": 30, ";": 41, "'": 39,
            ",": 43, ".": 47, "/": 44, "\\": 42, "`": 50,
        ]
        let letters: [Character: UInt32] = [
            "a": 0, "b": 11, "c": 8, "d": 2, "e": 14, "f": 3, "g": 5,
            "h": 4, "i": 34, "j": 38, "k": 40, "l": 37, "m": 46, "n": 45,
            "o": 31, "p": 35, "q": 12, "r": 15, "s": 1, "t": 17, "u": 32,
            "v": 9, "w": 13, "x": 7, "y": 16, "z": 6,
        ]
        for (character, code) in letters { map[String(character)] = code }
        let digits: [Character: UInt32] = [
            "0": 29, "1": 18, "2": 19, "3": 20, "4": 21,
            "5": 23, "6": 22, "7": 26, "8": 28, "9": 25,
        ]
        for (character, code) in digits { map[String(character)] = code }
        return map
    }()
}
