import Foundation

public struct ResolvedBlock {
    public let blockID: String?
    public let confidence: String
    public let matchedBy: String
    public let candidates: [String]
    public let kind: SelectionKind
    public let spansMultipleBlocks: Bool

    public init(blockID: String?, confidence: String, matchedBy: String,
                candidates: [String] = [], kind: SelectionKind,
                spansMultipleBlocks: Bool = false) {
        self.blockID = blockID
        self.confidence = confidence
        self.matchedBy = matchedBy
        self.candidates = candidates
        self.kind = kind
        self.spansMultipleBlocks = spansMultipleBlocks
    }
}

/// Maps captured text back to a block ID using the in-memory block index.
/// When `pageID` is known, searches the current page's blocks first (fast,
/// exact, and handles multi-block selections cleanly) before falling back to
/// a workspace-wide lookup.
public enum BlockResolver {

    public static func resolve(selection: String,
                               pageID: String? = nil,
                               store: BlockStore) -> ResolvedBlock {
        let normalized = BlockStore.normalizeForMatch(selection)
        guard normalized.count >= 2 else {
            return ResolvedBlock(blockID: nil, confidence: "none",
                                 matchedBy: "too-short", kind: .selection)
        }

        // 1. Page-scoped search first: eliminates cross-page ambiguity and
        // avoids scanning 48k blocks when the current page is known.
        if let pageID {
            let pageBlocks = store.descendantBlockIDs(ofPage: pageID)
            if !pageBlocks.isEmpty {
                if let hit = matchSingleBlock(normalized: normalized,
                                              candidateIDs: pageBlocks,
                                              store: store) {
                    return hit
                }
                if selection.contains("\n"),
                   let multi = matchMultiBlock(selection: selection,
                                               candidateIDs: pageBlocks,
                                               store: store) {
                    return multi
                }
            }
        }

        // 2. Global search fallback (when pageID is nil or block isn't under pageID).
        if let hit = resolveGlobal(selection: selection, normalized: normalized, store: store) {
            return hit
        }

        // 3. Global multi-line fallback: try matching the first distinctive line.
        if selection.contains("\n") {
            let lines = selection.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { BlockStore.normalizeForMatch($0).count >= 4 }
            for line in lines.prefix(3) {
                let normLine = BlockStore.normalizeForMatch(line)
                if let hit = resolveGlobal(selection: line, normalized: normLine, store: store) {
                    return ResolvedBlock(blockID: hit.blockID,
                                         confidence: hit.confidence == "high" ? "medium" : hit.confidence,
                                         matchedBy: "multi-block-global",
                                         candidates: hit.candidates,
                                         kind: .selection,
                                         spansMultipleBlocks: lines.count > 1)
                }
            }
        }

        return ResolvedBlock(blockID: nil, confidence: "none",
                             matchedBy: "no-match", kind: .selection)
    }

    private static func matchSingleBlock(normalized: String,
                                         candidateIDs: [String],
                                         store: BlockStore) -> ResolvedBlock? {
        var exact: [String] = []
        var contains: [(id: String, length: Int)] = []

        for id in candidateIDs {
            guard let block = store.block(id) else { continue }
            let plain = BlockStore.normalizeForMatch(store.plainText(of: block))
            guard !plain.isEmpty else { continue }
            if plain == normalized {
                exact.append(id)
            } else if plain.contains(normalized) {
                contains.append((id, plain.count))
            }
        }

        if exact.count == 1 {
            return ResolvedBlock(blockID: exact[0], confidence: "high",
                                 matchedBy: "exact-block", kind: .block)
        }
        if exact.count > 1 {
            return ResolvedBlock(blockID: exact[0], confidence: "medium",
                                 matchedBy: "exact-ambiguous",
                                 candidates: Array(exact.prefix(5)), kind: .block)
        }

        contains.sort { $0.length < $1.length }
        if let best = contains.first {
            let tied = contains.filter { $0.length == best.length }.map(\.id)
            if tied.count == 1 {
                return ResolvedBlock(blockID: best.id, confidence: "high",
                                     matchedBy: "contains-unique", kind: .selection)
            }
            return ResolvedBlock(blockID: best.id, confidence: "medium",
                                 matchedBy: "contains-ambiguous",
                                 candidates: Array(tied.prefix(5)), kind: .selection)
        }
        return nil
    }

    private static func matchMultiBlock(selection: String,
                                        candidateIDs: [String],
                                        store: BlockStore) -> ResolvedBlock? {
        let lines = selection.components(separatedBy: .newlines)
            .map { BlockStore.normalizeForMatch($0) }
            .filter { $0.count >= 2 }
        guard !lines.isEmpty else { return nil }

        let indexed: [(id: String, plain: String)] = candidateIDs.compactMap { id in
            guard let block = store.block(id) else { return nil }
            let plain = BlockStore.normalizeForMatch(store.plainText(of: block))
            return plain.isEmpty ? nil : (id, plain)
        }

        var matched: [String] = []
        var seen = Set<String>()
        for line in lines {
            if let exact = indexed.first(where: { $0.plain == line }) {
                if seen.insert(exact.id).inserted { matched.append(exact.id) }
            } else if let partial = indexed.first(where: { $0.plain.contains(line) || line.contains($0.plain) }) {
                if seen.insert(partial.id).inserted { matched.append(partial.id) }
            }
        }

        guard let first = matched.first else { return nil }
        return ResolvedBlock(blockID: first,
                             confidence: matched.count >= 2 ? "high" : "medium",
                             matchedBy: matched.count > 1 ? "multi-block" : "line-in-page",
                             candidates: Array(matched.prefix(5)),
                             kind: .selection,
                             spansMultipleBlocks: matched.count > 1)
    }

    private static func resolveGlobal(selection: String,
                                      normalized: String,
                                      store: BlockStore) -> ResolvedBlock? {
        let probe = probeWindows(selection)
        var candidateIDs: [String] = []
        var seen = Set<String>()

        for window in probe {
            for id in store.candidateIDs(containing: window) where seen.insert(id).inserted {
                candidateIDs.append(id)
                if candidateIDs.count >= 4000 { break }
            }
            if candidateIDs.count >= 4000 { break }
        }

        // No raw hit (markup may split the text). Fall back to a full scan but
        // stop as soon as a unique exact match is found.
        if candidateIDs.isEmpty {
            store.ensureAllBlocksLoaded()
            for block in store.blocks.values {
                guard block.type != "page" else { continue }
                let plain = BlockStore.normalizeForMatch(store.plainText(of: block))
                if plain == normalized {
                    candidateIDs.append(block.id)
                    if candidateIDs.count > 1 { break }
                }
            }
        }

        return matchSingleBlock(normalized: normalized, candidateIDs: candidateIDs, store: store)
    }

    private static func probeWindows(_ text: String) -> [String] {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard flat.count >= 6 else { return [flat] }
        var out: [String] = []
        // The full selection is the most selective probe when it lives in one segment.
        if flat.count <= 300 { out.append(flat) }
        out.append(String(flat.prefix(24)))
        if flat.count > 48 {
            let mid = flat.index(flat.startIndex, offsetBy: flat.count / 2)
            out.append(String(flat[mid...].prefix(24)))
            out.append(String(flat.suffix(24)))
        }
        var seen = Set<String>()
        return out.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
