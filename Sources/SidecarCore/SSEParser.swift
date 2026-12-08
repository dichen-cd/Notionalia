import Foundation

/// One dispatched server-sent event: the optional `event:` name plus the
/// joined `data:` payload.
public struct SSEMessage: Equatable, Sendable {
    public let event: String?
    public let data: String
    public let id: String?

    public init(event: String?, data: String, id: String?) {
        self.event = event
        self.data = data
        self.id = id
    }
}

/// Incremental `text/event-stream` parser.
///
/// Feed raw chunks as they arrive; complete messages come back. Framing is by
/// blank line **on the byte level** — `URLSession.AsyncBytes.lines` drops empty
/// lines, so events separated by `\n\n` would never be dispatched there.
public struct SSEParser {
    private var bytes = Data()

    public init() {}

    public mutating func feed(bytes chunk: Data) -> [SSEMessage] {
        bytes.append(chunk)
        var messages: [SSEMessage] = []
        while let separator = Self.nextSeparator(in: bytes) {
            let block = bytes.subdata(in: bytes.startIndex..<separator.lowerBound)
            bytes.removeSubrange(bytes.startIndex..<separator.upperBound)
            if let message = Self.parse(block) { messages.append(message) }
        }
        return messages
    }

    /// Convenience for tests and line-oriented callers.
    public mutating func feed(_ chunk: String) -> [SSEMessage] {
        feed(bytes: Data(chunk.utf8))
    }

    /// A trailing block without its blank-line terminator (stream closed).
    public mutating func flush() -> SSEMessage? {
        defer { bytes.removeAll() }
        guard !bytes.isEmpty else { return nil }
        return Self.parse(bytes)
    }

    static func nextSeparator(in data: Data) -> Range<Data.Index>? {
        let lf = Data([0x0A, 0x0A])
        let crlf = Data([0x0D, 0x0A, 0x0D, 0x0A])
        let a = data.range(of: lf)
        let b = data.range(of: crlf)
        switch (a, b) {
        case (nil, nil): return nil
        case (let x?, nil): return x
        case (nil, let y?): return y
        case (let x?, let y?): return x.lowerBound <= y.lowerBound ? x : y
        }
    }

    static func parse(_ block: Data) -> SSEMessage? {
        // Swift treats CRLF as one grapheme, so `split(separator: "\n")` would
        // silently keep "a\r\nb" as a single line. Normalize first.
        let text = String(decoding: block, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var event: String?
        var id: String?
        var data: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.isEmpty || line.hasPrefix(":") { continue }
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let field = String(parts[0])
            var value = parts.count > 1 ? String(parts[1]) : ""
            if value.hasPrefix(" ") { value.removeFirst() }
            switch field {
            case "event": event = value
            case "data": data.append(value)
            case "id": id = value
            default: break
            }
        }
        guard !data.isEmpty else { return nil }
        return SSEMessage(event: event, data: data.joined(separator: "\n"), id: id)
    }
}
