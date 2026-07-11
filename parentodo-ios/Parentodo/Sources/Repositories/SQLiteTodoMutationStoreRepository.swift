// swiftlint:disable file_length
import Foundation
import SQLite3

final class SQLiteTodoMutationStoreRepository: @unchecked Sendable {
    enum StoreError: Error {
        case open(Int32)
        case sqlite(String)
        case invalidRow
        case encoding
        case noRowChanged
    }

    private typealias FileAttributes = [FileAttributeKey: Any]
    var db: OpaquePointer?
    let lock = NSLock()
    let databaseURL: URL

    init(applicationSupportDirectory: URL? = nil) throws {
        let base = applicationSupportDirectory ??
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("Parentodo", isDirectory: true)
        databaseURL = directory.appendingPathComponent("todo-mutations.sqlite")
        try prepareDirectory(directory)
        let handle = try openDatabase(databaseURL)
        db = handle
        do {
            try configureDatabase(url: databaseURL)
            try migrate()
            try recoverInFlightRows(now: Date())
            try configureSidecars(databaseURL)
        } catch {
            sqlite3_close(handle)
            db = nil
            throw error
        }
    }

    private func prepareDirectory(_ directoryURL: URL) throws {
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
        var directory = directoryURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        let attributes: FileAttributes = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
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

    private func configureDatabase(url databaseURL: URL) throws {
        let attributes: [FileAttributeKey: Any] = [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]
        try FileManager.default.setAttributes(attributes, ofItemAtPath: databaseURL.path)
        var url = databaseURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA synchronous=FULL;")
    }

    private func configureSidecars(_ url: URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        let attributes: FileAttributes = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        for suffix in ["-wal", "-shm", "-journal"] {
            var sidecar = URL(fileURLWithPath: url.path + suffix)
            guard FileManager.default.fileExists(atPath: sidecar.path) else { continue }
            try sidecar.setResourceValues(values)
            try FileManager.default.setAttributes(attributes, ofItemAtPath: sidecar.path)
        }
    }

    deinit { if let db { sqlite3_close(db) } }
}



// MARK: - State transitions

private enum ReadyDependencyResolution {
    case ready(TodoMutationOperation)
    case blocked
    case retry
}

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
        try bindOptionalResult(result, statement: statement, index: 4)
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

    private func recoverInFlightRows(now: Date) throws {
        try withLock {
            try execute("BEGIN IMMEDIATE;")
            do {
                try execute(
                    "UPDATE mutation_log SET state='queued',next_retry_at=?," +
                    "last_error_code='recovered_inFlight',last_error='recovered_inFlight'," +
                    "updated_at=? WHERE state='inFlight' AND updated_at<?;",
                    binds: [
                        now.addingTimeInterval(3).timeIntervalSince1970,
                        now.timeIntervalSince1970,
                        now.addingTimeInterval(-30).timeIntervalSince1970
                    ]
                )
                try execute("COMMIT;")
            } catch {
                try? execute("ROLLBACK;")
                throw error
            }
        }
    }
    func markInFlight(id: String) throws { try withLock { try transition(id, state: .inFlight) } }

    func nextReady(familyId: String, now: Date) throws -> TodoMutationOperation? {
        try withLock { try nextReadyUnlocked(familyId: familyId, now: now) }
    }
    /// Claims and marks the family-global FIFO head in one SQLite transaction.
    func claimNextReady(familyId: String, now: Date) throws -> TodoMutationOperation? {
        try withLock {
            try execute("BEGIN IMMEDIATE;")
            do {
                guard let operation = try nextReadyUnlocked(familyId: familyId, now: now) else {
                    try execute("COMMIT;")
                    return nil
                }
                try execute(
                    "UPDATE mutation_log SET state='inFlight'," +
                    "attempt_count=attempt_count+1,updated_at=? " +
                    "WHERE id=? AND state='queued';",
                    binds: [now.timeIntervalSince1970, operation.id]
                )
                guard let db, sqlite3_changes(db) == 1 else {
                    throw StoreError.noRowChanged
                }
                try execute("COMMIT;")
                var claimed = operation
                claimed.state = .inFlight
                claimed.attemptCount += 1
                return claimed
            } catch {
                try? execute("ROLLBACK;")
                throw error
            }
        }
    }

