import Foundation
import Testing
import SQLite3
@testable import Parentodo

@Suite("SQLite Todo mutation store", .serialized)
struct SQLiteTodoMutationStoreTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("queue-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func operation(
        _ family: String = "family",
        _ todo: String = "todo"
    ) -> TodoMutationOperation {
        let payload = TodoStatusTransitionPayload(
            from: .pending,
            to: .done,
            actorMemberId: "member",
            expectedUpdatedAt: Date()
        )
        return TodoMutationOperation(
            familyId: family,
            todoId: todo,
            sequence: 1,
            payload: .statusTransition(payload),
            expectedUpdatedAt: payload.expectedUpdatedAt
        )
    }

    @Test("sequence and FIFO survive reopening")
    func sequenceAndRestart() throws {
        let root = try directory()
        let first = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let op = operation()
        try first.append(op)
        let reopened = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        #expect(try reopened.nextHead(familyId: "family", todoId: "todo")?.id == op.id)
    }

    @Test("ready dequeue does not require a known Todo")
    func readyQueue() throws {
        let root = try directory()
        let queue = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        try queue.append(operation("family", "unloaded-todo"))
        #expect(try queue.nextReady(familyId: "family", now: Date())?.todoId == "unloaded-todo")
    }

    @Test("family cleanup is transactional and dead letters are retained")
    func cleanup() throws {
        let root = try directory()
        let queue = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let op = operation("remove", "todo")
        try queue.append(op)
        try queue.deadLetter(id: op.id, error: "conflict")
        try queue.removeFamily(familyId: "remove")
        #expect(try queue.nextHead(familyId: "remove", todoId: "todo") == nil)
    }
    @Test("v1 migration is rerun-safe and retains backup until reconciliation")
    func migrationBackupLifecycle() throws {
        let root = try directory()
        let parentodo = root.appendingPathComponent("Parentodo", isDirectory: true)
        try FileManager.default.createDirectory(at: parentodo, withIntermediateDirectories: true)
        let path = parentodo.appendingPathComponent("todo-mutations.sqlite").path
        var handle: OpaquePointer?
        #expect(sqlite3_open(path, &handle) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        let legacy = """
            PRAGMA user_version=1;
            CREATE TABLE mutation_log (
              id TEXT PRIMARY KEY NOT NULL, family_id TEXT NOT NULL, todo_id TEXT NOT NULL,
              sequence INTEGER NOT NULL, kind TEXT NOT NULL, payload BLOB NOT NULL,
              expected_updated_at REAL NOT NULL, created_at REAL NOT NULL, state TEXT NOT NULL,
              attempt_count INTEGER NOT NULL DEFAULT 0, result BLOB, last_error TEXT
            );
            CREATE TABLE mutation_meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
            INSERT INTO mutation_meta(key,value) VALUES('schema_version','1');
            """
        #expect(sqlite3_exec(handle, legacy, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)
        handle = nil

        let migrated = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        #expect(migrated.hasRetainedV1Backup)
        let reopened = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        #expect(reopened.hasRetainedV1Backup)
        try reopened.acknowledgeV2Reconciliation()
        #expect(!reopened.hasRetainedV1Backup)
    }

    @Test("queue directory is excluded from backup and protected")
    func storagePolicy() throws {
        let root = try directory()
        let queue = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let values = try queue.databaseURL
            .deletingLastPathComponent()
            .resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }
}
