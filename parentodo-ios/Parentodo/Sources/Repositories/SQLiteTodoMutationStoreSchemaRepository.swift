import Foundation
import SQLite3

// MARK: - Schema and SQLite primitives

extension SQLiteTodoMutationStoreRepository {
    func migrate() throws {
        try execute("PRAGMA foreign_keys = ON;")
        try execute("BEGIN IMMEDIATE;")
        do {
            try migrateWithinTransaction()
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func migrateWithinTransaction() throws {
        let hasLog = try tableExists("mutation_log")
        let version = try schemaVersion(hasMeta: try tableExists("mutation_meta"))
        guard version <= Self.schemaVersion else {
            throw StoreError.migration("Unsupported schema version \(version)")
        }
        if !hasLog {
            try createV2Schema()
        } else {
            let hasV2Log = try isV2Log()
            if version < Self.schemaVersion || !hasV2Log {
                try migrateLegacyLog()
            } else {
                try ensureV2Objects()
            }
        }
        try ensureMetaVersion()
        try execute("PRAGMA user_version = 2;")
    }

    private func schemaVersion(hasMeta: Bool) throws -> Int {
        guard hasMeta else { return try scalarInt("PRAGMA user_version;") }
        let query = "SELECT value FROM mutation_meta "
            + "WHERE key='schema_version' LIMIT 1;"
        guard let value = try scalarString(query), let version = Int(value) else {
            throw StoreError.migration("malformed schema metadata")
        }
        return version
    }

    private func createV2Schema() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS mutation_log (
              id TEXT PRIMARY KEY NOT NULL, family_id TEXT NOT NULL,
              todo_id TEXT NOT NULL, sequence INTEGER NOT NULL,
              kind TEXT NOT NULL, payload BLOB NOT NULL,
              expected_updated_at REAL NOT NULL, created_at REAL NOT NULL,
              state TEXT NOT NULL, attempt_count INTEGER NOT NULL DEFAULT 0,
              result BLOB, last_error TEXT, operation_id TEXT,
              next_retry_at REAL NOT NULL DEFAULT 0, server_activity_id TEXT,
              last_error_code TEXT, updated_at REAL NOT NULL DEFAULT 0,
              acked_at REAL, provenance_operation_id TEXT,
              UNIQUE(family_id, todo_id, sequence)
            );
            CREATE TABLE IF NOT EXISTS mutation_dead_letters (
              id TEXT PRIMARY KEY NOT NULL, family_id TEXT NOT NULL,
              todo_id TEXT NOT NULL, error TEXT NOT NULL, moved_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS mutation_fifo
              ON mutation_log(family_id, todo_id, sequence);
            CREATE TABLE IF NOT EXISTS mutation_meta (
              key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL
            );
            """)
    }

    private func migrateLegacyLog() throws {
        guard try tableExists("mutation_log") else {
            try createV2Schema()
            return
        }
        let required = [
            "id", "family_id", "todo_id", "sequence", "kind", "payload",
            "expected_updated_at", "created_at", "state"
        ]
        guard try required.allSatisfy({ try tableHasColumn("mutation_log", $0) }) else {
            throw StoreError.migration("legacy mutation_log is missing required columns")
        }
        if try tableExists("mutation_log_v1_backup") {
            try execute("DROP TABLE mutation_log;")
        } else {
            try execute("ALTER TABLE mutation_log RENAME TO mutation_log_v1_backup;")
        }
        try createV2Schema()
        try copyLegacyRows()
        try validateLegacyCopy()
    }

    private func copyLegacyRows() throws {
        try execute("""
            INSERT INTO mutation_log (
              id, family_id, todo_id, sequence, kind, payload,
              expected_updated_at, created_at, state, attempt_count,
              result, last_error, operation_id, next_retry_at,
              server_activity_id, last_error_code, updated_at, acked_at
            )
            SELECT id, family_id, todo_id, sequence, kind, payload,
              expected_updated_at, created_at, state, COALESCE(attempt_count, 0),
              result, last_error, id, 0, NULL, last_error, created_at, NULL
            FROM mutation_log_v1_backup;
            """)
    }

    private func validateLegacyCopy() throws {
        let source = try scalarInt("SELECT COUNT(*) FROM mutation_log_v1_backup;")
        let copied = try scalarInt("SELECT COUNT(*) FROM mutation_log;")
        let sourceBytes = try scalarInt(
            "SELECT COALESCE(SUM(length(payload)), 0) "
                + "FROM mutation_log_v1_backup;"
        )
        let copiedBytes = try scalarInt(
            "SELECT COALESCE(SUM(length(payload)), 0) FROM mutation_log;"
        )
        guard source == copied, sourceBytes == copiedBytes else {
            throw StoreError.migration("legacy mutation_log copy validation failed")
        }
    }

    private func isV2Log() throws -> Bool {
        let required = ["operation_id", "next_retry_at", "updated_at", "acked_at"]
        return try required.allSatisfy { try tableHasColumn("mutation_log", $0) }
    }

    private func ensureV2Objects() throws {
        try createV2Schema()
        let columns = [
            ("operation_id", "TEXT"),
            ("next_retry_at", "REAL NOT NULL DEFAULT 0"),
            ("server_activity_id", "TEXT"),
            ("last_error_code", "TEXT"),
            ("updated_at", "REAL NOT NULL DEFAULT 0"),
            ("acked_at", "REAL"),
            ("provenance_operation_id", "TEXT")
        ]
        for (name, definition) in columns where try !tableHasColumn("mutation_log", name) {
            try execute("ALTER TABLE mutation_log ADD COLUMN \(name) \(definition);")
        }
        try execute("UPDATE mutation_log SET operation_id=id "
            + "WHERE operation_id IS NULL;")
        try execute("UPDATE mutation_log SET updated_at=created_at "
            + "WHERE updated_at=0;")
    }

    private func ensureMetaVersion() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS mutation_meta (
              key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL
            );
            """)
        try execute("""
            INSERT INTO mutation_meta(key, value) VALUES('schema_version', '2')
            ON CONFLICT(key) DO UPDATE SET value='2';
            """)
    }

    func retainedV1BackupExists() throws -> Bool {
        try withLock { try tableExists("mutation_log_v1_backup") }
    }


    func acknowledgeV2Reconciliation() throws {
        try withLock {
            try execute("BEGIN IMMEDIATE;")
            do {
                try execute("DROP TABLE IF EXISTS mutation_log_v1_backup;")
                try execute("""
                    INSERT INTO mutation_meta(key, value)
                      VALUES('last_reconciled_at', strftime('%s', 'now'))
                    ON CONFLICT(key) DO UPDATE SET value=excluded.value;
                    """)
                try execute("COMMIT;")
            } catch {
                try? execute("ROLLBACK;")
                throw error
            }
        }
    }

    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    func execute(_ sql: String) throws {
        guard let db else { throw StoreError.sqlite("closed") }
        var message: UnsafeMutablePointer<Int8>?
        defer { if let message { sqlite3_free(message) } }
        guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
            throw StoreError.sqlite(message.map { String(cString: $0) } ?? errorMessage)
        }
    }

