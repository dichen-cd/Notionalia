import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum DBError: Error, CustomStringConvertible {
    case open(String)
    case prepare(String)
    case step(String)
    case busy(String)

    public var description: String {
        switch self {
        case .open(let m): return "open: \(m)"
        case .prepare(let m): return "prepare: \(m)"
        case .step(let m): return "step: \(m)"
        case .busy(let m): return "busy: \(m)"
        }
    }
}

public final class SQLiteConnection {
    private var handle: OpaquePointer?

    public init(path: String, readOnly: Bool = true) throws {
        var flags = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        flags |= SQLITE_OPEN_URI
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, handle != nil else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close_v2(handle)
            handle = nil
            throw DBError.open(msg)
        }
        sqlite3_busy_timeout(handle, 2000)
        try exec("PRAGMA query_only=1")
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    public var isOpen: Bool { handle != nil }

    public func exec(_ sql: String) throws {
        guard let handle else { throw DBError.open("closed") }
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(err)
            throw DBError.step(msg)
        }
    }

    /// Runs a query, materialising each row before stepping again.
    /// `body` receives column values by name and returns a mapped value.
    public func query<T>(_ sql: String, _ binds: [String?] = [],
                         _ body: (Row) throws -> T) throws -> [T] {
        guard let handle else { throw DBError.open("closed") }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw DBError.prepare(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(stmt) }

        for (i, bind) in binds.enumerated() {
            let idx = Int32(i + 1)
            if let bind {
                sqlite3_bind_text(stmt, idx, bind, -1, SQLITE_TRANSIENT)
            } else {
                sqlite3_bind_null(stmt, idx)
            }
        }

        var out: [T] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                out.append(try body(Row(stmt: stmt)))
            } else if step == SQLITE_DONE {
                break
            } else if step == SQLITE_BUSY {
                throw DBError.busy(String(cString: sqlite3_errmsg(handle)))
            } else {
                throw DBError.step(String(cString: sqlite3_errmsg(handle)))
            }
        }
        return out
    }
}

public struct Row {
    let stmt: OpaquePointer
    private let index: [String: Int32]

    init(stmt: OpaquePointer) {
        self.stmt = stmt
        var map: [String: Int32] = [:]
        for i in 0..<sqlite3_column_count(stmt) {
            if let name = sqlite3_column_name(stmt, i) {
                map[String(cString: name)] = i
            }
        }
        self.index = map
    }

    public func string(_ name: String) -> String? {
        guard let i = index[name], sqlite3_column_type(stmt, i) != SQLITE_NULL,
              let c = sqlite3_column_text(stmt, i) else { return nil }
        return String(cString: c)
    }

    public func double(_ name: String) -> Double? {
        guard let i = index[name], sqlite3_column_type(stmt, i) != SQLITE_NULL else { return nil }
        return sqlite3_column_double(stmt, i)
    }

    public func int(_ name: String) -> Int? {
        guard let i = index[name], sqlite3_column_type(stmt, i) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int64(stmt, i))
    }
}
