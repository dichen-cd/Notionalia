import Foundation

/// Pure context-injection & deduplication policy combining:
/// 1. Deduplication across turns (`[outline]` sent once per page/edit; `[viewport]`
///    omitted when unchanged or already covered by an injected `[document]`).
/// 2. Lazy long-page mode: short/medium pages (<= `inlineDocChars`, default 8,000)
///    inline `[document]` on turn 1; longer pages send `[outline]` + compact
///    `[viewport]` and let the agent pull full text via `notionalia_read_page`
///    unless the user explicitly triggered Re-inject.
public struct ContextDecision: Sendable, Equatable {
    public let includeDocument: Bool
    public let includeDatabase: Bool
    public let includeOutline: Bool
    public let includeViewport: Bool
    public let viewportMaxChars: Int
    public let omittedLongDocumentChars: Int?
    public let isPageUpdated: Bool
}

public enum ContextBudget {
    /// Pages up to this size inline `[document]` on turn 1; longer pages stay
    /// lazy (`[outline]` + `[viewport]` + `notionalia_read_page` on demand).
    public static let defaultInlineDocChars = 8_000
    /// Compact viewport cap on follow-up scroll turns or long-page views.
    public static let compactViewportChars = 1_600
    /// Larger viewport cap when there is no local `[document]` or `[database]`.
    public static let fallbackViewportChars = 4_000

    public static func decide(
        isCollection: Bool,
        document: String?,
        documentTruncated: Bool,
        database: String?,
        outline: String?,
        viewport: String?,
        lastEdited: Double?,
        previousInjectedEditedAt: Double?,
        lastSentViewport: String?,
        declined: Bool,
        forceFullDocument: Bool,
        inlineDocChars: Int = defaultInlineDocChars
    ) -> ContextDecision {
        let isFirstOrUpdated: Bool
        let isPageUpdated: Bool
        if let prev = previousInjectedEditedAt {
            if let edited = lastEdited, edited > prev + 0.5 {
                isFirstOrUpdated = true
                isPageUpdated = true
            } else {
                isFirstOrUpdated = false
                isPageUpdated = false
            }
        } else {
            isFirstOrUpdated = true
            isPageUpdated = false
        }

        var includeDocument = false
        var includeDatabase = false
        var omittedLongChars: Int?

        if !declined && (isFirstOrUpdated || forceFullDocument) {
            if isCollection {
                includeDatabase = (database?.isEmpty == false)
            } else if let doc = document, !doc.isEmpty {
                let isLong = documentTruncated || doc.count > inlineDocChars
                if isLong && !forceFullDocument {
                    omittedLongChars = doc.count
                } else {
                    includeDocument = true
                }
            }
        }

        // `[outline]` is static per page version: send on turn 1 / edit / force,
        // never repeat verbatim on unchanged follow-up turns.
        let hasOutline = !(outline?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let includeOutline = hasOutline && (isFirstOrUpdated || forceFullDocument)

        // `[viewport]` policy:
        // - If viewport is empty, never send.
        // - If we just injected a complete (non-truncated) `[document]` that already
        //   covers the visible viewport lines, omit `[viewport]` to avoid double-sending.
        // - If this is an unchanged follow-up turn (`viewport == lastSentViewport`),
        //   omit `[viewport]` to avoid repeating identical text every turn.
        // - On follow-up turns of a short page whose complete document is already in
        //   context, also omit `[viewport]` if it is still covered by `document`.
        let cleanViewport = viewport?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var includeViewport = false
        var viewportMaxChars = compactViewportChars

        if !cleanViewport.isEmpty {
            let hasNoBody = (document == nil || document!.isEmpty) && (database == nil || database!.isEmpty)
            let isUnchangedViewport = lastSentViewport.map { normalize($0) == normalize(cleanViewport) } ?? false
            let documentInHistory = !isCollection && !declined && !documentTruncated
                && (document != nil)
                && (includeDocument || (!isFirstOrUpdated && (document!.count <= inlineDocChars)))
            let coveredByDoc = documentInHistory
                && document.map { viewportCoveredByDocument(viewport: cleanViewport, document: $0) } ?? false

            if hasNoBody {
                // Brand-new/uncached page: viewport is the main content.
                viewportMaxChars = fallbackViewportChars
                includeViewport = !isUnchangedViewport
            } else if isCollection {
                // Database view: skip viewport when `[database]` is sent on this turn,
                // or when viewport hasn't changed since last turn.
                viewportMaxChars = compactViewportChars
                includeViewport = !includeDatabase && !isUnchangedViewport
            } else if coveredByDoc {
                // Complete page body is already in context and matches AX viewport.
                includeViewport = false
            } else if isUnchangedViewport && !isFirstOrUpdated {
                // User didn't scroll since the previous turn.
                includeViewport = false
            } else {
                // Long page (initial or scrolled), truncated page, or fresh unsaved AX edits.
                viewportMaxChars = compactViewportChars
                includeViewport = true
            }
        }

        return ContextDecision(
            includeDocument: includeDocument,
            includeDatabase: includeDatabase,
            includeOutline: includeOutline,
            includeViewport: includeViewport,
            viewportMaxChars: viewportMaxChars,
            omittedLongDocumentChars: omittedLongChars,
            isPageUpdated: isPageUpdated
        )
    }

    /// True when the visible AX viewport lines are already present in the cached
    /// Markdown document (>= 80% of non-trivial lines match). Catches unsaved
    /// typing in Notion that hasn't flushed to `notion.db` yet.
    public static func viewportCoveredByDocument(viewport: String, document: String) -> Bool {
        let docNorm = normalize(document)
        guard !docNorm.isEmpty else { return false }
        let lines = viewport.components(separatedBy: .newlines)
            .map(normalize)
            .filter { $0.count >= 6 }
        guard !lines.isEmpty else { return true }
        var matched = 0
        for line in lines {
            if docNorm.contains(line) {
                matched += 1
            }
        }
        return Double(matched) / Double(lines.count) >= 0.8
    }

    public static func clippedViewport(_ text: String?, maxChars: Int) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count > maxChars else { return trimmed }
        return String(trimmed.prefix(maxChars)) + "\n… (viewport clipped)"
    }

    private static func normalize(_ s: String) -> String {
        BlockStore.normalizeForMatch(s)
    }
}
