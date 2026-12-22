import Foundation
import SidecarCore

/// Reads the page identity, outline, document and selection for one prompt.
///
/// `notion.db` is opened read-only through `BlockStore`; the store is loaded on
/// first use and automatically refreshed whenever `notion.db` or its WAL
/// changes on disk, so newly created or edited pages/blocks are never missed.
@MainActor
final class NotionContext {
    struct Snapshot {
        var pageID: String?
        var collectionID: String?
        var title: String?
        var document: String?
        var database: String?
        var outline: String?
        var truncated: Bool
        var lastEdited: Double?
        var selection: SelectionContext?
        var blockID: String?
        var isCollection: Bool
        var schemaMismatch: Bool
        var warnings: [String]
    }

    struct IdentitySummary: Sendable {
        let pageID: String?
        let collectionID: String?
        let urlBlockID: String?
        let title: String?
        let isCollection: Bool
        let lastEdited: Double?
        let cachedInStore: Bool
    }

    /// Identity-only resolution for the header/footer, run off the main thread
    /// so the ~200 ms index load never stalls the panel. Each call owns its
    /// `BlockStore`; the send path keeps its own instance.
    nonisolated static func resolveIdentity(windowTitle: String?,
                                            windowURL: String? = nil) -> IdentitySummary? {
        let virtual = VirtualState.load()
        guard let store = try? BlockStore(userID: virtual?.userID) else { return nil }
        let identity = IdentityResolver.resolve(windowTitle: windowTitle,
                                                windowURL: windowURL,
                                                virtual: virtual,
                                                store: store)
        let inStore = identity.pageID.map { store.block($0) != nil } ?? false
        return IdentitySummary(pageID: identity.pageID,
                               collectionID: identity.collectionID,
                               urlBlockID: identity.urlBlockID,
                               title: identity.title,
                               isCollection: identity.collectionID != nil,
                               lastEdited: identity.pageID.flatMap { store.block($0)?.lastEdited },
                               cachedInStore: inStore)
    }

    private var store: BlockStore?
    private var storeFingerprint: String?
    private var loadError: String?

    /// Load the index once, on the main thread, so identity and the first send
    /// never pay the ~200ms cost again.
    func warmUp() {
        prepare()
    }

    /// Reloads `notion.db` if the main database file or its WAL changed on disk.
    func reloadIfNeeded() {
        let current = BlockStore.databaseFingerprint()
        if store != nil, current != nil, current == storeFingerprint {
            return
        }
        loadError = nil
        store = nil
        prepare()
    }

    /// Identity from the warm store. Nil when the store could not be loaded;
    /// callers fall back to a fresh background index for newly created pages.
    func identity(windowTitle: String?, windowURL: String? = nil) -> IdentitySummary? {
        guard let store else { return nil }
        let virtual = VirtualState.load()
        let identity = IdentityResolver.resolve(windowTitle: windowTitle,
                                                windowURL: windowURL,
                                                virtual: virtual,
                                                store: store)
        let inStore = identity.pageID.map { store.block($0) != nil } ?? false
        return IdentitySummary(pageID: identity.pageID,
                               collectionID: identity.collectionID,
                               urlBlockID: identity.urlBlockID,
                               title: identity.title,
                               isCollection: identity.collectionID != nil,
                               lastEdited: identity.pageID.flatMap { store.block($0)?.lastEdited },
                               cachedInStore: inStore)
    }

