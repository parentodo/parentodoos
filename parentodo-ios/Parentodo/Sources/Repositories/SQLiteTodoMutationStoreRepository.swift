import Foundation
import SQLite3

final class SQLiteTodoMutationStoreRepository: @unchecked Sendable {
    enum StoreError: Error {
        case open(Int32)
        case migration(String)
        case sqlite(String)
        case invalidRow
        case encoding
        case noRowChanged
    }

    private static let schemaVersion = 2
    private var db: OpaquePointer?
    private let lock = NSLock()

    init(applicationSupportDirectory: URL? = nil) throws {
        let base = applicationSupportDirectory ??
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("Parentodo", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("todo-mutations.sqlite")
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK else {
            let code = sqlite3_errcode(handle)
            sqlite3_close(handle)
            throw StoreError.open(code)
        }
        db = handle
        do {
            let attributes: [FileAttributeKey: Any] = [
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ]
            try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var protectedURL = url
            try protectedURL.setResourceValues(values)
            try migrate()
        } catch {
            sqlite3_close(handle)
            db = nil
            throw error
        }
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }
}

// MARK: - Schema and SQLite primitives

private extension SQLiteTodoMutationStoreRepository {
    func migrate() throws {
        try execute("PRAGMA foreign_keys = ON;")
        try execute(
            "CREATE TABLE IF NOT EXISTS mutation_meta " +
            "(key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);"
        )
        let version = try scalarInt(
            "SELECT COALESCE((SELECT value FROM mutation_meta " +
            "WHERE key='schema_version'), '0');"
        )
        guard version <= Self.schemaVersion else {
            throw StoreError.migration("Unsupported schema version \(version)")
        }
        if version == 1 {
            throw StoreError.migration(
                "Schema v1 uses integer revisions and cannot be migrated " +
                "without losing conflict semantics"
            )
        }
        if version == 0 {
            try execute("""
                CREATE TABLE mutation_log (
                  id TEXT PRIMARY KEY NOT NULL,
                  family_id TEXT NOT NULL,
                  todo_id TEXT NOT NULL,
                  sequence INTEGER NOT NULL,
                  kind TEXT NOT NULL,
                  payload BLOB NOT NULL,
                  expected_updated_at REAL NOT NULL,
                  created_at REAL NOT NULL,
                  state TEXT NOT NULL,
                  attempt_count INTEGER NOT NULL DEFAULT 0,
                  result BLOB,
                  last_error TEXT,
                  UNIQUE(family_id, todo_id, sequence)
                );
                CREATE TABLE mutation_dead_letters (
                  id TEXT PRIMARY KEY NOT NULL,
                  family_id TEXT NOT NULL,
                  todo_id TEXT NOT NULL,
                  error TEXT NOT NULL,
                  moved_at REAL NOT NULL
                );
                CREATE INDEX mutation_fifo
                  ON mutation_log(family_id, todo_id, sequence);
                INSERT INTO mutation_meta(key, value) VALUES('schema_version', '2');
                """)
        }
    }

    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    func execute(_ sql: String) throws {
        guard let db else {
            throw StoreError.sqlite("closed")
        }
        var message: UnsafeMutablePointer<Int8>?
        defer {
            if let message {
                sqlite3_free(message)
            }
        }
        guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
            throw StoreError.sqlite(message.map { String(cString: $0) } ?? errorMessage)
        }
    }

    func scalarInt(_ sql: String) throws -> Int {
        guard let db else {
            throw StoreError.sqlite("closed")
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlite(errorMessage)
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw StoreError.sqlite(errorMessage)
        }
        return Int(sqlite3_column_int(statement, 0))
    }

    var errorMessage: String {
        db.map { String(cString: sqlite3_errmsg($0)) } ?? "closed"
    }

    func bind(_ value: String, _ statement: OpaquePointer?, _ index: Int32) {
        sqlite3_bind_text(
            statement,
            index,
            value,
            -1,
            unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        )
    }