    func claim(
        id: String,
        familyId: String,
        now: Date
    ) throws -> TodoMutationOperation? {
        try withLock {
            try execute("BEGIN IMMEDIATE;")
            do {
                guard let operation = try nextReadyUnlocked(familyId: familyId, now: now),
                      operation.id == id else {
                    try execute("COMMIT;")
                    return nil
                }
                try execute(
                    "UPDATE mutation_log SET state='inFlight'," +
                    "attempt_count=attempt_count+1,updated_at=? " +
                    "WHERE id=? AND state='queued';",
                    binds: [now.timeIntervalSince1970, operation.id]
                )
                guard let db, sqlite3_changes(db) == 1 else {
                    throw StoreError.noRowChanged
                }
                try execute("COMMIT;")
                var claimed = operation
                claimed.state = .inFlight
                claimed.attemptCount += 1
                return claimed
            } catch {
                try? execute("ROLLBACK;")
                throw error
            }
        }
    }

    func pendingSummary(familyId: String) throws -> TodoMutationPendingSummary {
        try withLock {
            let escaped = familyId.replacingOccurrences(of: "'", with: "''")
            let count = try scalarInt(
                "SELECT COUNT(*) FROM mutation_log WHERE family_id='\(escaped)' " +
                "AND state IN ('queued','inFlight');"
            )
            let earliest = try scalarInt(
                "SELECT COALESCE(MIN(sequence),0) FROM mutation_log " +
                "WHERE family_id='\(escaped)' AND state IN ('queued','inFlight');"
            )
            return TodoMutationPendingSummary(count: count, earliestSequence: earliest == 0 ? nil : Int64(earliest))
        }
    }
    private func nextFamilySequence(familyId: String) throws -> Int64 {
        let escaped = familyId.replacingOccurrences(of: "'", with: "''")
        let sql = "SELECT COALESCE(MAX(sequence),0)+1 FROM mutation_log " +
            "WHERE family_id='\(escaped)';"
        return Int64(try scalarInt(sql))
    }
    private func nextReadyUnlocked(familyId: String, now: Date) throws -> TodoMutationOperation? {
        guard let db else { throw StoreError.sqlite("closed") }
        while true {
            var statement: OpaquePointer?
            let sql = TodoMutationOperation.selectSQL(
                "FROM mutation_log m WHERE family_id=? AND state='queued' " +
                "AND (next_retry_at=0 OR next_retry_at<=?) AND NOT EXISTS " +
                "(SELECT 1 FROM mutation_log p WHERE p.family_id=m.family_id " +
                "AND p.sequence<m.sequence AND p.state IN ('queued','inFlight')) " +
                "ORDER BY sequence,created_at LIMIT 1;"
            )
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                throw StoreError.sqlite("prepare")
            }
            bind(familyId, statement, 1)
            sqlite3_bind_double(statement, 2, now.timeIntervalSince1970)
            guard sqlite3_step(statement) == SQLITE_ROW else {
                sqlite3_finalize(statement)
                return nil
            }
            let id = sqlite3_column_text(statement, 0).map(String.init(cString:)) ?? "unknown"
            let operation = try decodeReadyOperation(statement, id: id)
            guard let operation else { continue }

            switch try resolveDependency(for: operation, now: now) {
            case .ready(let resolved):
                return resolved
            case .blocked:
                return nil
            case .retry:
                continue
            }
        }
    }

    private func decodeReadyOperation(
        _ statement: OpaquePointer?,
        id: String
    ) throws -> TodoMutationOperation? {
        do {
            let operation = try decode(statement)
            sqlite3_finalize(statement)
            return operation
        } catch StoreError.invalidRow {
            sqlite3_finalize(statement)
            try quarantine(id: id, error: "corrupt_row")
            return nil
        } catch {
            sqlite3_finalize(statement)
            throw error
        }
    }

    private func resolveDependency(
        for operation: TodoMutationOperation,
        now: Date
    ) throws -> ReadyDependencyResolution {
        guard let dependency = operation.provenanceOperationId else {
            return .ready(operation)
        }
        guard let source = try fetchOperation(id: dependency) else {
            try quarantine(id: operation.id, error: "missing_dependency:\(dependency)")
            return .retry
        }
        guard source.state == .acknowledged, let result = source.result else {
            return .blocked
        }
        guard operation.expectedUpdatedAt != result.updatedAt,
              case .statusTransition(let payload) = operation.payload else {
            return .ready(operation)
        }

        let rebased = TodoStatusTransitionPayload(
            from: payload.from,
            to: payload.to,
            actorMemberId: payload.actorMemberId,
            expectedUpdatedAt: result.updatedAt
        )
        let data = try dateEncoder.encode(TodoMutationPayload.statusTransition(rebased))
        try execute(
            "UPDATE mutation_log SET expected_updated_at=?,payload=?,updated_at=? WHERE id=?;",
            binds: [
                result.updatedAt.timeIntervalSince1970,
                data,
                now.timeIntervalSince1970,
                operation.id
            ]
        )
        guard let refreshed = try fetchOperation(id: operation.id) else {
            throw StoreError.noRowChanged
        }
        return .ready(refreshed)
    }

    private func quarantine(id: String, error: String) throws {
        guard let db else { throw StoreError.sqlite("closed") }
        try execute("SAVEPOINT quarantine;")
        do {
            try execute(
                "UPDATE mutation_log SET state='deadLetter',last_error=?," +
                "last_error_code='corrupt_row',updated_at=? WHERE id=? " +
                "AND state IN ('queued','inFlight');",
                binds: [error, Date().timeIntervalSince1970, id]
            )
            try execute(
                "INSERT OR REPLACE INTO mutation_dead_letters(id,family_id,todo_id,error,moved_at) " +
                "SELECT id,family_id,todo_id,last_error,? FROM mutation_log WHERE id=?;",
                binds: [Date().timeIntervalSince1970, id]
            )
            try execute("RELEASE quarantine;")
        } catch {
            try? execute("ROLLBACK TO quarantine;")
            try? execute("RELEASE quarantine;")
            throw error
        }
    }
    /// A queued completion is removed from the server intent; an in-flight completion
    /// keeps a dependent undo until its acknowledged revision is available.
    func supersedeQueuedDoneAndAppendUndo(id: String, compensationPayload: TodoMutationPayload,
                                          expectedUpdatedAt: Date) throws -> TodoMutationOperation {
        try withLock {
            try execute("BEGIN IMMEDIATE;")
            do {
                guard var source = try fetchOperation(id: id) else { throw StoreError.noRowChanged }
                if source.state == .queued {
                    try transition(id, state: .superseded, error: "undo")
                    source.state = .superseded
                    try execute("COMMIT;")
                    return source
                }
                let sequence = try nextFamilySequence(familyId: source.familyId)
                let compensation = TodoMutationOperation(
                    familyId: source.familyId, todoId: source.todoId, sequence: sequence,
                    payload: compensationPayload, expectedUpdatedAt: expectedUpdatedAt,
                    provenanceOperationId: source.id
                )
                try appendOperation(compensation)
                try execute("COMMIT;")
                return compensation
            } catch {
                try? execute("ROLLBACK;")
                throw error
            }
        }
    }
    func acknowledge(id: String, result: TodoMutationResult) throws {
        try withLock {
            try execute("BEGIN IMMEDIATE;")
            do {
                try transition(id, state: .acknowledged, result: result)
                try rebaseDependentUndo(sourceId: id, revision: result.updatedAt)
                try execute("COMMIT;")
            } catch {
                try? execute("ROLLBACK;")
                throw error
            }
        }
    }

    private func rebaseDependentUndo(sourceId: String, revision: Date) throws {
        guard let dependent = try fetchDependentOperation(sourceId: sourceId) else { return }
        guard case .statusTransition(let payload) = dependent.payload else { return }
        guard dependent.expectedUpdatedAt != revision || payload.expectedUpdatedAt != revision else { return }
        let rebased = TodoStatusTransitionPayload(
            from: payload.from,
            to: payload.to,
            actorMemberId: payload.actorMemberId,
            expectedUpdatedAt: revision
        )
        let data = try dateEncoder.encode(TodoMutationPayload.statusTransition(rebased))
        try execute(
            "UPDATE mutation_log SET expected_updated_at=?,payload=? WHERE id=?;",
            binds: [revision.timeIntervalSince1970, data, dependent.id]
        )
    }

    func retry(id: String, error: String) throws {
        try withLock { try transition(id, state: .queued, error: error) }
    }
    func retry(id: String, code: String, retryAt: Date) throws {
        try withLock {
            try execute(
                "UPDATE mutation_log SET state='queued',last_error=?,last_error_code=?," +
                "next_retry_at=?,updated_at=? WHERE id=? AND state IN ('queued','inFlight');",
                binds: [
                    code, code, retryAt.timeIntervalSince1970,
                    Date().timeIntervalSince1970, id
                ]
            )
            guard let db, sqlite3_changes(db) == 1 else {
                throw StoreError.noRowChanged
            }
        }
    }

    func supersede(id: String, reason: String) throws { try withLock { try transition(id, state: .superseded, error: reason) } }
}