    /// Fast block lookup from the warm store (page-scoped when `pageID` is known).
    func resolveBlockID(text: String, pageID: String?, refreshIfMissing: Bool = false) -> ResolvedBlock? {
        if let pageID, store?.block(pageID) == nil {
            reloadIfNeeded()
        }
        guard let store else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return nil }
        let result = BlockResolver.resolve(selection: trimmed, pageID: pageID, store: store)
        if result.blockID == nil, refreshIfMissing {
            let before = storeFingerprint
            reloadIfNeeded()
            if storeFingerprint != before, let refreshed = self.store {
                return BlockResolver.resolve(selection: trimmed, pageID: pageID, store: refreshed)
            }
        }
        return result
    }

    struct AttachmentDocument {
        let pageID: String
        let title: String
        let markdown: String
        let truncated: Bool
    }

    func attachment(pageID: String, maxChars: Int) -> AttachmentDocument? {
        reloadIfNeeded()
        guard let store, let block = store.block(pageID) else { return nil }
        let rendered = MarkdownRenderer(store: store, maxChars: maxChars).render(pageID: pageID)
        guard !rendered.markdown.isEmpty else { return nil }
        return AttachmentDocument(pageID: pageID,
                                  title: store.titleText(of: block),
                                  markdown: rendered.markdown,
                                  truncated: rendered.truncated)
    }

    /// Page search for @-mentions: title substring, current user's pages only.
    func searchPages(_ query: String, limit: Int = 20) -> [(id: String, title: String)] {
        reloadIfNeeded()
        guard let store else { return [] }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var results: [(String, String)] = []
        for (title, ids) in store.pagesByTitleSnapshot where !title.isEmpty {
            guard needle.isEmpty || title.lowercased().contains(needle) else { continue }
            for id in ids.prefix(1) { results.append((id, title)) }
            if results.count >= limit { break }
        }
        if needle.isEmpty {
            return results.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
        }
        results.sort { lhs, rhs in
            let l = lhs.1.lowercased().hasPrefix(needle) ? 0 : 1
            let r = rhs.1.lowercased().hasPrefix(needle) ? 0 : 1
            return l == r ? lhs.1 < rhs.1 : l < r
        }
        return results.map { (id: $0.0, title: $0.1) }
    }

    private func prepare() {
        guard store == nil, loadError == nil else { return }
        do {
            let fingerprint = BlockStore.databaseFingerprint()
            store = try BlockStore(userID: VirtualState.load()?.userID)
            storeFingerprint = fingerprint
            if let store {
                Log.write("context: notion.db index loaded in \(Int(store.loadMS)) ms")
            }
        } catch {
            loadError = "\(error)"
            Log.write("context: notion.db unavailable: \(error)")
        }
    }

    func snapshot(windowTitle: String?, windowURL: String? = nil,
                  selection: String?, focusedBlockText: String? = nil,
                  viewport: String?, maxDocumentChars: Int) -> Snapshot {
        reloadIfNeeded()
        let fallbackTitle = IdentityResolver.pageTitle(fromWindowTitle: windowTitle)
        guard let store else {
            let parsedURL = windowURL.flatMap(VirtualState.parseURL)
            return Snapshot(pageID: parsedURL?.pageID, collectionID: nil,
                            title: fallbackTitle, document: nil, database: nil, outline: nil,
                            truncated: false, lastEdited: nil,
                            selection: selection.map { SelectionContext(text: $0) },
                            blockID: parsedURL?.blockID,
                            isCollection: false, schemaMismatch: false,
                            warnings: ["notion.db unavailable"])
        }

        let identity = IdentityResolver.resolve(windowTitle: windowTitle,
                                                windowURL: windowURL,
                                                virtual: VirtualState.load(),
                                                store: store)
        let expected = ProcessInfo.processInfo.environment["NOTIONALIA_EXPECT_SCHEMA"]
            .flatMap(Int.init) ?? BlockStore.supportedSchemaVersion
        let schemaMismatch = store.schemaVersion != expected
        let isCollection = identity.collectionID != nil
        var document: String?
        var database: String?
        var outline: String?
        var truncated = false
        var lastEdited: Double?
        if let pageID = identity.pageID, !isCollection, !schemaMismatch {
            outline = MarkdownRenderer(store: store).outline(pageID: pageID)
            let rendered = MarkdownRenderer(store: store, maxChars: maxDocumentChars).render(pageID: pageID)
            document = rendered.markdown.isEmpty ? nil : rendered.markdown
            truncated = rendered.truncated
            lastEdited = store.block(pageID)?.lastEdited
        } else if let collID = identity.collectionID, !schemaMismatch {
            let dbSnap = store.databaseSnapshot(collectionID: collID,
                                                limit: 40,
                                                maxChars: min(maxDocumentChars, 16_000))
            database = dbSnap?.markdown
            lastEdited = dbSnap?.rows.first?.lastEdited
        }

        var selectionContext: SelectionContext?
        var blockID: String?
        if let selection, !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let resolved = BlockResolver.resolve(selection: selection,
                                                 pageID: identity.pageID,
                                                 store: store)
            blockID = resolved.blockID
            selectionContext = SelectionContext(text: selection,
                                                blockID: resolved.blockID,
                                                confidence: resolved.confidence,
                                                spansMultipleBlocks: resolved.spansMultipleBlocks)
        }
        if blockID == nil, let urlBlock = identity.urlBlockID {
            blockID = urlBlock
        }
        if blockID == nil,
           let focusedBlockText,
           !focusedBlockText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let resolved = BlockResolver.resolve(selection: focusedBlockText,
                                                 pageID: identity.pageID,
                                                 store: store)
            blockID = resolved.blockID
        }

        return Snapshot(pageID: identity.pageID,
                        collectionID: identity.collectionID,
                        title: identity.title ?? fallbackTitle,
                        document: document,
                        database: database,
                        outline: outline,
                        truncated: truncated,
                        lastEdited: lastEdited,
                        selection: selectionContext,
                        blockID: blockID,
                        isCollection: isCollection,
                        schemaMismatch: schemaMismatch,
                        warnings: identity.warnings)
    }
}
