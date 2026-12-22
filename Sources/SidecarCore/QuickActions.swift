import Foundation

/// Built-in Notion-AI-style quick actions triggered either from the selection
/// action chips or by typing `/` in the composer.
public struct QuickAction: Sendable, Equatable, Identifiable {
    public let id: String
    public let command: String
    public let title: String
    public let subtitle: String
    public let showInSelectionBar: Bool
    public let buildOnly: Bool

    public init(id: String, command: String, title: String, subtitle: String,
                showInSelectionBar: Bool = false, buildOnly: Bool = false) {
        self.id = id
        self.command = command
        self.title = title
        self.subtitle = subtitle
        self.showInSelectionBar = showInSelectionBar
        self.buildOnly = buildOnly
    }

    public static let all: [QuickAction] = [
        QuickAction(id: "summarize", command: "/summarize", title: "Summarize",
                    subtitle: "Concise key takeaways of the selection or page",
                    showInSelectionBar: true),
        QuickAction(id: "improve", command: "/improve", title: "Improve",
                    subtitle: "Tighten clarity, structure, and flow",
                    showInSelectionBar: true),
        QuickAction(id: "translate", command: "/translate", title: "Translate",
                    subtitle: "Translate between Chinese and English",
                    showInSelectionBar: true),
        QuickAction(id: "fix", command: "/fix", title: "Fix grammar",
                    subtitle: "Fix grammar, spelling, and phrasing",
                    showInSelectionBar: true),
        QuickAction(id: "explain", command: "/explain", title: "Explain",
                    subtitle: "Explain concepts clearly with examples"),
        QuickAction(id: "tasks", command: "/tasks", title: "Action items",
                    subtitle: "Extract concrete tasks and next steps"),
        QuickAction(id: "apply", command: "/apply", title: "Apply edit",
                    subtitle: "Rewrite and update the selected block in Notion",
                    showInSelectionBar: true, buildOnly: true),
    ]

    public static func matching(_ query: String, isBuildMode: Bool) -> [QuickAction] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "/", with: "")
        return all.filter { action in
            if action.buildOnly && !isBuildMode { return false }
            if needle.isEmpty { return true }
            return action.id.contains(needle)
                || action.title.lowercased().contains(needle)
                || action.subtitle.lowercased().contains(needle)
        }
    }

    public func buildPrompt(hasSelection: Bool, isBuildMode: Bool) -> String {
        let target = hasSelection ? "the selected text" : "this page"
        switch id {
        case "summarize":
            return "Summarize \(target) concisely with the main takeaways as bullet points. Match the language of the source."
        case "improve":
            return "Rewrite \(target) to be clearer, tighter, and better structured while preserving the original meaning and language."
        case "translate":
            return "Translate \(target): if it is mainly in Chinese, translate to natural English; if mainly in English, translate to natural Chinese. Preserve formatting."
        case "fix":
            return "Fix grammar, spelling, and awkward phrasing in \(target) with minimal changes. Keep the original language and tone."
        case "explain":
            return "Explain \(target) clearly and concisely, highlighting key concepts and any implicit assumptions."
        case "tasks":
            return "Extract concrete action items, decisions, and follow-up tasks from \(target) as a checklist."
        case "apply":
            if isBuildMode {
                return hasSelection
                    ? "Improve the selected text and apply the replacement directly to its Notion block using notion-update-page (keep edits minimal and scoped to that block)."
                    : "Review the current page and apply concise clarity/formatting improvements directly using notion-update-page."
            } else {
                return "Draft an improved replacement for \(target) as a clear before/after diff (read-only mode)."
            }
        default:
            return title
        }
    }
}
