import Foundation
import SQLite3

public struct SafariHistoryEntry: Codable, Equatable, Sendable {
    public let url: String
    public let title: String
    public let visitedAt: Date
}

public enum SafariHistoryReader {
    /// Read-only prepared query. No copying databases, Full Disk Access bypass,
    /// arbitrary SQL, or files/credentials exposed to the model.
    public static func search(database: URL, query: String, limit: Int = 30) throws -> [SafariHistoryEntry] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            throw SafariContextError.executionFailed("无法只读打开 Safari History.db（文件不存在或 macOS 隐私权限未允许）。不绕过权限；可改用本次会话记录。")
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 250)
        let sql = """
        SELECT h.url, COALESCE(v.title, ''), v.visit_time
        FROM history_visits v JOIN history_items h ON h.id = v.history_item
        WHERE h.url LIKE ? ESCAPE '\\' OR v.title LIKE ? ESCAPE '\\'
        ORDER BY v.visit_time DESC LIMIT ?
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SafariContextError.executionFailed("Safari 历史结构不兼容或数据库忙，未读取记录")
        }
        defer { sqlite3_finalize(statement) }
        let escaped = String(query.prefix(300)).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
        let pattern = "%\(escaped)%"
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, pattern, -1, transient)
        sqlite3_bind_text(statement, 2, pattern, -1, transient)
        sqlite3_bind_int(statement, 3, Int32(min(max(limit, 1), 50)))
        var result: [SafariHistoryEntry] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return result }
            guard status == SQLITE_ROW else { throw SafariContextError.executionFailed("Safari 历史查询未完成（数据库忙或隐私限制）") }
            let url = sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? ""
            let title = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
            let date = Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 2))
            result.append(SafariHistoryEntry(url: url, title: title, visitedAt: date))
        }
    }
}
