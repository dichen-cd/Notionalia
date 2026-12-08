import Foundation

public struct ResolvedBlock {
    public let blockID: String?
    public let confidence: String
    public let matchedBy: String
    public let candidates: [String]
    public let kind: SelectionKind

    public init(blockID: String?, confidence: String, matchedBy: String,
                candidates: [String] = [], kind: SelectionKind) {
        self.blockID = blockID
        self.confidence = confidence
        self.matchedBy = matchedBy
        self.candidates = candidates
        self.kind = kind
    }
}

/// Maps captured text back to a block ID using the in-memory block index.
/// Mention placeholders are already resolved to page titles in `plainText`,
/// which is what ⌘C produces, so no wildcard pass is needed for the common case.
public enum BlockResolver {

    public static func resolve(selection: String, store: BlockStore) -> ResolvedBlock {
        let normalized = BlockStore.normalizeForMatch(selection)
        guard normalized.count >= 2 else {
            return ResolvedBlock(blockID: nil, confidence: "none",
                                 matchedBy: "too-short", kind: .selection)
        }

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
            for block in store.blocks.values {
                guard block.type != "page" else { continue }
                let plain = BlockStore.normalizeForMatch(store.plainText(of: block))
                if plain == normalized {
                    candidateIDs.append(block.id)
                    if candidateIDs.count > 1 { break }
                }
            }
        }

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

        return ResolvedBlock(blockID: nil, confidence: "none",
                             matchedBy: "no-match", kind: .selection)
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
