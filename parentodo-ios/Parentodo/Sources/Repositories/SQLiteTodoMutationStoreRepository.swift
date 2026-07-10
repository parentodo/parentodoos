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

    static let schemaVersion = 2
    var db: OpaquePointer?
    let lock = NSLock()
    let databaseURL: URL

    init(applicationSupportDirectory: URL? = nil) throws {
        let base = applicationSupportDirectory ??
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("Parentodo", isDirectory: true)
        try prepareDirectory(directory)
        let url = directory.appendingPathComponent("todo-mutations.sqlite")
        databaseURL = url
        let handle = try openDatabase(url)
        db = handle
        do {
            try configureDatabase(url: url)
            try migrate()
            try configureSidecars(url)
        } catch {
            sqlite3_close(handle)
            db = nil
            throw error
        }
    }

    private func prepareDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        let attributes: [FileAttributeKey: Any] = [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]
        try FileManager.default.setAttributes(
            attributes,
            ofItemAtPath: directory.path
        )
    }

    private func openDatabase(_ url: URL) throws -> OpaquePointer {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK,
              let handle else {
            let code = sqlite3_errcode(handle)
            sqlite3_close(handle)
            throw StoreError.open(code)
        }
        return handle
    }

    private func configureDatabase(url: URL) throws {
        let attributes: [FileAttributeKey: Any] = [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]
        try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA synchronous=FULL;")
    }

    private func configureSidecars(_ url: URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        let attributes: [FileAttributeKey: Any] = [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]
        for suffix in ["-wal", "-shm", "-journal"] {
            let sidecar = URL(fileURLWithPath: url.path + suffix)
            guard FileManager.default.fileExists(atPath: sidecar.path) else { continue }
            try? sidecar.setResourceValues(values)
            try? FileManager.default.setAttributes(
                attributes,
                ofItemAtPath: sidecar.path
            )
        }
    }

    deinit {
        if let db {
            sqlite3_close(db)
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
                result = ?,
                next_retry_at = CASE WHEN ? = 'queued' THEN ? ELSE next_retry_at END
            WHERE id = ? AND state IN ('queued', 'inFlight');
            """
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlite(errorMessage)
        }
        defer { sqlite3_finalize(statement) }
        bind(state.rawValue, statement, 1)
        bind(state.rawValue, statement, 2)
        bindOptional(error, statement: statement, index: 3)
        bindOptionalResult(result, statement: statement, index: 4)
        bind(state.rawValue, statement, 5)
        bindRetryDate(state, statement: statement, index: 6)
        bind(id, statement, 7)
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

    func nextReady(familyId: String, now: Date) throws -> TodoMutationOperation? {
        try withLock {
            guard let db else { throw StoreError.sqlite("closed") }
            var statement: OpaquePointer?
            let sql = """
                SELECT id, family_id, todo_id, sequence, kind, payload,
                       expected_updated_at, created_at, state, attempt_count,
                       result, last_error
                FROM mutation_log m
                WHERE family_id = ? AND state = 'queued'
                  AND (next_retry_at = 0 OR next_retry_at <= ?)
                  AND NOT EXISTS (
                    SELECT 1 FROM mutation_log p
                    WHERE p.family_id=m.family_id AND p.todo_id=m.todo_id
                      AND p.sequence < m.sequence
                      AND p.state IN ('queued','inFlight')
                  )
                ORDER BY sequence, created_at LIMIT 1;
                """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                throw StoreError.sqlite(errorMessage)
            }
            defer { sqlite3_finalize(statement) }
            bind(familyId, statement, 1)
            sqlite3_bind_double(statement, 2, now.timeIntervalSince1970)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return try decode(statement)
        }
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
    func appendAtomically(
        familyId: String,
        todoId: String,
        payload: TodoMutationPayload,
        expectedUpdatedAt: Date
    ) throws -> TodoMutationOperation {
        try execute("BEGIN IMMEDIATE;")
        do {
            guard let db else { throw StoreError.sqlite("closed") }
            var statement: OpaquePointer?
            let query = "SELECT COALESCE(MAX(sequence), 0) + 1 "
                + "FROM mutation_log WHERE family_id=? AND todo_id=?;"
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else {
                throw StoreError.sqlite(errorMessage)
            }
            defer { sqlite3_finalize(statement) }
            bind(familyId, statement, 1)
            bind(todoId, statement, 2)
            guard sqlite3_step(statement) == SQLITE_ROW else {
                throw StoreError.sqlite(errorMessage)
            }
            let sequence = sqlite3_column_int64(statement, 0)
            let operation = TodoMutationOperation(
                familyId: familyId,
                todoId: todoId,
                sequence: sequence,
                payload: payload,
                expectedUpdatedAt: expectedUpdatedAt
            )
            try appendOperation(operation)
            try execute("COMMIT;")
            return operation
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }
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
private extension SQLiteTodoMutationStoreRepository {
    func appendOperation(_ operation: TodoMutationOperation) throws {
        guard let db,
              let payload = try? dateEncoder.encode(operation.payload) else {
            throw StoreError.encoding
        }
        var statement: OpaquePointer?
        let sql = """
            INSERT INTO mutation_log (
              id, family_id, todo_id, sequence, kind, payload,
              expected_updated_at, created_at, state, attempt_count,
              result, last_error, operation_id, next_retry_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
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
        sqlite3_bind_double(
            statement, 7, operation.expectedUpdatedAt.timeIntervalSince1970
        )
        sqlite3_bind_double(
            statement, 8, operation.createdAt.timeIntervalSince1970
        )
        bind(operation.state.rawValue, statement, 9)
        sqlite3_bind_int(statement, 10, Int32(operation.attemptCount))
        sqlite3_bind_null(statement, 11)
        sqlite3_bind_null(statement, 12)
        bind(operation.id, statement, 13)
        sqlite3_bind_double(statement, 14, 0)
        sqlite3_bind_double(
            statement, 15, operation.createdAt.timeIntervalSince1970
        )
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw StoreError.sqlite(errorMessage)
        }
    }

    func fetchHead(familyId: String, todoId: String) throws -> TodoMutationOperation? {
        guard let db else { throw StoreError.sqlite("closed") }
        var statement: OpaquePointer?
        let sql = """
            SELECT id, family_id, todo_id, sequence, kind, payload,
                   expected_updated_at, created_at, state, attempt_count,
                   result, last_error
            FROM mutation_log
            WHERE family_id=? AND todo_id=?
            ORDER BY sequence LIMIT 1;
            """
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlite(errorMessage)
        }
        defer { sqlite3_finalize(statement) }
        bind(familyId, statement, 1)
        bind(todoId, statement, 2)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return try decode(statement)
    }
}
private extension SQLiteTodoMutationStoreRepository {
    func bindOptional(_ value: String?, statement: OpaquePointer?, index: Int32) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }
        bind(value, statement, index)
    }

    func bindOptionalResult(
        _ result: TodoMutationResult?,
        statement: OpaquePointer?,
        index: Int32
    ) {
        guard let result, let data = try? dateEncoder.encode(result) else {
            sqlite3_bind_null(statement, index)
            return
        }
        bind(data, statement, index)
    }

    func bindRetryDate(
        _ state: TodoMutationState,
        statement: OpaquePointer?,
        index: Int32
    ) {
        let date = state == .queued
            ? Date().addingTimeInterval(2).timeIntervalSince1970
            : 0
        sqlite3_bind_double(statement, index, date)
    }
}
