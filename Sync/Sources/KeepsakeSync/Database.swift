import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

struct DatabaseError: Error, Equatable {
    let code: Int32

    /// The file itself is broken, as opposed to a full disk or a locked phone.
    var isCorrupt: Bool { [SQLITE_CORRUPT, SQLITE_NOTADB].contains(code & 0xff) }
}

enum Value: Equatable {
    case null, integer(Int64), real(Double), text(String), blob(Data)

    static func date(_ date: Date?) -> Value { date.map { .real($0.timeIntervalSince1970) } ?? .null }
    static func id(_ id: UUID?) -> Value { id.map { .text($0.uuidString.lowercased()) } ?? .null }
}

struct Row {
    let values: [Value]

    func integer(_ index: Int) -> Int64? { if case .integer(let value) = values[index] { value } else { nil } }
    func text(_ index: Int) -> String? { if case .text(let value) = values[index] { value } else { nil } }
    func blob(_ index: Int) -> Data? { if case .blob(let value) = values[index] { value } else { nil } }
    func id(_ index: Int) -> UUID? { text(index).flatMap(UUID.init(uuidString:)) }
    func date(_ index: Int) -> Date? {
        switch values[index] {
        case .real(let value): Date(timeIntervalSince1970: value)
        case .integer(let value): Date(timeIntervalSince1970: Double(value))
        default: nil
        }
    }
}

/// A thin wrapper over SQLite. Only ever used from inside `Outbox`, which is an actor.
final class Database {
    private var handle: OpaquePointer?

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(path, &handle, flags, nil)
        guard code == SQLITE_OK else {
            sqlite3_close_v2(handle)
            handle = nil
            throw DatabaseError(code: code)
        }
        sqlite3_extended_result_codes(handle, 1)
        sqlite3_busy_timeout(handle, 5_000)
    }

    deinit { sqlite3_close_v2(handle) }

    @discardableResult
    func run(_ sql: String, _ values: [Value] = []) throws -> [Row] {
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(handle, sql, -1, &statement, nil))
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() { try bind(value, at: Int32(index + 1), in: statement) }
        var rows: [Row] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return rows }
            guard code == SQLITE_ROW else { throw DatabaseError(code: code) }
            rows.append(Row(values: (0..<sqlite3_column_count(statement)).map { read($0, from: statement) }))
        }
    }

    /// Everything inside happens, or none of it.
    func transaction<Result>(_ body: () throws -> Result) throws -> Result {
        try run("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try run("COMMIT")
            return result
        } catch {
            _ = try? run("ROLLBACK")
            throw error
        }
    }

    private func check(_ code: Int32) throws {
        guard code == SQLITE_OK else { throw DatabaseError(code: code) }
    }

    private func bind(_ value: Value, at index: Int32, in statement: OpaquePointer?) throws {
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        switch value {
        case .null: try check(sqlite3_bind_null(statement, index))
        case .integer(let number): try check(sqlite3_bind_int64(statement, index, number))
        case .real(let number): try check(sqlite3_bind_double(statement, index, number))
        case .text(let text): try check(sqlite3_bind_text(statement, index, text, -1, copy))
        case .blob(let data):
            try check(data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), copy) })
        }
    }

    private func read(_ index: Int32, from statement: OpaquePointer?) -> Value {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_INTEGER: return .integer(sqlite3_column_int64(statement, index))
        case SQLITE_FLOAT: return .real(sqlite3_column_double(statement, index))
        case SQLITE_TEXT: return .text(String(cString: sqlite3_column_text(statement, index)))
        case SQLITE_BLOB:
            let count = Int(sqlite3_column_bytes(statement, index))
            guard count > 0, let bytes = sqlite3_column_blob(statement, index) else { return .blob(Data()) }
            return .blob(Data(bytes: bytes, count: count))
        default: return .null
        }
    }
}
