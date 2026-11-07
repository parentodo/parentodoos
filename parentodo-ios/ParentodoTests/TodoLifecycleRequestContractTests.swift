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

@Suite("Todo lifecycle callable request contract", .serialized)
struct TodoLifecycleRequestContractTests {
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
    @Test("custom todo selection omits window fields from the callable payload")
    @MainActor
    func customTodoSelectionOmitsWindowContract() async throws {
        let requestBox = LockedRequestBox()
        let responseData = Data(#"{"result":{"updatedAt":"2026-07-10T00:00:00Z","acknowledgedAt":"2026-07-10T00:00:01Z","createdTodos":[{"id":"custom-2","title":"Custom","window_start":"2026-07-21","window_end":"2026-07-31","precision":"monthPortion","status":"pending","sort_order":1}]}}"#.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, responseData)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let client = TodoLifecycleAPIClientRepository(session: URLSession(configuration: configuration), bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID)
        let request = TodoCustomTodoRequest(
            title: "Custom",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-07-21",
            windowEnd: "2026-07-31",
            precision: .monthPortion,
            dueAt: nil,
            actorMemberId: "member-1",
            selection: TodoDateSelection(kind: .month, year: 2026, month: 7, portion: .late),
            today: "2026-07-10",
            firstWeekday: 6
        )
        _ = try await client.createCustomTodos(familyId: "family-1", request: request)
        let body = try #require(requestBox.requests.first?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let data = try #require(body["data"] as? [String: Any])
        let selection = try #require(data["selection"] as? [String: Any])
        #expect(selection["kind"] as? String == "month")
        #expect(selection["portion"] as? String == "late")
        #expect(data["today"] as? String == "2026-07-10")
        #expect(data["firstWeekday"] as? Int == 6)
        #expect(data["windowStart"] == nil)
        #expect(data["windowEnd"] == nil)
        #expect(data["precision"] == nil)

        let dayRequest = TodoCustomTodoRequest(
            title: "Custom Day",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-07-17",
            windowEnd: "2026-07-17",
            precision: .day,
            dueAt: nil,
            actorMemberId: "member-1",
            selection: TodoDateSelection(kind: .month, year: 2026, month: 7, portion: .date, day: 17),
            today: "2026-07-10",
            firstWeekday: 6
        )
        _ = try await client.createCustomTodos(familyId: "family-1", request: dayRequest)
        let dayBody = try #require(requestBox.requests.last?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let dayData = try #require(dayBody["data"] as? [String: Any])
        let daySelection = try #require(dayData["selection"] as? [String: Any])
        #expect(daySelection["kind"] as? String == "month")
        #expect(daySelection["year"] as? Int == 2026)
        #expect(daySelection["month"] as? Int == 7)
        #expect(daySelection["portion"] as? String == "date")
        #expect(daySelection["day"] as? Int == 17)
    }

    @Test("a queued selection replays as the saved window once the day has moved")
    @MainActor
    func staleSelectionReplaysAsSavedWindow() async throws {
        let client = TodoLifecycleAPIClientRepository(
            session: URLSession(configuration: .ephemeral),
            bearerTokenProvider: { "token" },
            baseURL: baseURL,
            databaseID: databaseID
        )
        let payload = TodoCustomTodoCreatePayload(
            title: "Custom",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-07-10",
            windowEnd: "2026-07-10",
            precision: .day,
            dueAt: nil,
            actorMemberId: "member-1",
            selection: TodoDateSelection(kind: .today),
            today: "2026-07-10",
            firstWeekday: 1
        )
        let sameDay = client.replayStableCustomTodoPayload(payload, now: try #require(day(2026, 7, 10)))
        #expect(sameDay.selection != nil)
        #expect(sameDay.today == "2026-07-10")

        let staleDay = client.replayStableCustomTodoPayload(payload, now: try #require(day(2026, 7, 13)))
        #expect(staleDay.selection == nil)
        #expect(staleDay.today == nil)
        #expect(staleDay.firstWeekday == nil)
        #expect(staleDay.windowStart == "2026-07-10")
        #expect(staleDay.windowEnd == "2026-07-10")
    }

    @Test("a stale month selection keeps the selection and refreshes its anchor")
    @MainActor
    func staleMonthSelectionRefreshesToday() async throws {
        let client = TodoLifecycleAPIClientRepository(
            session: URLSession(configuration: .ephemeral),
            bearerTokenProvider: { "token" },
            baseURL: baseURL,
            databaseID: databaseID
        )
        let payload = TodoCustomTodoCreatePayload(
            title: "Custom",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-07-11",
            windowEnd: "2026-07-20",
            precision: .monthPortion,
            dueAt: nil,
            actorMemberId: "member-1",
            selection: TodoDateSelection(kind: .month, year: 2026, month: 7, portion: .mid),
            today: "2026-07-10",
            firstWeekday: 1
        )
        let staleDay = client.replayStableCustomTodoPayload(payload, now: try #require(day(2026, 7, 13)))
        #expect(staleDay.selection?.kind == .month)
        #expect(staleDay.selection?.portion == .mid)
        #expect(staleDay.today == "2026-07-13")
        #expect(staleDay.windowStart == "2026-07-11")
    }

    private func day(_ year: Int, _ month: Int, _ dayOfMonth: Int) -> Date? {
        Calendar(identifier: .gregorian).date(
            from: DateComponents(year: year, month: month, day: dayOfMonth, hour: 12)
        )
    }
}
