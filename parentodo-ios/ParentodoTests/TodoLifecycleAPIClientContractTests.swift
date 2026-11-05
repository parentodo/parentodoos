import Foundation
import Testing
import FirebaseFirestore
@testable import Parentodo

private final class RecordingURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let client else { return }
        guard let handler = Self.handler else {
            let error = NSError(
                domain: "RecordingURLProtocol",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "No test fixture handler installed"]
            )
            client.urlProtocol(self, didFailWithError: error)
            return
        }
        var observedRequest = request
        if observedRequest.httpBody == nil, let stream = observedRequest.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var body = Data()
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                body.append(contentsOf: buffer.prefix(count))
            }
            observedRequest.httpBody = body
        }
        let (response, data) = handler(observedRequest)
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: data)
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class LockedRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [URLRequest] = []

    func append(_ request: URLRequest) {
        lock.lock()
        value.append(request)
        lock.unlock()
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

@Suite("Todo lifecycle callable transport contract", .serialized)
struct TodoLifecycleAPIClientContractTests {
    private let baseURL = URL(string: "https://example.test/functions")!
    private let databaseID = "parentodo-test"

    @MainActor
    private func makeClient(responseStatus: Int = 200, responseBody: [String: Any] = ["result": [:]]) throws -> (TodoLifecycleAPIClientRepository, URLSession) {
        let fixtureData = try JSONSerialization.data(withJSONObject: responseBody)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let session = URLSession(configuration: configuration)
        RecordingURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: responseStatus,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, fixtureData)
        }
        let client = TodoLifecycleAPIClientRepository(
            session: session,
            bearerTokenProvider: { "test-bearer-token" },
            baseURL: baseURL,
            databaseID: databaseID
        )
        return (client, session)
    }

    private func fractionalISO(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    @Test("transition sends canonical callable request envelope")
    @MainActor
    func transitionRequestContract() async throws {
        let requestBox = LockedRequestBox()
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"result":{"updatedAt":"2026-07-10T00:00:00.123Z","acknowledgedAt":"2026-07-10T00:00:01.456Z","activityId":"activity-1"}}"#.utf8))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let client = TodoLifecycleAPIClientRepository(session: session, bearerTokenProvider: { "test-bearer-token" }, baseURL: baseURL, databaseID: databaseID)
        let expected = Date(timeIntervalSince1970: 1_752_000_000)
        let result = try await client.transitionTodoStatus(
            familyId: "family-ignored-by-callable",
            todoId: "todo-1",
            targetStatus: .done,
            expectedUpdatedAt: expected,
            occurredOn: "2026-07-09"
        )
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        #expect(result.updatedAt == fractionalFormatter.date(from: "2026-07-10T00:00:00.123Z"))
        #expect(result.acknowledgedAt == fractionalFormatter.date(from: "2026-07-10T00:00:01.456Z"))
        let captured = try #require(requestBox.requests.first)
        #expect(captured.url?.absoluteString == "https://example.test/functions/transitionTodoStatus")
        #expect(captured.httpMethod == "POST")
        #expect(captured.value(forHTTPHeaderField: "Authorization") == "Bearer test-bearer-token")
        let body = try #require(captured.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let data = try #require(body["data"] as? [String: Any])
        #expect(data["databaseId"] as? String == databaseID)
        #expect(data["familyId"] == nil)
        #expect(data["todoId"] as? String == "todo-1")
        #expect(data["targetStatus"] as? String == "done")
        #expect(data["expectedUpdatedAt"] as? String == fractionalISO(expected))
        #expect(data["occurred_on"] as? String == "2026-07-09")
        _ = try await client.transitionTodoStatus(
            familyId: "family-ignored-by-callable",
            todoId: "todo-1",
            targetStatus: .pending,
            expectedUpdatedAt: expected,
            occurredOn: nil
        )
        let nullRequest = try #require(requestBox.requests.last)
        let nullBody = try #require(nullRequest.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let nullData = try #require(nullBody["data"] as? [String: Any])
        #expect(nullData["occurred_on"] is NSNull)
    }

    @Test("chain shift preserves canonical field names and ISO dates")
    @MainActor
    func representativePayloadContracts() async throws {
        let requestBox = LockedRequestBox()
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"result":{"updatedAt":"2026-07-10T00:00:00Z","acknowledgedAt":"2026-07-10T00:00:01Z","updatedTodos":[{"id":"todo-1","guide_id":null,"source_guide_item_id":null,"subscription_id":null,"title":"First todo","subject_kind":null,"subject_member_id":null,"anchor_ref":null,"anchor_offset":null,"schedule_rule":null,"shift_intent":null,"guide_version":null,"sort_order":1,"window_start":"2026-07-10","window_end":"2026-07-10","precision":"day","due_at":null,"memo":null,"status":"pending","updated_at":"2026-07-10T00:00:00Z","updated_by":"member-1","completed_by":null,"completed_at":null,"task_type":null,"created_at":"2026-07-01T00:00:00Z","archived_at":null,"archived_by":null,"deleted_at":null,"pending_purge_at":null,"previous_status":null},{"id":"todo-2","guide_id":null,"source_guide_item_id":null,"subscription_id":null,"title":"Second todo","subject_kind":null,"subject_member_id":null,"anchor_ref":null,"anchor_offset":null,"schedule_rule":null,"shift_intent":null,"guide_version":null,"sort_order":2,"window_start":"2026-07-11","window_end":"2026-07-11","precision":"day","due_at":null,"memo":null,"status":"pending","updated_at":"2026-07-10T00:00:00Z","updated_by":"member-1","completed_by":null,"completed_at":null,"task_type":null,"created_at":"2026-07-01T00:00:00Z","archived_at":null,"archived_by":null,"deleted_at":null,"pending_purge_at":null,"previous_status":null}]}}"#.utf8))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let client = TodoLifecycleAPIClientRepository(session: session, bearerTokenProvider: { "test-bearer-token" }, baseURL: baseURL, databaseID: databaseID)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try await client.shiftChain(familyId: "family-1", targetTodoId: "todo-1", affectedTodoIds: ["todo-1", "todo-2"], offset: DateComponents(year: 3, month: 2, day: 1), expectedUpdatedAtByTodoId: ["todo-1": date, "todo-2": date])
        let requests = requestBox.requests
        #expect(requests.count == 1)
        let shift = try #require(requests.first?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let shiftData = try #require(shift["data"] as? [String: Any])
        #expect(shiftData["databaseId"] as? String == databaseID)
        #expect(shiftData["familyId"] == nil)
        #expect(shiftData["targetTodoId"] as? String == "todo-1")
        #expect(shiftData["affectedTodoIds"] == nil)
        let intent = try #require(shiftData["chainIntent"] as? [String: Any])
        #expect(intent["kind"] as? String == "relativeOffset")
        #expect(intent["offset"] as? [String: Int] == ["day": 1, "month": 2, "year": 3, "week_of_year": 0])
        let expectedDates = try #require(shiftData["expectedUpdatedAtByTodoId"] as? [String: String])
        #expect(expectedDates["todo-1"] == "2023-11-14T22:13:20.000Z")
        #expect(Set(expectedDates.keys) == Set(["todo-1", "todo-2"]))
    }

    @Test("archive, restore, and hard delete use canonical envelopes")
    @MainActor
    func archiveRestoreHardDeleteRequestContracts() async throws {
        let requestBox = LockedRequestBox()
        let responseData = Data(#"{"result":{"updatedAt":"2026-07-10T00:00:00Z","acknowledgedAt":"2026-07-10T00:00:01Z","activityId":"activity-1"}}"#.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, responseData)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let client = TodoLifecycleAPIClientRepository(session: session, bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID)
        let expected = Date(timeIntervalSince1970: 1_752_000_000)
        _ = try await client.archiveTodo(familyId: "ignored", todoId: "todo-archive", expectedUpdatedAt: expected)
        _ = try await client.restoreTodo(familyId: "ignored", todoId: "todo-restore", expectedUpdatedAt: expected)
        _ = try await client.hardDeleteExpiredTodo(familyId: "ignored", todoId: "todo-delete", expectedUpdatedAt: expected)
        #expect(requestBox.requests.map { $0.url?.lastPathComponent } == ["archiveTodo", "restoreTodo", "hardDeleteExpiredTodo"])
        for (request, todoId) in zip(requestBox.requests, ["todo-archive", "todo-restore", "todo-delete"]) {
            let envelope = try #require(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
            let data = try #require(envelope["data"] as? [String: Any])
            #expect(data["databaseId"] as? String == databaseID)
            #expect(data["todoId"] as? String == todoId)
            #expect(data["expectedUpdatedAt"] as? String == fractionalISO(expected))
            #expect(data["familyId"] == nil)
        }
    }
    @Test("resubscribe, unsubscribe, and upgrade preserve ISO preconditions")
    @MainActor
    func guideLifecyclePayloadContracts() async throws {
        let requestBox = LockedRequestBox()
        let responseData = Data(#"{"result":{"updatedAt":"2026-07-10T00:00:00Z","acknowledgedAt":"2026-07-10T00:00:01Z"}}"#.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, responseData)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let client = TodoLifecycleAPIClientRepository(session: URLSession(configuration: configuration), bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID)
        let expected = Date(timeIntervalSince1970: 1_752_000_000)
        try await client.unsubscribeGuide(guideId: "guide-1", subjectMemberId: "member-1", expectedSubscriptionUpdatedAt: nil)
        try await client.upgradeGuide(guideId: "guide-1", subjectMemberId: "member-1", toVersion: 7, expectedSubscriptionUpdatedAt: expected)
        #expect(requestBox.requests.map { $0.url?.lastPathComponent } == ["unsubscribeGuide", "upgradeGuide"])
        let bodies = try requestBox.requests.map { try #require($0.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["data"] as? [String: Any]) }
        #expect(bodies[0]["expectedSubscriptionUpdatedAt"] is NSNull)
        #expect(bodies[1]["toVersion"] as? Int == 7)
        #expect(bodies.allSatisfy { $0["guideId"] as? String == "guide-1" && $0["subjectMemberId"] as? String == "member-1" && $0["databaseId"] as? String == databaseID })
    }

    @Test("apply routes status and schedule-shift payloads")
    @MainActor
    func applyRoutesMutationPayloads() async throws {
        let requestBox = LockedRequestBox()
        let statusData = Data(#"{"result":{"updatedAt":"2026-07-10T00:00:00Z","acknowledgedAt":"2026-07-10T00:00:01Z"}}"#.utf8)
        let shiftData = Data(#"{"result":{"updatedAt":"2026-07-10T00:00:00Z","acknowledgedAt":"2026-07-10T00:00:01Z","updatedTodos":[{"id":"todo-1","title":"Shifted","window_start":"2026-07-10","window_end":"2026-07-11","precision":"day","status":"pending","sort_order":1}]}}"#.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            let data = request.url?.lastPathComponent == "transitionTodoStatus" ? statusData : shiftData
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let client = TodoLifecycleAPIClientRepository(session: URLSession(configuration: configuration), bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID)
        let expected = Date(timeIntervalSince1970: 1_752_000_000)
        let status = TodoMutationOperation(familyId: "family-1", todoId: "todo-1", sequence: 1, payload: .statusTransition(.init(from: .pending, to: .done, actorMemberId: "member-1", expectedUpdatedAt: expected)), expectedUpdatedAt: expected)
        let shift = TodoMutationOperation(familyId: "family-1", todoId: "todo-1", sequence: 2, payload: .scheduleShift(.init(offset: DateComponents(day: 1), affectedTodoIds: ["todo-1"], actorMemberId: "member-1", expectedUpdatedAtByTodoId: ["todo-1": expected])), expectedUpdatedAt: expected)
        _ = try await client.apply(status)
        let result = try await client.apply(shift)
        #expect(result.activityId == nil)
        #expect(requestBox.requests.map { $0.url?.lastPathComponent } == ["transitionTodoStatus", "commitChainShift"])
        let envelope = try #require(requestBox.requests[1].httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let data = try #require(envelope["data"] as? [String: Any])
        #expect(data["targetTodoId"] as? String == "todo-1")
        #expect(data["expectedUpdatedAtByTodoId"] as? [String: String] == ["todo-1": fractionalISO(expected)])
        #expect((data["chainIntent"] as? [String: Any])?["kind"] as? String == "relativeOffset")
    }
    @Test("durable revisions and real callable payloads share Admin SDK millisecond rounding", arguments: [
        (0.123, "2026-07-01T00:00:00.123Z"),
        (0.123499, "2026-07-01T00:00:00.123Z"),
        (0.123501, "2026-07-01T00:00:00.124Z"),
        (0.999499, "2026-07-01T00:00:00.999Z"),
        (0.999501, "2026-07-01T00:00:01.000Z")
    ])
    @MainActor
    func fractionalRevisionABI(input: (Double, String)) async throws {
        let requestBox = LockedRequestBox()
        let shiftData = Data(#"{"result":{"updatedAt":"2026-07-01T00:00:01Z","acknowledgedAt":"2026-07-01T00:00:02Z","updatedTodos":[{"id":"todo-1","title":"Shifted","window_start":"2026-07-01","window_end":"2026-07-02","precision":"day","status":"pending","sort_order":1}]}}"#.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, shiftData)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = TodoLifecycleAPIClientRepository(
            session: session, bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID
        )
        let revision = Date(timeIntervalSince1970: 1_782_864_000 + input.0)
        let operation = TodoMutationOperation(
            familyId: "family", actorUID: "user", payload: .scheduleShift(TodoScheduleShiftPayload(
                targetTodoId: "todo-1", offset: DateComponents(day: 1), affectedTodoIds: ["todo-1"],
                actorMemberId: "parent", expectedUpdatedAtByTodoId: ["todo-1": revision]
            ))
        )
        let durable = TodoMutationOperationPayloadEncoder.data(from: operation.payload)
        let revisions = try #require(durable["expected_updated_at_by_todo_id"] as? [String: Timestamp])
        let timestamp = try #require(revisions["todo-1"])
        #expect(timestamp == Timestamp(date: revision))
        #expect(timestamp.nanoseconds != 0)
        _ = try await client.apply(operation)
        let request = try #require(requestBox.requests.first)
        let envelope = try #require(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let data = try #require(envelope["data"] as? [String: Any])
        let wire = try #require((data["expectedUpdatedAtByTodoId"] as? [String: String])?["todo-1"])
        #expect(wire == input.1)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let wireDate = try #require(formatter.date(from: wire))
        let adminMilliseconds = timestamp.seconds * 1_000 + (Int64(timestamp.nanoseconds) + 500_000) / 1_000_000
        #expect(Int64((wireDate.timeIntervalSince1970 * 1_000).rounded()) == adminMilliseconds)
    }

    @Test("Firestore-origin revisions preserve Admin SDK OCC identity through decode, durable replay and transport",
          arguments: [Int64(1_700_000_000), 0, -1],
          [Int32(499_999), 500_000, 500_001, 123_499_999, 123_500_000, 123_500_001, 999_499_999, 999_500_000, 999_500_001])
    @MainActor
    func firestoreOriginRevisionABI(seconds: Int64, nanoseconds: Int32) async throws {
        let original = Timestamp(seconds: seconds, nanoseconds: nanoseconds)
        let todo = try #require(TodoRepository.todoFromTransactionData(id: "todo-1", data: [
            "title": "Todo", "window_start": "2026-07-01", "window_end": "2026-07-02",
            "precision": "day", "status": "pending", "updated_at": original
        ]))
        let revision = try #require(todo.updatedAt)
        let requestBox = LockedRequestBox()
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data(#"{"result":{"updatedAt":"2026-07-01T00:00:01Z","acknowledgedAt":"2026-07-01T00:00:02Z","updatedTodos":[{"id":"todo-1","title":"Todo","window_start":"2026-07-01","window_end":"2026-07-02","precision":"day","status":"pending","sort_order":1}]}}"#.utf8))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = TodoLifecycleAPIClientRepository(
            session: session, bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID
        )
        let payload = TodoMutationPayload.scheduleShift(TodoScheduleShiftPayload(
            targetTodoId: "todo-1", offset: DateComponents(day: 1), affectedTodoIds: ["todo-1"],
            actorMemberId: "parent", expectedUpdatedAtByTodoId: ["todo-1": revision]
        ))
        var durable = TodoMutationOperationPayloadEncoder.data(from: payload)
        let durableRevisions = try #require(durable["expected_updated_at_by_todo_id"] as? [String: Timestamp])
        let encoded = try #require(durableRevisions["todo-1"])
        let expectedMilliseconds = seconds * 1_000 + (Int64(nanoseconds) + 500_000) / 1_000_000
        #expect(encoded.seconds * 1_000 + (Int64(encoded.nanoseconds) + 500_000) / 1_000_000 == expectedMilliseconds)
        durable["expected_updated_at_by_todo_id"] = ["todo-1": original]
        let replayed = try #require(TodoMutationOperationPayloadDecoder.payload(
            type: .scheduleShift, data: durable, actorMemberId: "parent"
        ))
        for candidate in [payload, replayed] {
            _ = try await client.apply(TodoMutationOperation(familyId: "family", actorUID: "user", payload: candidate))
            let request = try #require(requestBox.requests.last)
            let envelope = try #require(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
            let data = try #require(envelope["data"] as? [String: Any])
            let wire = try #require((data["expectedUpdatedAtByTodoId"] as? [String: String])?["todo-1"])
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let expected = formatter.string(from: Date(timeIntervalSince1970: Double(expectedMilliseconds) / 1_000))
            #expect(wire == expected)
            if seconds == 1_700_000_000 && nanoseconds == 123_500_000 {
                #expect(wire == "2023-11-14T22:13:20.124Z")
            }
        }
    }

    @Test("custom todo validation rejects before transport and successful receipt decodes")
    @MainActor
    func customTodoValidationAndReceiptContract() async throws {
        let requestBox = LockedRequestBox()
        let responseData = Data(#"{"result":{"updatedAt":"2026-07-10T00:00:00Z","acknowledgedAt":"2026-07-10T00:00:01Z","createdTodos":[{"id":"custom-1","title":"Custom","window_start":"2026-07-10","window_end":"2026-07-11","precision":"day","status":"pending","sort_order":1}]}}"#.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, responseData)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let client = TodoLifecycleAPIClientRepository(session: URLSession(configuration: configuration), bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID)
        let invalid = TodoCustomTodoRequest(title: " ", memberIds: [], subjectKind: .family, guideId: nil, windowStart: "2026-07-11", windowEnd: "2026-07-10", precision: .day, dueAt: nil, actorMemberId: "member-1")
        do {
            _ = try await client.createCustomTodos(familyId: "family-1", request: invalid)
            Issue.record("Expected custom Todo validation failure")
        } catch {
            #expect(requestBox.requests.isEmpty)
        }
        let valid = TodoCustomTodoRequest(title: "Custom", memberIds: [], subjectKind: .family, guideId: nil, windowStart: "2026-07-10", windowEnd: "2026-07-11", precision: .day, dueAt: nil, actorMemberId: "member-1")
        let todos = try await client.createCustomTodos(familyId: "family-1", request: valid)
        #expect(todos.map(\.id) == ["custom-1"])
        let body = try #require(requestBox.requests.first?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let data = try #require(body["data"] as? [String: Any])
        #expect(data["title"] as? String == "Custom")
        #expect(data["windowStart"] as? String == "2026-07-10")
        #expect(data["windowEnd"] as? String == "2026-07-11")
        #expect(data["guideId"] is NSNull)
        #expect(data["databaseId"] as? String == databaseID)
    }
    @Test("callable errors classify stale, invalid argument, and permission denied")
    @MainActor
    func errorClassification() async throws {
        for (status, callableStatus, expected) in [(412, "FAILED_PRECONDITION", TodoLifecycleAPIError.stale), (400, "INVALID_ARGUMENT", TodoLifecycleAPIError.invalidRequest("bad argument")), (403, "PERMISSION_DENIED", TodoLifecycleAPIError.permissionDenied)] {
            let (client, _) = try makeClient(responseStatus: status, responseBody: ["error": ["status": callableStatus, "message": "bad argument"]])
            do {
                _ = try await client.transitionTodoStatus(familyId: "f", todoId: "t", targetStatus: .done, expectedUpdatedAt: Date())
                Issue.record("Expected callable error")
            } catch let error as TodoLifecycleAPIError {
                #expect(error == expected)
            } catch {
                Issue.record("Unexpected error: \(error)")
            }
        }
    }

    @Test("oversized Activity is a typed terminal error with a scope-splitting message")
    @MainActor
    func oversizedActivityClassification() async throws {
        let (client, _) = try makeClient(responseStatus: 400, responseBody: [
            "error": ["status": "FAILED_PRECONDITION", "message": "activity_size_exceeded"]
        ])
        do {
            _ = try await client.transitionTodoStatus(
                familyId: "family-1", todoId: "todo-1", targetStatus: .done, expectedUpdatedAt: Date()
            )
            Issue.record("Expected oversized Activity rejection")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .activityTooLarge)
            #expect(error.errorDescription == AppStrings.localized(
                "schedule.error.activity_too_large",
                defaultValue: "This change is too large to save its complete history. Divide the change into smaller scopes."
            ))
        }
        let genericQuota = TodoLifecycleErrorClassifier.classify(
            data: Data(#"{"error":{"status":"RESOURCE_EXHAUSTED","message":"quota"}}"#.utf8), status: 429
        )
        #expect(genericQuota == .server("quota"))
    }

    @Test("durable mutation requires server-authored receipt")
    @MainActor
    func durableMutationRequiresReceipt() async throws {
        let (client, _) = try makeClient(responseBody: ["result": ["updatedAt": "2026-07-10T00:00:00Z"]])
        do {
            _ = try await client.transitionTodoStatus(
                familyId: "family-1",
                todoId: "todo-1",
                targetStatus: .done,
                expectedUpdatedAt: Date()
            )
            Issue.record("Expected missing acknowledgement schema error")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .schema("Missing or malformed acknowledgedAt"))
        }
    }

    @Test("malformed server revision is rejected")
    @MainActor
    func malformedServerRevisionRejected() async throws {
        let (client, _) = try makeClient(responseBody: [
            "result": [
                "updatedAt": "not-a-date",
                "acknowledgedAt": "2026-07-10T00:00:01Z"
            ]
        ])
        do {
            _ = try await client.transitionTodoStatus(
                familyId: "family-1",
                todoId: "todo-1",
                targetStatus: .done,
                expectedUpdatedAt: Date()
            )
            Issue.record("Expected malformed revision schema error")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .schema("Missing or malformed updatedAt"))
        }
    }
    @Test("unsupported replayed shift components are rejected before transport")
    @MainActor
    func unsupportedShiftComponentsRejected() async throws {
        let (client, _) = try makeClient(responseBody: ["result": [:]])
        do {
            try await client.shiftChain(
                familyId: "family-1",
                targetTodoId: "todo-1",
                affectedTodoIds: ["todo-1"],
                offset: DateComponents(day: 1, hour: 2),
                expectedUpdatedAtByTodoId: ["todo-1": Date()]
            )
            Issue.record("Expected unsupported component error")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .invalidRequest("Unsupported shift components"))
        }
    }
    @Test("successful callable with malformed result is a schema error")
    @MainActor
    func malformedResponseClassification() async throws {
        let (client, _) = try makeClient(responseBody: ["result": "not-an-object"])
        do {
            _ = try await client.unsubscribeGuide(
                guideId: "g",
                subjectMemberId: "m",
                expectedSubscriptionUpdatedAt: nil
            )
            Issue.record("Expected schema error")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .schema("Malformed response"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