    func bind(_ value: Data, _ statement: OpaquePointer?, _ index: Int32) {
        _ = value.withUnsafeBytes {
            sqlite3_bind_blob(
                statement,
                index,
                $0.baseAddress,
                Int32(value.count),
                unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            )
        }
    }
}

// MARK: - Codable payload and result support

private extension SQLiteTodoMutationStoreRepository {
    var dateEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    var dateDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    func decode(_ statement: OpaquePointer?) throws -> TodoMutationOperation {
        guard let statement,
              let family = sqlite3_column_text(statement, 1),
              let todo = sqlite3_column_text(statement, 2),
              let kind = sqlite3_column_text(statement, 4),
              let state = sqlite3_column_text(statement, 8),
              let blob = sqlite3_column_blob(statement, 5),
              let payload = try? dateDecoder.decode(
                  TodoMutationPayload.self,
                  from: Data(
                      bytes: blob,
                      count: Int(sqlite3_column_bytes(statement, 5))
                  )
              ),
              let mutationKind = TodoMutationKind(rawValue: String(cString: kind)),
              let mutationState = TodoMutationState(rawValue: String(cString: state)) else {
            throw StoreError.invalidRow
        }
        _ = mutationKind
        var result: TodoMutationResult?
        if let resultBlob = sqlite3_column_blob(statement, 10) {
            result = try? dateDecoder.decode(
                TodoMutationResult.self,
                from: Data(
                    bytes: resultBlob,
                    count: Int(sqlite3_column_bytes(statement, 10))
                )
            )
        }
        return TodoMutationOperation(
            familyId: String(cString: family),
            todoId: String(cString: todo),
            sequence: sqlite3_column_int64(statement, 3),
            payload: payload,
            expectedUpdatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 6)),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 7)),
            state: mutationState,
            attemptCount: Int(sqlite3_column_int(statement, 9)),
            result: result,
            lastError: sqlite3_column_text(statement, 11).map { String(cString: $0) }
        )
    }
}

// MARK: - Mutation log queries

