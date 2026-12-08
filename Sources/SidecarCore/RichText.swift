import Foundation

/// Decoder for Notion's rich-text segment format:
///   `[[ "text", [["b"], ["a", "https://…"]] ], …]`
/// The `‣` placeholder in a segment's text is a reference described by a mark.
public enum RichText {

    public struct Segment {
        public var text: String
        public var marks: [[Any]]

        public init(text: String, marks: [[Any]] = []) {
            self.text = text
            self.marks = marks
        }

        var pageMentionID: String? {
            for m in marks {
                if let t = m.first as? String, t == "p", m.count > 1, let id = m[1] as? String {
                    return id
                }
            }
            return nil
        }

        var userMentionID: String? {
            for m in marks {
                if let t = m.first as? String, t == "u", m.count > 1, let id = m[1] as? String {
                    return id
                }
            }
            return nil
        }

        var dateValue: [String: Any]? {
            for m in marks {
                if let t = m.first as? String, t == "d", m.count > 1 {
                    return m[1] as? [String: Any]
                }
            }
            return nil
        }

        var equation: String? {
            for m in marks {
                if let t = m.first as? String, t == "e", m.count > 1, let e = m[1] as? String {
                    return e
                }
            }
            // Annotation equations sometimes appear as a plain "e" mark on the text itself.
            if marks.contains(where: { ($0.first as? String) == "e" }) {
                return text
            }
            return nil
        }

        var link: String? {
            for m in marks {
                if let t = m.first as? String, t == "a", m.count > 1, let href = m[1] as? String {
                    return href
                }
            }
            return nil
        }

        func hasMark(_ name: String) -> Bool {
            marks.contains { ($0.first as? String) == name }
        }
    }

    // MARK: Parsing

    public static func segments(fromProperties propertiesJSON: String?, key: String = "title") -> [Segment] {
        guard let propertiesJSON, let data = propertiesJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj[key] as? [Any] else { return [] }
        return segments(fromRaw: raw)
    }

    public static func segments(fromRaw raw: [Any]) -> [Segment] {
        var out: [Segment] = []
        for item in raw {
            guard let arr = item as? [Any], let text = arr.first as? String else { continue }
            var marks: [[Any]] = []
            if arr.count > 1, let rawMarks = arr[1] as? [Any] {
                marks = rawMarks.compactMap { $0 as? [Any] }
            }
            out.append(Segment(text: text, marks: marks))
        }
        return out
    }

    /// Extracts a simple string value from a properties field, e.g. `"language"` or `"source"`.
    public static func field(_ propertiesJSON: String?, _ key: String) -> String? {
        guard let propertiesJSON, let data = propertiesJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj[key] as? [Any] else { return nil }
        return segments(fromRaw: raw).map(\.text).joined()
    }

    // MARK: Rendering

    public static func plainText(_ segments: [Segment],
                                 pageTitle: ((String) -> String?)? = nil) -> String {
        segments.map { seg in
            if let pid = seg.pageMentionID {
                return pageTitle?(pid) ?? "[[page: \(pid)]]"
            }
            if seg.dateValue != nil { return dateText(seg.dateValue) }
            if let e = seg.equation { return e }
            if seg.userMentionID != nil { return "@user" }
            return seg.text
        }
        .joined()
        .replacingOccurrences(of: "\u{200b}", with: "")
    }

    public static func markdown(_ segments: [Segment],
                               pageTitle: ((String) -> String?)? = nil) -> String {
        segments.map { seg in
            var body: String

            if let pid = seg.pageMentionID {
                let name = pageTitle?(pid) ?? "page"
                body = "[[page: \(name)|\(pid)]]"
            } else if seg.dateValue != nil {
                body = dateText(seg.dateValue)
            } else if let e = seg.equation {
                body = "$\(e)$"
            } else if seg.userMentionID != nil {
                body = "@user"
            } else {
                body = seg.text
            }

            if let href = seg.link, !body.isEmpty {
                body = "[\(body)](\(href))"
            }
            // Text can itself be a `‣` with an unknown descriptor: keep a visible marker.
            if body == "‣" {
                body = "⟦ref⟧"
            }
            if seg.hasMark("c") { body = "`\(body)`" }
            if seg.hasMark("b") { body = "**\(body)**" }
            if seg.hasMark("i") { body = "*\(body)*" }
            if seg.hasMark("s") { body = "~~\(body)~~" }
            return body
        }
        .joined()
        .replacingOccurrences(of: "\u{200b}", with: "")
    }

    public static func dateText(_ value: [String: Any]?) -> String {
        guard let value else { return "" }
        var out = value["start_date"] as? String ?? ""
        if let start = value["start_time"] as? String, !start.isEmpty {
            out += " " + start
        }
        if let end = value["end_date"] as? String, !end.isEmpty {
            out += " → " + end
        }
        return out.isEmpty ? (value["type"] as? String ?? "") : out
    }
}
