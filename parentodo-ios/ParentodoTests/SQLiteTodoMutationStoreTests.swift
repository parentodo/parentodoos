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
    @Test("concurrent atomic appends serialize sequence allocation")
    func concurrentAtomicAppends() throws {
        let root = try directory()
        let queue = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let count = 24
        let idsLock = NSLock()
        var operations: [TodoMutationOperation] = []
        var failures: [Error] = []
        DispatchQueue.concurrentPerform(iterations: count) { _ in
            do {
                let payload = TodoStatusTransitionPayload(
                    from: .pending,
                    to: .done,
                    actorMemberId: "member",
                    expectedUpdatedAt: Date()
                )
                let operation = try queue.appendAtomically(
                    familyId: "family",
                    todoId: "todo",
                    payload: .statusTransition(payload),
                    expectedUpdatedAt: payload.expectedUpdatedAt
                )
                idsLock.lock()
                operations.append(operation)
                idsLock.unlock()
            } catch {
                idsLock.lock()
                failures.append(error)
                idsLock.unlock()
            }
        }
        #expect(failures.isEmpty)
        #expect(operations.count == count)
        #expect(Set(operations.map(\.id)).count == count)
        #expect(operations.map(\.sequence).sorted() == Array(1...Int64(count)))
    }

    @Test("cleanup then reappend keeps operation identity unique")
    func cleanupThenReappendIdentity() throws {
        let root = try directory()
        let queue = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let source = operation()
        let first = try queue.appendAtomically(
            familyId: "family",
            todoId: "todo",
            payload: source.payload,
            expectedUpdatedAt: source.expectedUpdatedAt
        )
        try queue.removeFamily(familyId: "family")
        let source2 = operation()
        let second = try queue.appendAtomically(
            familyId: "family",
            todoId: "todo",
            payload: source2.payload,
            expectedUpdatedAt: source2.expectedUpdatedAt
        )
        #expect(first.sequence == 1)
        #expect(second.sequence == 1)
        #expect(first.id != second.id)
    }

    @Test("ready dequeue does not require a known Todo")
    func readyQueue() throws {
        let root = try directory()
        let queue = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        try queue.append(operation("family", "unloaded-todo"))
        #expect(try queue.nextReady(familyId: "family", now: Date())?.todoId == "unloaded-todo")
    }
    @Test("operational SQLite errors are rethrown")
    func operationalSQLiteErrorsRethrow() throws {
        let root = try directory()
        let queue = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        if let db = queue.db {
            sqlite3_close(db)
            queue.db = nil
        }

        #expect(throws: SQLiteTodoMutationStoreRepository.StoreError.self) {
            try queue.nextReady(familyId: "family", now: Date())
        }
    }
    @Test("malformed head is dead-lettered with evidence and later FIFO work progresses")
    func malformedHeadIsQuarantinedWithoutBlockingFollowingRow() throws {
        let root = try directory()
        let queue = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let corrupt = operation("family", "corrupt")
        let valid = operation("family", "valid")
        try queue.append(corrupt)
        try queue.append(valid)

        try rawExecute(
            at: queue.databaseURL,
            sql: "UPDATE mutation_log SET payload = X'00' WHERE id = '\(corrupt.id)';"
        )

        let ready = try queue.nextReady(familyId: "family", now: Date())
        #expect(ready?.id == valid.id)
        #expect(try rawScalar(
            at: queue.databaseURL,
            sql: "SELECT state FROM mutation_log WHERE id = '\(corrupt.id)';"
        ) == "deadLetter")
        #expect(try rawScalar(
            at: queue.databaseURL,
            sql: "SELECT error FROM mutation_dead_letters WHERE id = '\(corrupt.id)';"
        ) == "corrupt_row")
        #expect(try queue.nextReady(familyId: "family", now: Date())?.id == valid.id)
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
        let retained = try #require(try queue.operation(id: op.id))
        #expect(retained.state == .deadLetter)
        #expect(retained.lastError == "conflict")
    }
    @Test("claim is atomic and family-global FIFO blocks later siblings")
    func atomicClaimAndFamilyOrdering() throws {
        let root = try directory()
        let queue = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let firstSource = operation("family", "a")
        let secondSource = operation("family", "b")
        let first = try queue.appendAtomically(familyId: "family", todoId: "a", payload: firstSource.payload, expectedUpdatedAt: firstSource.expectedUpdatedAt)
        _ = try queue.appendAtomically(familyId: "family", todoId: "b", payload: secondSource.payload, expectedUpdatedAt: secondSource.expectedUpdatedAt)
        let claimed = try queue.claimNextReady(familyId: "family", now: Date())
        #expect(claimed?.id == first.id)
        #expect(claimed?.state == .inFlight)
        #expect(try queue.claimNextReady(familyId: "family", now: Date()) == nil)
        let summary = try queue.pendingSummary(familyId: "family")
        #expect(summary.count == 2)
        #expect(summary.earliestSequence == 1)
    }

    @Test("claiming a non-head id leaves the family FIFO head queued")
    func mismatchedClaimDoesNotMutateHead() throws {
        let root = try directory()
        let queue = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let firstRevision = Date(timeIntervalSince1970: 1)
        let secondRevision = Date(timeIntervalSince1970: 2)
        let first = try queue.appendAtomically(
            familyId: "family",
            todoId: "first",
            payload: .statusTransition(
                TodoStatusTransitionPayload(
                    from: .pending,
                    to: .done,
                    actorMemberId: "parent",
                    expectedUpdatedAt: firstRevision
                )
            ),
            expectedUpdatedAt: firstRevision
        )
        let second = try queue.appendAtomically(
            familyId: "family",
            todoId: "second",
            payload: .statusTransition(
                TodoStatusTransitionPayload(
                    from: .pending,
                    to: .done,
                    actorMemberId: "parent",
                    expectedUpdatedAt: secondRevision
                )
            ),
            expectedUpdatedAt: secondRevision
        )

        #expect(try queue.claim(id: second.id, familyId: "family", now: Date()) == nil)
        #expect(try queue.nextReady(familyId: "family", now: Date())?.id == first.id)
        #expect(try queue.operation(id: first.id)?.state == .queued)
    }

    @Test("schedule shift persistence rejects blank actor and target revision mismatch")
    func scheduleShiftPersistenceValidation() {
        let targetRevision = Date(timeIntervalSince1970: 10)
        let otherRevision = Date(timeIntervalSince1970: 11)
        let blankActor = TodoMutationOperation(
            familyId: "family",
            todoId: "todo",
            sequence: 1,
            payload: .scheduleShift(
                TodoScheduleShiftPayload(
                    offset: DateComponents(day: 1),
                    affectedTodoIds: ["todo"],
                    actorMemberId: "",
                    expectedUpdatedAtByTodoId: ["todo": targetRevision]
                )
            ),
            expectedUpdatedAt: targetRevision
        )
        let mismatchedRevision = TodoMutationOperation(
            familyId: "family",
            todoId: "todo",
            sequence: 2,
            payload: .scheduleShift(
                TodoScheduleShiftPayload(
                    offset: DateComponents(day: 1),
                    affectedTodoIds: ["todo"],
                    actorMemberId: "parent",
                    expectedUpdatedAtByTodoId: ["todo": otherRevision]
                )
            ),
            expectedUpdatedAt: targetRevision
        )

        #expect(blankActor.isValidForPersistence == false)
        #expect(mismatchedRevision.isValidForPersistence == false)
    }
    @Test("queued undo supersedes source without server compensation")
    func queuedUndoCompensation() throws {
        let root = try directory()
        let queue: any TodoMutationStore = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let source = operation()
        try queue.append(source)
        let superseded = try queue.supersedeQueuedDoneAndAppendUndo(
            id: source.id, compensationPayload: source.payload, expectedUpdatedAt: source.expectedUpdatedAt
        )
        #expect(superseded.id == source.id)
        #expect(superseded.state == .superseded)
        #expect(try queue.nextHead(familyId: source.familyId, todoId: source.todoId) == nil)
    }

    @Test("inFlight undo preserves source and FIFO blocks compensation")
    func inFlightUndoCompensation() throws {
        let root = try directory()
        let queue: any TodoMutationStore = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let source = operation()
        try queue.append(source)
        _ = try queue.claimNextReady(familyId: source.familyId, now: Date())
        let compensation = try queue.supersedeQueuedDoneAndAppendUndo(
            id: source.id, compensationPayload: source.payload, expectedUpdatedAt: source.expectedUpdatedAt
        )
        #expect(compensation.sequence == 2)
        #expect(try queue.claimNextReady(familyId: source.familyId, now: Date()) == nil)
        let acknowledgedAt = Date(timeIntervalSince1970: 1_700_000_001)
        let serverRevision = Date(timeIntervalSince1970: 1_700_000_002)
        try queue.acknowledge(
            id: source.id,
            result: TodoMutationResult(
                updatedAt: serverRevision, activityId: "activity",
                acknowledgedAt: acknowledgedAt
            )
        )
        let ready = try #require(try queue.nextReady(
            familyId: source.familyId, now: Date()
        ))
        #expect(ready.expectedUpdatedAt == serverRevision)
        if case .statusTransition(let payload) = ready.payload {
            #expect(payload.expectedUpdatedAt == serverRevision)
        } else {
            Issue.record("expected status transition undo")
        }
    }

    @Test("protocol exposes typed retry and pending summary")
    func protocolSummaryAndRetry() throws {
        let root = try directory()
        let queue: any TodoMutationStore = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let source = operation()
        try queue.append(source)
        let retryAt = Date().addingTimeInterval(5)
        try queue.retry(id: source.id, code: "network", retryAt: retryAt)
        let summary = try queue.pendingSummary(familyId: source.familyId)
        #expect(summary.count == 1)
        #expect(summary.earliestSequence == source.sequence)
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
        #expect(try migrated.retainedV1BackupExists())
        let reopened = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        #expect(try reopened.retainedV1BackupExists())
        try reopened.acknowledgeV2Reconciliation()
        #expect(!(try reopened.retainedV1BackupExists()))
    }

    @Test("queue directory, database, and sidecars are excluded from backup and protected")
    func storagePolicy() throws {
        let root = try directory()
        let queue = try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: root)
        let databaseURL = try queue.databaseURL
        let directoryURL = databaseURL.deletingLastPathComponent()

        let backupValues = try directoryURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(backupValues.isExcludedFromBackup == true)

        let expectedProtection = FileProtectionType.completeUntilFirstUserAuthentication
        try assertProtection(
            at: directoryURL,
            expected: expectedProtection
        )
        try assertProtection(
            at: databaseURL,
            expected: expectedProtection
        )

        for suffix in ["-wal", "-shm", "-journal"] {
            let sidecarURL = URL(fileURLWithPath: databaseURL.path + suffix)
            guard FileManager.default.fileExists(atPath: sidecarURL.path) else { continue }
            try assertProtection(at: sidecarURL, expected: expectedProtection)
        }
    }

    private func assertProtection(
        at url: URL,
        expected: FileProtectionType
    ) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
#if targetEnvironment(simulator)
        if let protection = attributes[.protectionKey] as? FileProtectionType {
            #expect(protection == expected)
        }
#else
        #expect(attributes[.protectionKey] as? FileProtectionType == expected)
#endif
    }
    private func rawExecute(at url: URL, sql: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else {
            throw SQLiteTodoMutationStoreRepository.StoreError.sqlite("raw open")
        }
        defer { sqlite3_close(handle) }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw SQLiteTodoMutationStoreRepository.StoreError.sqlite("raw execute")
        }
    }

    private func rawScalar(at url: URL, sql: String) throws -> String? {
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else {
            throw SQLiteTodoMutationStoreRepository.StoreError.sqlite("raw open")
        }
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteTodoMutationStoreRepository.StoreError.sqlite("raw prepare")
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return sqlite3_column_text(statement, 0).map(String.init(cString:))
    }
}
