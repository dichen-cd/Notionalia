import Foundation

// MARK: - Streaming accumulator

/// Accumulates `session.text.delta` events without re-rendering. The panel only
/// asks for a render when `text.ended` arrives, or after `idle` seconds without
/// a delta (300 ms by default).
public struct StreamAccumulator: Sendable {
    public private(set) var text = ""
    public private(set) var ended = false
    public private(set) var firstTokenAt: TimeInterval?
    public private(set) var lastDeltaAt: TimeInterval?

    public init() {}

    public mutating func reset() {
        text = ""
        ended = false
        firstTokenAt = nil
        lastDeltaAt = nil
    }

    public mutating func appendDelta(_ delta: String, at now: TimeInterval) {
        if firstTokenAt == nil, !delta.isEmpty { firstTokenAt = now }
        text += delta
        lastDeltaAt = now
    }

    /// `session.text.ended` carries the authoritative full text.
    public mutating func end(fullText: String?, at now: TimeInterval) {
        if let fullText, !fullText.isEmpty { text = fullText }
        ended = true
        lastDeltaAt = now
    }

    public func shouldFinalize(at now: TimeInterval, idle: TimeInterval = RenderPolicy.idleInterval) -> Bool {
        RenderPolicy.shouldFinalize(ended: ended, idle: lastDeltaAt.map { now - $0 } ?? .infinity)
    }
}

public enum RenderPolicy {
    /// Finalize a streaming block after this much silence.
    public static let idleInterval: TimeInterval = 0.3

    public static func shouldFinalize(ended: Bool, idle: TimeInterval) -> Bool {
        ended || idle >= idleInterval
    }
}

// MARK: - Prompt assembly

public struct SelectionContext: Sendable, Equatable {
    public var text: String
    public var blockID: String?
    public var confidence: String?
    public var spansMultipleBlocks: Bool

    public init(text: String, blockID: String? = nil, confidence: String? = nil,
                spansMultipleBlocks: Bool = false) {
        self.text = text
        self.blockID = blockID
        self.confidence = confidence
        self.spansMultipleBlocks = spansMultipleBlocks
    }
}

public struct AttachmentContext: Sendable {
    public var title: String
    public var pageID: String
    public var markdown: String
    public var isPartial: Bool

    public init(title: String, pageID: String, markdown: String, isPartial: Bool = false) {
        self.title = title
        self.pageID = pageID
        self.markdown = markdown
        self.isPartial = isPartial
    }
}

public struct PromptContext: Sendable {
    public var pageTitle: String?
    public var pageID: String?
    public var collectionID: String?
    public var blockID: String?
    public var lastEdited: Int?
    public var outline: String?
    public var document: String?
    public var database: String?
    public var viewport: String?
    public var selection: SelectionContext?
    public var attachments: [AttachmentContext]
    public var documentIsPartial: Bool
    /// Set when a long page (> inlineDocChars) omits `[document]` on turn 1 so
    /// the agent knows the page size and to fetch on demand via `notionalia_read_page`.
    public var omittedLongDocumentChars: Int?
    /// True when chatting in full-page Workspace Canvas mode without a bound page
    /// (e.g. Notion `/chat` tab takeover).
    public var workspaceMode: Bool

    public init(pageTitle: String? = nil, pageID: String? = nil,
                collectionID: String? = nil, blockID: String? = nil,
                lastEdited: Int? = nil,
                outline: String? = nil, document: String? = nil,
                database: String? = nil, viewport: String? = nil,
                selection: SelectionContext? = nil,
                attachments: [AttachmentContext] = [],
                documentIsPartial: Bool = false,
                omittedLongDocumentChars: Int? = nil,
                workspaceMode: Bool = false) {
        self.pageTitle = pageTitle
        self.pageID = pageID
        self.collectionID = collectionID
        self.blockID = blockID
        self.lastEdited = lastEdited
        self.outline = outline
        self.document = document
        self.database = database
        self.viewport = viewport
        self.selection = selection
        self.attachments = attachments
        self.documentIsPartial = documentIsPartial
        self.omittedLongDocumentChars = omittedLongDocumentChars
        self.workspaceMode = workspaceMode
    }
}

