import Foundation
import SidecarCore

/// Tolerant config decoding: a missing (or partially edited) key falls back to
/// its default instead of refusing to launch.
public struct SidecarConfig: Codable {
    public var server = Server()
    public var model = Model()
    public var agent = Agent()
    public var write = Write()
    public var session = Session()
    public var selectionCapture = "hotkey"
    public var hotkey = "alt+space"
    public var locale = "en"
    public var panel = Panel()
    public var context = Context()
    public var render = Render()
    /// Name of the Notion MCP server in the OpenCode config. Tool ids are
    /// `<mcpServer>_<tool>`; the write guard and the workspace guard file use
    /// the same name, so a renamed server stays covered.
    public var mcpServer = WorkspaceGuardRules.defaultServer

    public struct Server: Codable {
        public var baseURL = "http://127.0.0.1:49374"
        public init() {}
        public init(from decoder: Decoder) throws {
            self.init()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            baseURL = c.value(.baseURL, baseURL)
        }
    }

    public struct Model: Codable {
        public var id: String?
        public var providerID: String?
        public var pinnedModels: [String] = []
        public init() {}

        enum CodingKeys: String, CodingKey {
            case id, providerID, pinnedModels
        }

        public init(from decoder: Decoder) throws {
            self.init()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil
            providerID = (try? c.decodeIfPresent(String.self, forKey: .providerID)) ?? nil
            pinnedModels = c.value(.pinnedModels, pinnedModels)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            // Keep `id: null` / `providerID: null` in the file: they mean
            // "ask OpenCode for the current model", not "missing key".
            try container.encode(id, forKey: .id)
            try container.encode(providerID, forKey: .providerID)
            try container.encode(pinnedModels, forKey: .pinnedModels)
        }
    }

    public struct Agent: Codable {
        public var `default` = "plan"
        public var options = ["plan", "build"]
        public init() {}
        public init(from decoder: Decoder) throws {
            self.init()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            `default` = c.value(.default, `default`)
            options = c.value(.options, options)
        }
    }

    public struct Write: Codable {
        public var defaultMode = "readonly"
        public init() {}
        public init(from decoder: Decoder) throws {
            self.init()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            defaultMode = c.value(.defaultMode, defaultMode)
        }
    }

    public struct Session: Codable {
        public var scope = "page"
        public init() {}
        public init(from decoder: Decoder) throws {
            self.init()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            scope = c.value(.scope, scope)
        }
    }

    public struct Panel: Codable {
        public var width: Double = 440
        public var minWidth: Double = 360
        public var maxWidth: Double = 720
        public var minHeight: Double = 400
        public var heightRatio: Double = 0.75
        public var gap: Double = 12
        public var side = "right"
        public var pinned = false
        public var takeoverAIChat = true
        public var historySidebarWidth: Double = 280
        public init() {}
        public init(from decoder: Decoder) throws {
            self.init()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            width = c.value(.width, width)
            minWidth = c.value(.minWidth, minWidth)
            maxWidth = c.value(.maxWidth, maxWidth)
            minHeight = c.value(.minHeight, minHeight)
            heightRatio = c.value(.heightRatio, heightRatio)
            gap = c.value(.gap, gap)
            side = c.value(.side, side)
            pinned = c.value(.pinned, pinned)
            takeoverAIChat = c.value(.takeoverAIChat, takeoverAIChat)
            historySidebarWidth = c.value(.historySidebarWidth, historySidebarWidth)
        }

        public var geometry: PanelGeometry {
            PanelGeometry(width: width, minWidth: minWidth, maxWidth: maxWidth,
                          heightRatio: heightRatio, gap: gap, minHeight: minHeight)
        }
    }

