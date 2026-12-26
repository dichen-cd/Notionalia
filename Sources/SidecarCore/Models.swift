import Foundation

// MARK: - Probe output

public struct TargetInfo: Codable {
    public var bundleID: String?
    public var name: String?
    public var pid: pid_t
    public var frontmost: Bool
    public var isNotion: Bool
    public var screenLocked: Bool

    public init(bundleID: String?, name: String?, pid: pid_t, frontmost: Bool, screenLocked: Bool = false) {
        self.bundleID = bundleID
        self.name = name
        self.pid = pid
        self.frontmost = frontmost
        self.isNotion = (bundleID == "notion.id")
        self.screenLocked = screenLocked
    }
}

public struct Identity: Codable {
    public var pageID: String?
    public var title: String?
    public var spaceID: String?
    public var userID: String?
    public var windowTitle: String?
    public var source: String
    public var confidence: String
    public var warnings: [String]
    /// Set when the window shows a database (collection) rather than a page.
    public var collectionID: String?
    /// Set when the active URL includes a `#<blockID>` fragment.
    public var urlBlockID: String?

    public init(pageID: String? = nil, title: String? = nil, spaceID: String? = nil,
                userID: String? = nil, windowTitle: String? = nil,
                source: String = "none", confidence: String = "low", warnings: [String] = [],
                collectionID: String? = nil, urlBlockID: String? = nil) {
        self.pageID = pageID
        self.title = title
        self.spaceID = spaceID
        self.userID = userID
        self.windowTitle = windowTitle
        self.source = source
        self.confidence = confidence
        self.warnings = warnings
        self.collectionID = collectionID
        self.urlBlockID = urlBlockID
    }
}

public struct DocumentSnapshot: Codable {
    public var markdown: String
    public var chars: Int
    public var blockCount: Int
    public var truncated: Bool
    public var ms: Double

    public init(markdown: String, chars: Int, blockCount: Int, truncated: Bool, ms: Double) {
        self.markdown = markdown
        self.chars = chars
        self.blockCount = blockCount
        self.truncated = truncated
        self.ms = ms
    }
}

public struct ViewportSnapshot: Codable {
    public var text: String
    public var chars: Int
    public var source: String
    public var nodeCount: Int
    public var ms: Double

    public init(text: String, source: String, nodeCount: Int, ms: Double) {
        self.text = text
        self.chars = text.count
        self.source = source
        self.nodeCount = nodeCount
        self.ms = ms
    }
}

public enum SelectionKind: String, Codable {
    case selection
    case block
    case none
}

public struct SelectionSnapshot: Codable {
    public var text: String?
    public var kind: SelectionKind
    public var chars: Int
    public var source: String
    public var ms: Double

    public init(text: String?, kind: SelectionKind, source: String, ms: Double) {
        self.text = text
        self.kind = kind
        self.chars = text?.count ?? 0
        self.source = source
        self.ms = ms
    }
}

public struct BlockMatch: Codable {
    public var blockID: String?
    public var confidence: String
    public var matchedBy: String
    public var candidates: [String]

    public init(blockID: String?, confidence: String, matchedBy: String, candidates: [String] = []) {
        self.blockID = blockID
        self.confidence = confidence
        self.matchedBy = matchedBy
        self.candidates = candidates
    }
}

public struct ProbeReport: Codable {
    public var ok: Bool
    public var generatedAt: String
    public var target: TargetInfo
    public var identity: Identity?
    public var document: DocumentSnapshot?
    public var viewport: ViewportSnapshot?
    public var selection: SelectionSnapshot?
    public var block: BlockMatch?
    public var errors: [String]
    public var timings: [String: Double]

    public init(ok: Bool, generatedAt: String, target: TargetInfo, identity: Identity?,
                document: DocumentSnapshot?, viewport: ViewportSnapshot?,
                selection: SelectionSnapshot?, block: BlockMatch?, errors: [String],
                timings: [String: Double] = [:]) {
        self.ok = ok
        self.generatedAt = generatedAt
        self.target = target
        self.identity = identity
        self.document = document
        self.viewport = viewport
        self.selection = selection
        self.block = block
        self.errors = errors
        self.timings = timings
    }
}

// MARK: - Internals

public struct Block {
    public let id: String
    public let type: String
    public let spaceID: String
    public let metaUserID: String
    public let properties: String?
    public let format: String?
    public let content: String?
    public let parentID: String?
    public let parentTable: String?
    public let collectionID: String?
    public let lastEdited: Double
    public let isTemplate: Bool
    public let isArchivedOrTrashed: Bool

    public init(id: String, type: String, spaceID: String, metaUserID: String,
                properties: String?, format: String?, content: String?,
                parentID: String?, parentTable: String? = nil,
                collectionID: String?, lastEdited: Double,
                isTemplate: Bool = false, isArchivedOrTrashed: Bool = false) {
        self.id = id
        self.type = type
        self.spaceID = spaceID
        self.metaUserID = metaUserID
        self.properties = properties
        self.format = format
        self.content = content
        self.parentID = parentID
        self.parentTable = parentTable
        self.collectionID = collectionID
        self.lastEdited = lastEdited
        self.isTemplate = isTemplate
        self.isArchivedOrTrashed = isArchivedOrTrashed
    }
}

public struct RenderedDocument {
    public let markdown: String
    public let blockCount: Int
    public let truncated: Bool
    /// Heading skeleton with block IDs, cheap enough to send every turn.
    public let outline: String
    public var chars: Int { markdown.count }
}