/// Builds the layered prompt described in plan §5.6. `[document]` is only
/// present when the caller decided the page changed (or this is the first
/// turn); the builder never injects it on its own.
public enum PromptBuilder {
    /// History replay should show what the user typed, not the context layers
    /// that were prepended to it.
    public static func visibleUserText(_ raw: String) -> String {
        if let range = raw.range(of: "[user]\n", options: .backwards) {
            return String(raw[range.upperBound...])
        }
        return raw
    }

    public static func build(context: PromptContext, userText: String) -> String {
        var sections: [String] = []

        var page = [String]()
        if let title = context.pageTitle, !title.isEmpty { page.append("title: \(title)") }
        if let id = context.pageID, !id.isEmpty { page.append("pageID: \(id)") }
        if let collID = context.collectionID, !collID.isEmpty {
            page.append("collectionID: \(collID)")
            page.append("dataSourceURL: collection://\(collID)")
        }
        if let blockID = context.blockID, !blockID.isEmpty,
           context.selection?.blockID == nil {
            page.append("blockID: \(blockID)")
        }
        if let edited = context.lastEdited { page.append("lastEdited: \(edited)") }
        if let omittedChars = context.omittedLongDocumentChars {
            page.append("documentChars: \(omittedChars)")
            page.append("note: long page body omitted to save context; use notionalia_read_page(page_id) or notion-fetch with pageID if you need sections outside [outline]/[viewport]")
        } else if context.collectionID != nil {
            page.append("note: database view; use [database], notionalia_query_database, or notion-query-data-sources with dataSourceURL instead of notion-search")
        } else if let id = context.pageID, !id.isEmpty, context.document == nil {
            page.append("note: use notionalia_read_page or notion-fetch with pageID instead of notion-search if you need the page content")
        }
        if !page.isEmpty {
            sections.append("[page]\n" + page.joined(separator: "\n"))
        } else if context.workspaceMode {
            sections.append("""
            [workspace]
            mode: full-page workspace chat (no single page bound)
            note: use notionalia_search_local, notionalia_read_page, notionalia_query_database, or Notion MCP tools on demand to read or edit workspace content
            """)
        }

        if let outline = context.outline, !outline.isEmpty {
            sections.append("[outline]\n" + outline)
        }

        if let selection = context.selection,
           !selection.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var lines = ["text: \"\"\"\(selection.text)\"\"\""]
            if let blockID = selection.blockID {
                let confidence = selection.confidence.map { " (confidence: \($0))" } ?? ""
                lines.append("blockID: \(blockID)\(confidence)")
            }
            if selection.spansMultipleBlocks {
                lines.append("note: the selection may span multiple blocks")
            }
            sections.append("[selection]\n" + lines.joined(separator: "\n"))
        }

        if !context.attachments.isEmpty {
            var lines = ["[attached]"]
            for (index, attachment) in context.attachments.enumerated() {
                let partial = attachment.isPartial ? " (partial)" : ""
                lines.append("--- \(index + 1). \(attachment.title) (\(attachment.pageID))\(partial)")
                lines.append(attachment.markdown)
            }
            sections.append(lines.joined(separator: "\n"))
        }

        if let viewport = context.viewport, !viewport.isEmpty {
            sections.append("[viewport]\n" + viewport)
        }

        if let database = context.database, !database.isEmpty {
            sections.append("[database]\n" + database)
        }

        if let document = context.document, !document.isEmpty {
            let note = context.documentIsPartial
                ? "note: the page was too long; only part of it is included\n"
                : ""
            sections.append("[document]\n" + note + document)
        }

        sections.append("[user]\n" + userText)
        return sections.joined(separator: "\n\n")
    }
}