private extension SQLiteTodoMutationStoreRepository {
    func appendOperation(_ operation: TodoMutationOperation) throws {
        try withLock {
            guard let db, let payload = try? dateEncoder.encode(operation.payload) else {
                throw StoreError.encoding
            }
            var statement: OpaquePointer?
            let sql = """
                INSERT INTO mutation_log(
                  id, family_id, todo_id, sequence, kind, payload,
                  expected_updated_at, created_at, state, attempt_count
                ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                throw StoreError.sqlite(errorMessage)
            }
            defer { sqlite3_finalize(statement) }
            bind(operation.id, statement, 1)
            bind(operation.familyId, statement, 2)
            bind(operation.todoId, statement, 3)
            sqlite3_bind_int64(statement, 4, operation.sequence)
            bind(operation.kind.rawValue, statement, 5)
            bind(payload, statement, 6)
            sqlite3_bind_double(statement, 7, operation.expectedUpdatedAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 8, operation.createdAt.timeIntervalSince1970)
            bind(operation.state.rawValue, statement, 9)
            sqlite3_bind_int(statement, 10, Int32(operation.attemptCount))
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw StoreError.sqlite(errorMessage)
            }
        }
    }

    func fetchHead(familyId: String, todoId: String) throws -> TodoMutationOperation? {
        try withLock {
            guard let db else {
                throw StoreError.sqlite("closed")
            }
            var statement: OpaquePointer?
            let sql = """
                SELECT id, family_id, todo_id, sequence, kind, payload,
                       expected_updated_at, created_at, state, attempt_count,
                       result, last_error
                FROM mutation_log
                WHERE family_id = ? AND todo_id = ?
                  AND state IN ('queued', 'inFlight')
                ORDER BY sequence
                LIMIT 1;
                """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                throw StoreError.sqlite(errorMessage)
            }
            defer { sqlite3_finalize(statement) }
            bind(familyId, statement, 1)
            bind(todoId, statement, 2)
            guard sqlite3_step(statement) == SQLITE_ROW else {
                return nil
            }
            return try decode(statement)
        }
    }
}

// MARK: - State transitions

extension SQLiteTodoMutationStoreRepository {
    func transition(
        _ id: String,
        state: TodoMutationState,
        error: String? = nil,
        result: TodoMutationResult? = nil
    ) throws {
        guard let db else {
            throw StoreError.sqlite("closed")
        }
        var statement: OpaquePointer?
        let sql = """
            UPDATE mutation_log
            SET state = ?,
                attempt_count = attempt_count + CASE WHEN ? = 'inFlight' THEN 1 ELSE 0 END,
                last_error = ?,
                result = ?
            WHERE id = ? AND state IN ('queued', 'inFlight');
            """
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlite(errorMessage)
        }
        defer { sqlite3_finalize(statement) }
        bind(state.rawValue, statement, 1)
        bind(state.rawValue, statement, 2)
        if let error {
            bind(error, statement, 3)
        } else {
            sqlite3_bind_null(statement, 3)
        }
        if let result, let data = try? dateEncoder.encode(result) {
            bind(data, statement, 4)
        } else {
            sqlite3_bind_null(statement, 4)
        }
        bind(id, statement, 5)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw StoreError.sqlite(errorMessage)
        }
        guard sqlite3_changes(db) == 1 else {
            throw StoreError.noRowChanged
        }
    }

    func markInFlight(id: String) throws {
        try withLock { try transition(id, state: .inFlight) }
    }

    func acknowledge(id: String, result: TodoMutationResult) throws {
        try withLock { try transition(id, state: .acknowledged, result: result) }
    }

    func retry(id: String, error: String) throws {
        try withLock { try transition(id, state: .queued, error: error) }
    }

    func supersede(id: String, reason: String) throws {
        try withLock { try transition(id, state: .superseded, error: reason) }
    }
}

// MARK: - TodoMutationStore conformance

extension SQLiteTodoMutationStoreRepository: TodoMutationStore {
    func append(_ operation: TodoMutationOperation) throws {
        try appendOperation(operation)
    }

    func nextHead(familyId: String, todoId: String) throws -> TodoMutationOperation? {
        try fetchHead(familyId: familyId, todoId: todoId)
    }

    func deadLetter(id: String, error: String) throws {
        try withLock {
            try execute("BEGIN IMMEDIATE;")
            var committed = false
            defer {
                if !committed {
                    try? execute("ROLLBACK;")
                }
            }
            try transition(id, state: .deadLetter, error: error)
            guard let db else {
                throw StoreError.sqlite("closed")
            }
            var statement: OpaquePointer?
            let sql = """
                INSERT INTO mutation_dead_letters(id, family_id, todo_id, error, moved_at)
                SELECT id, family_id, todo_id, ?, ?
                FROM mutation_log
                WHERE id = ?;
                """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                throw StoreError.sqlite(errorMessage)
            }
            defer { sqlite3_finalize(statement) }
            bind(error, statement, 1)
            sqlite3_bind_double(statement, 2, Date().timeIntervalSince1970)
            bind(id, statement, 3)
            guard sqlite3_step(statement) == SQLITE_DONE, sqlite3_changes(db) == 1 else {
                throw StoreError.noRowChanged
            }
            try execute("COMMIT;")
            committed = true
        }
    }

    func removeFamily(familyId: String) throws {
        try withLock {
            guard let db else {
                throw StoreError.sqlite("closed")
            }
            let statements = [
                "DELETE FROM mutation_dead_letters WHERE family_id = ?;",
                "DELETE FROM mutation_log WHERE family_id = ?;"
            ]
            for sql in statements {
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                    throw StoreError.sqlite(errorMessage)
                }
                bind(familyId, statement, 1)
                guard sqlite3_step(statement) == SQLITE_DONE else {
                    sqlite3_finalize(statement)
                    throw StoreError.sqlite(errorMessage)
                }
                sqlite3_finalize(statement)
            }
        }
    }
}