    func scalarInt(_ sql: String) throws -> Int {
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

    func execute(_ sql: String, binds: [Any]) throws {
        guard let db else { throw StoreError.sqlite("closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw StoreError.sqlite(errorMessage) }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in binds.enumerated() {
            let index = Int32(offset + 1)
            if let text = value as? String { bind(text, statement, index) }
            else if let number = value as? Double { sqlite3_bind_double(statement, index, number) }
            else if let data = value as? Data { bind(data, statement, index) }
            else { throw StoreError.sqlite("unsupported bind") }
        }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw StoreError.sqlite(errorMessage) }
    }
    private func scalarString(_ sql: String) throws -> String? {
        guard let db else { throw StoreError.sqlite("closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.sqlite(errorMessage)
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: value)
    }

    private func tableExists(_ name: String) throws -> Bool {
        let escaped = name.replacingOccurrences(of: "'", with: "''")
        let query = "SELECT COUNT(*) FROM sqlite_master "
            + "WHERE type='table' AND name='\(escaped)';"
        return try scalarInt(query) > 0
    }

    private func tableHasColumn(_ table: String, _ column: String) throws -> Bool {
        let query = "SELECT COUNT(*) FROM pragma_table_info('\(table)') "
            + "WHERE name='\(column)';"
        return try scalarInt(query) > 0
    }

    var errorMessage: String {
        db.map { String(cString: sqlite3_errmsg($0)) } ?? "closed"
    }

    func bind(_ value: String, _ statement: OpaquePointer?, _ index: Int32) {
        sqlite3_bind_text(
            statement, index, value, -1,
            unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        )
    }

    func bind(_ value: Data, _ statement: OpaquePointer?, _ index: Int32) {
        _ = value.withUnsafeBytes {
            sqlite3_bind_blob(
                statement, index, $0.baseAddress, Int32(value.count),
                unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            )
        }
    }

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
              let id = sqlite3_column_text(statement, 0),
              let family = sqlite3_column_text(statement, 1),
              let todo = sqlite3_column_text(statement, 2),
              let kind = sqlite3_column_text(statement, 4),
              let state = sqlite3_column_text(statement, 8),
              let blob = sqlite3_column_blob(statement, 5) else {
            throw StoreError.invalidRow
        }
        let payloadData = Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 5)))
        guard let payload = try? dateDecoder.decode(TodoMutationPayload.self, from: payloadData),
              TodoMutationKind(rawValue: String(cString: kind)) != nil,
              let mutationState = TodoMutationState(rawValue: String(cString: state)),
              payload.kind.rawValue == String(cString: kind) else {
            throw StoreError.invalidRow
        }
        let result = try decodeResult(statement)
        return TodoMutationOperation(
            id: String(cString: id),
            familyId: String(cString: family), todoId: String(cString: todo),
            sequence: sqlite3_column_int64(statement, 3), payload: payload,
            expectedUpdatedAt: date(statement, 6), createdAt: date(statement, 7),
            state: mutationState, attemptCount: Int(sqlite3_column_int(statement, 9)),
            result: result,
            lastError: sqlite3_column_text(statement, 11).map(String.init(cString:)),
            nextRetryAt: date(statement, 13),
            lastErrorCode: sqlite3_column_text(statement, 14).map(String.init(cString:)),
            provenanceOperationId: sqlite3_column_text(statement, 16).map(String.init(cString:))
        )
    }

    private func decodeResult(_ statement: OpaquePointer) throws -> TodoMutationResult? {
        guard let blob = sqlite3_column_blob(statement, 10) else { return nil }
        let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 10)))
        guard let result = try? dateDecoder.decode(TodoMutationResult.self, from: data) else {
            throw StoreError.invalidRow
        }
        return result
    }

    private func date(_ statement: OpaquePointer, _ index: Int32) -> Date {
        Date(timeIntervalSince1970: sqlite3_column_double(statement, index))
    }
}
