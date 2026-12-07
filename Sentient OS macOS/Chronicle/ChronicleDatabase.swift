//
//  ChronicleDatabase.swift
//  Sentient OS macOS
//
//  A minimal SQLite3 wrapper for the Chronicle's own database: prepared statements, typed binds
//  and column reads, transactions. Not thread-safe on its own; Chronicle serializes every call.
//  Doc: Chronicle/Documentation - Chronicle (Knowledge History).md
//

import Foundation
import SQLite3

nonisolated final class ChronicleDatabase {
    struct Failure: Error, CustomStringConvertible {
        let code: Int32
        let message: String
        var description: String { "SQLite \(code): \(message)" }
    }

    private var handle: OpaquePointer?
    private static var transient: sqlite3_destructor_type { unsafeBitCast(-1, to: sqlite3_destructor_type.self) }

    init(url: URL) throws {
        let existed = FileManager.default.fileExists(atPath: url.path)
        var opened: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &opened,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard status == SQLITE_OK, let opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open"
            if let opened { sqlite3_close_v2(opened) }
            throw Failure(code: status, message: message)
        }
        handle = opened
        sqlite3_busy_timeout(opened, 5_000)
        if !existed { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA synchronous = NORMAL")
        try execute("PRAGMA foreign_keys = ON")
        try execute("PRAGMA trusted_schema = OFF")
    }

    deinit { close() }

    func close() {
        if let handle { sqlite3_close_v2(handle) }
        handle = nil
    }

    func execute(_ sql: String) throws {
        guard let handle else { throw Failure(code: SQLITE_MISUSE, message: "closed") }
        var error: UnsafeMutablePointer<CChar>?
        let status = sqlite3_exec(handle, sql, nil, nil, &error)
        if status != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(error)
            throw Failure(code: status, message: message)
        }
    }

    /// Run `body` inside one transaction; any throw rolls everything back.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    var lastInsertID: Int64 { handle.map { sqlite3_last_insert_rowid($0) } ?? 0 }

    /// Prepare, bind `values` in order, and call `row` for every result row.
    func query(_ sql: String, _ values: [Value] = [], row: ((Row) throws -> Void)? = nil) throws {
        guard let handle else { throw Failure(code: SQLITE_MISUSE, message: "closed") }
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK, let statement else {
            throw Failure(code: prepared, message: String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .text(let s): sqlite3_bind_text(statement, index, s, -1, Self.transient)
            case .int(let i): sqlite3_bind_int64(statement, index, i)
            case .real(let d): sqlite3_bind_double(statement, index, d)
            case .null: sqlite3_bind_null(statement, index)
            }
        }
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return }
            guard status == SQLITE_ROW else {
                throw Failure(code: status, message: String(cString: sqlite3_errmsg(handle)))
            }
            try row?(Row(statement: statement))
        }
    }

    enum Value {
        case text(String), int(Int64), real(Double), null
    }

    struct Row {
        let statement: OpaquePointer
        func text(_ column: Int32) -> String {
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }
        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
        func real(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
        func isNull(_ column: Int32) -> Bool { sqlite3_column_type(statement, column) == SQLITE_NULL }
    }
}