// MARK: - TodoMutationStore conformance

extension SQLiteTodoMutationStoreRepository: TodoMutationStore {
    func appendAtomically(
        familyId: String,
        todoId: String,
        payload: TodoMutationPayload,
        expectedUpdatedAt: Date
    ) throws -> TodoMutationOperation {
        try withLock {
            try execute("BEGIN IMMEDIATE;")
            do {
                guard let db else { throw StoreError.sqlite("closed") }
                var statement: OpaquePointer?
                let query = "SELECT COALESCE(MAX(sequence), 0) + 1 "
                    + "FROM mutation_log WHERE family_id=?;"
                guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else {
                    throw StoreError.sqlite(errorMessage)
                }
                defer { sqlite3_finalize(statement) }
                bind(familyId, statement, 1)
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
    }
    func append(_ operation: TodoMutationOperation) throws {
        try withLock { try appendOperation(operation) }
    }

    func nextHead(familyId: String, todoId: String) throws -> TodoMutationOperation? {
        try withLock { try fetchHead(familyId: familyId, todoId: todoId) }
    }
    func operation(id: String) throws -> TodoMutationOperation? {
        try withLock { try fetchOperation(id: id) }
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
            try execute("BEGIN IMMEDIATE;")
            do {
                try execute(
                    "DELETE FROM mutation_log WHERE family_id = ? AND state != 'deadLetter';",
                    binds: [familyId]
                )
                try execute("COMMIT;")
            } catch {
                try? execute("ROLLBACK;")
                throw error
            }
        }
    }
    func latestUnresolvedStatus(
        familyId: String,
        todoId: String
    ) throws -> TodoMutationOperation? {
        try withLock {
            guard let db else { throw StoreError.sqlite("closed") }
            var statement: OpaquePointer?
            let sql = TodoMutationOperation.selectSQL(
                "FROM mutation_log WHERE family_id=? AND todo_id=? " +
                "AND kind='statusTransition' AND state IN ('queued','inFlight') " +
                "ORDER BY sequence DESC LIMIT 1;"
            )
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

    private func scalarInt(_ sql: String) throws -> Int {
        guard let db else { throw StoreError.sqlite("closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlite(errorMessage)
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw StoreError.sqlite(errorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }
}
private extension SQLiteTodoMutationStoreRepository {
    func fetchDependentOperation(sourceId: String) throws -> TodoMutationOperation? {
        guard let db else { throw StoreError.sqlite("closed") }
        var statement: OpaquePointer?
        let sql = TodoMutationOperation.selectSQL(
            "FROM mutation_log WHERE provenance_operation_id=? AND state IN ('queued','inFlight') " +
            "ORDER BY sequence LIMIT 1;"
        )
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlite("prepare")
        }
        defer { sqlite3_finalize(statement) }
        bind(sourceId, statement, 1)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return try decode(statement)
    }
    func fetchOperation(id: String) throws -> TodoMutationOperation? {
        guard let db else { throw StoreError.sqlite("closed") }
        var statement: OpaquePointer?
        let sql = TodoMutationOperation.selectSQL("FROM mutation_log WHERE id=?;")
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw StoreError.sqlite("prepare") }
        defer { sqlite3_finalize(statement) }
        bind(id, statement, 1)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return try decode(statement)
    }
    func appendOperation(_ operation: TodoMutationOperation) throws {
        guard operation.isValidForPersistence else {
            let message: String
            if operation.familyId.isEmpty || operation.todoId.isEmpty {
                message = "invalid identity"
            } else {
                switch operation.payload {
                case .statusTransition: message = "invalid status transition payload"
                case .scheduleShift: message = "invalid shift affected/revision keys"
                }
            }
            throw StoreError.sqlite(message)
        }
        guard let db,
              let payload = try? dateEncoder.encode(operation.payload) else {
            throw StoreError.encoding
        }
        var statement: OpaquePointer?
        let sql = """
            INSERT INTO mutation_log (
              id, family_id, todo_id, sequence, kind, payload,
              expected_updated_at, created_at, state, attempt_count,
              result, last_error, operation_id, next_retry_at, last_error_code,
              updated_at, provenance_operation_id
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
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
        bindOptional(operation.lastError, statement: statement, index: 12)
        bind(operation.id, statement, 13)
        sqlite3_bind_double(statement, 14, operation.nextRetryAt.timeIntervalSince1970)
        bindOptional(operation.lastErrorCode, statement: statement, index: 15)
        sqlite3_bind_double(
            statement, 16, operation.createdAt.timeIntervalSince1970
        )
        bindOptional(operation.provenanceOperationId, statement: statement, index: 17)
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
                   result, last_error, operation_id, next_retry_at, last_error_code,
                   updated_at, provenance_operation_id
            FROM mutation_log
            WHERE family_id=? AND todo_id=? AND state IN ('queued','inFlight')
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
    ) throws {
        guard let result else {
            sqlite3_bind_null(statement, index)
            return
        }
        let data = try dateEncoder.encode(result)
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
