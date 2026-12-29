import CryptoKit
import Foundation
import SQLite3

public enum ClipKind: Int { case text = 0, image = 1, files = 2 }

public struct Clip {
    public let id: Int64
    public let kind: ClipKind
    public let preview: String   // 앞 300자. 이미지는 크기, 파일은 경로.
    public let app: String       // 복사한 앱의 bundle id
    public let date: Date
}

/// 클립보드 기록. 이 Mac 의 SQLite 파일 하나에만 둔다. 메인 스레드에서만 쓴다.
public final class ClipStore {
    private var db: OpaquePointer?
    private let maxItems: Int
    private let maxImageBytes: Int
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(directory: URL, maxItems: Int = 1000, maxImageBytes: Int = 300_000_000) throws {
        self.maxItems = maxItems
        self.maxImageBytes = maxImageBytes
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let path = directory.appendingPathComponent("clipboard.sqlite").path
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw failure() }
        chmod(path, 0o600)
        sqlite3_busy_timeout(db, 2000)
        // secure_delete: 지운 기록이 파일 안에 남지 않게 한다.
        guard sqlite3_exec(db, """
            PRAGMA secure_delete = ON;
            CREATE TABLE IF NOT EXISTS items(
              id INTEGER PRIMARY KEY, kind INTEGER NOT NULL, text TEXT NOT NULL,
              data BLOB, app TEXT NOT NULL, hash TEXT NOT NULL UNIQUE, at REAL NOT NULL);
            CREATE INDEX IF NOT EXISTS items_at ON items(at);
            """, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    deinit { sqlite3_close(db) }

    /// 같은 내용이 이미 있으면 맨 위로 올리기만 한다.
    public func add(_ kind: ClipKind, text: String, data: Data? = nil, app: String, at: Date = Date()) throws {
        var h = SHA256()
        h.update(data: Data("\(kind.rawValue)\u{0}".utf8))
        h.update(data: data ?? Data(text.utf8))
        let hash = h.finalize().map { String(format: "%02x", $0) }.joined()
        try run("""
            INSERT INTO items(kind, text, data, app, hash, at) VALUES(?,?,?,?,?,?)
            ON CONFLICT(hash) DO UPDATE SET at = excluded.at, app = excluded.app
            """, [kind.rawValue, text, data, app, hash, at.timeIntervalSince1970])
        try run("DELETE FROM items WHERE id NOT IN (SELECT id FROM items ORDER BY at DESC LIMIT ?)", [maxItems])
        try run("""
            DELETE FROM items WHERE id IN (
              SELECT id FROM (SELECT id, SUM(LENGTH(data)) OVER (ORDER BY at DESC, id DESC) AS total
                              FROM items WHERE data IS NOT NULL) WHERE total > ?)
            """, [maxImageBytes])
    }

    public func list(matching query: String = "", limit: Int = 200) throws -> [Clip] {
        let escaped = query.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        var out: [Clip] = []
        try run("""
            SELECT id, kind, SUBSTR(text, 1, 300), app, at FROM items
            WHERE text LIKE ? ESCAPE '\\' ORDER BY at DESC, id DESC LIMIT ?
            """, ["%\(escaped)%", limit]) { s in
            out.append(Clip(id: sqlite3_column_int64(s, 0),
                            kind: ClipKind(rawValue: Int(sqlite3_column_int(s, 1))) ?? .text,
                            preview: Self.string(s, 2), app: Self.string(s, 3),
                            date: Date(timeIntervalSince1970: sqlite3_column_double(s, 4))))
        }
        return out
    }

    public func content(_ id: Int64) throws -> (text: String, data: Data?)? {
        var out: (String, Data?)?
        try run("SELECT text, data FROM items WHERE id = ?", [id]) { s in
            let data = sqlite3_column_blob(s, 1).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(s, 1))) }
            out = (Self.string(s, 0), data)
        }
        return out
    }

    public func touch(_ id: Int64) throws {
        try run("UPDATE items SET at = ? WHERE id = ?", [Date().timeIntervalSince1970, id])
    }
    public func delete(_ id: Int64) throws { try run("DELETE FROM items WHERE id = ?", [id]) }
    public func deleteAll() throws { try run("DELETE FROM items", []); try run("VACUUM", []) }

    // MARK: -

    private static func string(_ s: OpaquePointer?, _ i: Int32) -> String {
        guard let p = sqlite3_column_text(s, i) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: p, count: Int(sqlite3_column_bytes(s, i))), as: UTF8.self)
    }

    private func failure() -> NSError {
        NSError(domain: "ClipStore", code: Int(sqlite3_errcode(db)),
                userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }

    private func run(_ sql: String, _ args: [Any?], row: (OpaquePointer?) -> Void = { _ in }) throws {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(s) }
        for (n, arg) in args.enumerated() {
            let i = Int32(n + 1)
            switch arg {
            case let v as Int: sqlite3_bind_int64(s, i, Int64(v))
            case let v as Int64: sqlite3_bind_int64(s, i, v)
            case let v as Double: sqlite3_bind_double(s, i, v)
            case let v as String: sqlite3_bind_text(s, i, v, Int32(v.utf8.count), Self.transient)
            case let v as Data:
                _ = v.withUnsafeBytes { sqlite3_bind_blob(s, i, $0.baseAddress, Int32(v.count), Self.transient) }
            default: sqlite3_bind_null(s, i)
            }
        }
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW: row(s)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }
}