    public struct Context: Codable {
        public var maxDocChars = 60000
        /// Pages up to this size inline `[document]` on turn 1; longer pages
        /// send `[outline]` + compact `[viewport]` and rely on `notionalia_read_page`
        /// on demand (or explicit Re-inject).
        public var inlineDocChars = ContextBudget.defaultInlineDocChars
        public var viewportChars = 4000
        public init() {}
        public init(from decoder: Decoder) throws {
            self.init()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            maxDocChars = c.value(.maxDocChars, maxDocChars)
            inlineDocChars = c.value(.inlineDocChars, inlineDocChars)
            viewportChars = c.value(.viewportChars, viewportChars)
        }
    }

    public struct Render: Codable {
        public var highlight = true
        public var katex = true
        public init() {}
        public init(from decoder: Decoder) throws {
            self.init()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            highlight = c.value(.highlight, highlight)
            katex = c.value(.katex, katex)
        }
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        server = c.value(.server, Server())
        model = c.value(.model, Model())
        agent = c.value(.agent, Agent())
        write = c.value(.write, Write())
        session = c.value(.session, Session())
        selectionCapture = c.value(.selectionCapture, "hotkey")
        hotkey = c.value(.hotkey, "alt+space")
        locale = c.value(.locale, "en")
        panel = c.value(.panel, Panel())
        context = c.value(.context, Context())
        render = c.value(.render, Render())
        mcpServer = c.value(.mcpServer, WorkspaceGuardRules.defaultServer)
        if mcpServer.trimmingCharacters(in: .whitespaces).isEmpty {
            mcpServer = WorkspaceGuardRules.defaultServer
        }
    }

    enum CodingKeys: String, CodingKey {
        case server, model, agent, write, session
        case selectionCapture, hotkey, locale, panel, context, render
        case mcpServer
    }
}

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        if let decoded = try? decodeIfPresent(T.self, forKey: key) {
            return decoded
        }
        return fallback
    }
}

/// Owns `~/Library/Application Support/Notionalia/config.json`.
public final class ConfigStore {
    public let directory: URL
    public let configURL: URL
    public var config: SidecarConfig
    /// True when this launch created a fresh config (first run).
    public let isNew: Bool

    public init(baseDirectory: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask)[0]
        let override = ProcessInfo.processInfo.environment["NOTIONALIA_CONFIG_DIR"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        let target = baseDirectory
            ?? override
            ?? support.appendingPathComponent("Notionalia", isDirectory: true)
        if baseDirectory == nil, override == nil {
            Self.migrateLegacySupport(to: target, support: support)
        }
        directory = target
        configURL = directory.appendingPathComponent("config.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        if let data = try? Data(contentsOf: configURL),
           let decoded = try? JSONDecoder().decode(SidecarConfig.self, from: data) {
            config = decoded
            isNew = false
        } else {
            config = SidecarConfig()
            isNew = true
            save()
        }
    }

    /// Copies settings, session history and panel memory from the pre-rename
    /// `OpenCodeSidecar` folder. Never overwrites the new folder.
    private static func migrateLegacySupport(to target: URL, support: URL) {
        let manager = FileManager.default
        let legacy = support.appendingPathComponent("OpenCodeSidecar", isDirectory: true)
        guard manager.fileExists(atPath: legacy.path) else { return }
        try? manager.createDirectory(at: target, withIntermediateDirectories: true)
        for name in ["config.json", "sessions.json", "panel-memory.json"] {
            let source = legacy.appendingPathComponent(name)
            let destination = target.appendingPathComponent(name)
            if manager.fileExists(atPath: source.path),
               !manager.fileExists(atPath: destination.path) {
                try? manager.copyItem(at: source, to: destination)
            }
        }
    }

    public func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(config) {
            try? data.write(to: configURL, options: .atomic)
        }
    }
}

/// Directories shared by the app and its helpers.
public enum PanelPaths {
    /// OpenCode sessions for the panel run here, so the workspace guard applies.
    public static var workspace: String {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/notionalia/workspace", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }
}

public enum Log {
    public static var url: URL?
    public static func write(_ message: String) {
        let line = "[\(Self.stamp())] \(message)\n"
        FileHandle.standardError.write(Data(line.utf8))
        guard let url else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter.string(from: Date())
    }
}
