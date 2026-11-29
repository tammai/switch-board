import Foundation
import SQLite3

/// Raw SQLite access for tests, so they can inspect a Vault file without importing GRDB.
enum SQLiteTestDB {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// Runs one or more statements.
    static func exec(_ path: String, _ sql: String) throws {
        try withDatabase(path) { handle in
            var message: UnsafeMutablePointer<CChar>?
            guard sqlite3_exec(handle, sql, nil, nil, &message) == SQLITE_OK else {
                let text = message.map { String(cString: $0) } ?? "unknown error"
                sqlite3_free(message)
                throw Failure(description: text)
            }
        }
    }

    /// Runs a query and returns every row's columns as text (NULL → nil).
    static func query(_ path: String, _ sql: String) throws -> [[String?]] {
        try withDatabase(path) { handle in
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw Failure(description: String(cString: sqlite3_errmsg(handle)))
            }
            defer { sqlite3_finalize(statement) }
            var rows: [[String?]] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                rows.append((0..<sqlite3_column_count(statement)).map { index in
                    sqlite3_column_text(statement, index).map { String(cString: $0) }
                })
            }
            return rows
        }
    }

    /// The schema objects (type, name, normalised SQL) of user tables, indexes and triggers.
    static func schema(_ path: String) throws -> [[String]] {
        try query(path, """
            SELECT type, name, sql FROM sqlite_master
            WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'grdb_%'
            ORDER BY type, name
            """).map { row in
            [row[0] ?? "", row[1] ?? "", normalise(row[2] ?? "")]
        }
    }

    private static func normalise(_ sql: String) -> String {
        sql.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    private static func withDatabase<T>(_ path: String, _ body: (OpaquePointer?) throws -> T) throws -> T {
        var handle: OpaquePointer?
        guard sqlite3_open(path, &handle) == SQLITE_OK else {
            sqlite3_close(handle)
            throw Failure(description: "cannot open \(path)")
        }
        defer { sqlite3_close(handle) }
        return try body(handle)
    }
}
