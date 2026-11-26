import Foundation
import Testing
import FirebaseFirestore
import os
@testable import Parentodo

/// 2026-11-24 23:00 UTC, which is 2026-11-25 08:00 in Seoul.
let lifecycleTestClock = AppClock(
    now: { Date(timeIntervalSince1970: 1_795_561_200) },
    calendar: {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .gmt
        return calendar
    }
)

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
            databaseID: databaseID,
            clock: lifecycleTestClock
        )
        return (client, session)
    }

    private func fractionalISO(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    @Test("status transition no longer reaches the callable transport")
    @MainActor
    func transitionRequestContract() async throws {
        let requestBox = LockedRequestBox()
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data())
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let client = TodoLifecycleAPIClientRepository(
            session: session,
            bearerTokenProvider: { "test-bearer-token" },
            baseURL: baseURL,
            databaseID: databaseID,
            clock: lifecycleTestClock
        )
        let expected = Date(timeIntervalSince1970: 1_752_000_000)
        let operation = TodoMutationOperation(
            familyId: "family-1",
            todoId: "todo-1",
            payload: .statusTransition(.init(
                from: .pending,
                to: .done,
                actorMemberId: "parent-1",
                expectedUpdatedAt: expected,
                occurredOn: "2026-07-09"
            )),
            expectedUpdatedAt: expected
        )
        do {
            _ = try await client.apply(operation)
            Issue.record("Expected the status transition callable path to be retired")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .invalidRequest("Lifecycle mutation uses the Firestore transaction drain."))
        }
        #expect(requestBox.requests.isEmpty)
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
        let client = TodoLifecycleAPIClientRepository(session: session, bearerTokenProvider: { "test-bearer-token" }, baseURL: baseURL, databaseID: databaseID, clock: lifecycleTestClock)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try await client.shiftChain(familyId: "family-1", targetTodoId: "todo-1", affectedTodoIds: ["todo-1", "todo-2"], offset: DateComponents(year: 3, month: 2, day: 1), expectedUpdatedAtByTodoId: ["todo-1": date, "todo-2": date])
        let requests = requestBox.requests
        #expect(requests.count == 1)
        // The unit-test host leaves the emulator switch off, so the lifecycle call keeps URLRequest's 60 s default;
        // EndpointContractTests proves the 300 s emulator side of Endpoint.request(for:), which this request is built by.
        #expect(!UserRepository.useEmulators)
        #expect(requests.first?.timeoutInterval == 60)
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
        #expect(shiftData["time_zone"] as? String == "Asia/Seoul", "a shift sends the device time zone, so the server derives today when it evaluates")
        #expect(shiftData["today"] == nil, "a shift sends no civil day that a late send could make stale")
    }
    @Test("hard delete keeps the callable envelope")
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
        let client = TodoLifecycleAPIClientRepository(session: session, bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID, clock: lifecycleTestClock)
        let expected = Date(timeIntervalSince1970: 1_752_000_000)
        _ = try await client.hardDeleteExpiredTodo(familyId: "ignored", todoId: "todo-delete", expectedUpdatedAt: expected)
        #expect(requestBox.requests.map { $0.url?.lastPathComponent } == ["hardDeleteExpiredTodo"])
        for (request, todoId) in zip(requestBox.requests, ["todo-delete"]) {
            let envelope = try #require(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
            let data = try #require(envelope["data"] as? [String: Any])
            #expect(data["databaseId"] as? String == databaseID)
            #expect(data["todoId"] as? String == todoId)
            #expect(data["expectedUpdatedAt"] as? String == fractionalISO(expected))
            #expect(data["familyId"] == nil)
        }
    }
    @Test("resubscribe, unsubscribe, and upgrade preserve ISO preconditions, and upgrade carries the device civil today")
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
        let client = TodoLifecycleAPIClientRepository(session: URLSession(configuration: configuration), bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID, clock: lifecycleTestClock)
        let expected = Date(timeIntervalSince1970: 1_752_000_000)
        try await client.unsubscribeGuide(guideId: "guide-1", subjectMemberId: "member-1", expectedSubscriptionUpdatedAt: nil)
        try await client.upgradeGuide(guideId: "guide-1", subjectMemberId: "member-1", toVersion: 7, expectedSubscriptionUpdatedAt: expected)
        #expect(requestBox.requests.map { $0.url?.lastPathComponent } == ["unsubscribeGuide", "upgradeGuide"])
        let bodies = try requestBox.requests.map { try #require($0.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["data"] as? [String: Any]) }
        #expect(bodies[0]["expectedSubscriptionUpdatedAt"] is NSNull)
        #expect(bodies[1]["toVersion"] as? Int == 7)
        #expect(bodies[1]["today"] as? String == "2026-11-25", "upgrade sends the device civil today, not the UTC date")
        #expect(bodies[0]["today"] == nil)
        #expect(bodies.allSatisfy { $0["guideId"] as? String == "guide-1" && $0["subjectMemberId"] as? String == "member-1" && $0["databaseId"] as? String == databaseID })
    }
    @Test("apply routes schedule-shift payloads and rejects retired lifecycle payloads")
    @MainActor
    func applyRoutesMutationPayloads() async throws {
        let requestBox = LockedRequestBox()
        let shiftData = Data(#"{"result":{"updatedAt":"2026-07-10T00:00:00Z","acknowledgedAt":"2026-07-10T00:00:01Z","updatedTodos":[{"id":"todo-1","title":"Shifted","window_start":"2026-07-10","window_end":"2026-07-11","precision":"day","status":"pending","sort_order":1}]}}"#.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, shiftData)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let client = TodoLifecycleAPIClientRepository(session: URLSession(configuration: configuration), bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID, clock: lifecycleTestClock)
        let expected = Date(timeIntervalSince1970: 1_752_000_000)
        let status = TodoMutationOperation(familyId: "family-1", todoId: "todo-1", payload: .statusTransition(.init(from: .pending, to: .done, actorMemberId: "member-1", expectedUpdatedAt: expected)), expectedUpdatedAt: expected)
        let shift = TodoMutationOperation(familyId: "family-1", todoId: "todo-1", payload: .scheduleShift(.init(offset: DateComponents(day: 1), affectedTodoIds: ["todo-1"], actorMemberId: "member-1", expectedUpdatedAtByTodoId: ["todo-1": expected])), expectedUpdatedAt: expected)
        do {
            _ = try await client.apply(status)
            Issue.record("Expected the status transition callable path to be retired")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .invalidRequest("Lifecycle mutation uses the Firestore transaction drain."))
        }
        let result = try await client.apply(shift)
        #expect(result.activityId == nil)
        #expect(requestBox.requests.map { $0.url?.lastPathComponent } == ["commitChainShift"])
        let envelope = try #require(requestBox.requests[0].httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let data = try #require(envelope["data"] as? [String: Any])
        #expect(data["targetTodoId"] as? String == "todo-1")
        #expect(data["expectedUpdatedAtByTodoId"] as? [String: String] == ["todo-1": fractionalISO(expected)])
        #expect((data["chainIntent"] as? [String: Any])?["kind"] as? String == "relativeOffset")
        #expect(data["time_zone"] as? String == "Asia/Seoul", "a queued shift sends the device time zone")
        #expect(data["today"] == nil, "a queued shift sends no civil day")
    }
    @Test("a queued shift sends the device time zone of each send and no civil day, and the queued payload keeps neither (SR-006)")
    @MainActor
    func queuedShiftSendsSendTimeZone() async throws {
        let requestBox = LockedRequestBox()
        let shiftData = Data(#"{"result":{"updatedAt":"2026-07-10T00:00:00Z","acknowledgedAt":"2026-07-10T00:00:01Z","updatedTodos":[{"id":"todo-1","title":"Shifted","window_start":"2026-07-10","window_end":"2026-07-11","precision":"day","status":"pending","sort_order":1}]}}"#.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, shiftData)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let zone = OSAllocatedUnfairLock(initialState: "Asia/Seoul")
        let clock = AppClock(now: lifecycleTestClock.now, calendar: {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone.withLock { $0 }) ?? .gmt
            return calendar
        })
        let client = TodoLifecycleAPIClientRepository(session: URLSession(configuration: configuration), bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID, clock: clock)
        let expected = Date(timeIntervalSince1970: 1_752_000_000)
        let shift = TodoMutationOperation(familyId: "family-1", todoId: "todo-1", payload: .scheduleShift(.init(offset: DateComponents(day: 1), affectedTodoIds: ["todo-1"], actorMemberId: "member-1", expectedUpdatedAtByTodoId: ["todo-1": expected], mode: .soloPinned)), expectedUpdatedAt: expected)
        let queued = TodoMutationOperationPayloadEncoder.data(from: shift.payload)
        #expect(queued["time_zone"] == nil && queued["today"] == nil, "the zone is read at each send, so the queued payload keeps no zone and no day")
        _ = try await client.apply(shift)
        zone.withLock { $0 = "America/Los_Angeles" }
        _ = try await client.apply(shift)
        let bodies = try requestBox.requests.map { try #require($0.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["data"] as? [String: Any]) }
        #expect(bodies.map { $0["mode"] as? String } == ["soloPinned", "soloPinned"])
        #expect(bodies.map { $0["time_zone"] as? String } == ["Asia/Seoul", "America/Los_Angeles"], "a drain after the device changed zone sends the new zone")
        #expect(bodies.allSatisfy { $0["today"] == nil }, "no send carries a civil day")
    }
    @Test("an upgradeGuide refused with invalid_client_today is a terminal invalid request")
    @MainActor
    func invalidClientTodayIsTerminal() async throws {
        let (client, _) = try makeClient(responseStatus: 400, responseBody: ["error": ["status": "INVALID_ARGUMENT", "message": "invalid_client_today"]])
        do {
            try await client.upgradeGuide(guideId: "guide-1", subjectMemberId: "member-1", toVersion: 7, expectedSubscriptionUpdatedAt: nil)
            Issue.record("Expected invalid_client_today to fail the upgrade")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .invalidRequest("invalid_client_today"))
            #expect(TodoMutationTerminalMapper.map(TodoRepository.operationErrorCode(for: error)) == .reject(.invalidRequest))
        }
    }
    @Test("custom todo window resolution sends subjects and decodes the server window")
    @MainActor
    func customTodoWindowResolutionContract() async throws {
        let requestBox = LockedRequestBox()
        let responseData = Data(#"{"result":{"window_start":"2026-07-21","window_end":"2026-07-31","precision":"monthPortion","due_at":null,"expires_at":"2026-07-17T00:00:00.000Z"}}"#.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, responseData)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let client = TodoLifecycleAPIClientRepository(session: URLSession(configuration: configuration), bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID, clock: lifecycleTestClock)
        let payload = TodoCustomTodoCreatePayload(
            title: "Custom",
            memberIds: ["child-2", "child-1"],
            subjectKind: .member,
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
        let resolution = try await client.resolveCustomTodoWindow(operationId: "operation-1", payload: payload)
        #expect(resolution.windowStart == "2026-07-21")
        #expect(resolution.windowEnd == "2026-07-31")
        #expect(resolution.precision == .monthPortion)
        #expect(resolution.dueAt == nil)
        #expect(resolution.expiresAt == Date(timeIntervalSince1970: 1_784_246_400))
        let body = try #require(requestBox.requests.first?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let data = try #require(body["data"] as? [String: Any])
        let selection = try #require(data["selection"] as? [String: Any])
        #expect(selection["kind"] as? String == "month")
        #expect(selection["portion"] as? String == "late")
        #expect(data["operationId"] as? String == "operation-1")
        #expect(data["today"] as? String == "2026-07-10")
        #expect(data["firstWeekday"] as? Int == 6)
        #expect(data["dueAt"] is NSNull)
        #expect(data["windowStart"] == nil)
        #expect(data["precision"] == nil)
        let subjects = try #require(data["subjects"] as? [[String: Any]])
        #expect(subjects.map { $0["subject_member_id"] as? String } == ["child-1", "child-2"])
        #expect(subjects[0]["todo_id"] as? String == CustomTodoDocumentBuilder.todoId(
            operationId: "operation-1",
            subjectMemberId: "child-1"
        ))
    }

    @Test("family custom todo resolution omits the subjects list")
    @MainActor
    func familyCustomTodoWindowResolutionOmitsSubjects() async throws {
        let requestBox = LockedRequestBox()
        let responseData = Data(#"{"result":{"window_start":"2026-07-10","window_end":"2026-07-10","precision":"day","due_at":"2026-07-10T00:00:00.000Z","expires_at":"2026-07-17T00:00:00.000Z"}}"#.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, responseData)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let client = TodoLifecycleAPIClientRepository(session: URLSession(configuration: configuration), bearerTokenProvider: { "token" }, baseURL: baseURL, databaseID: databaseID, clock: lifecycleTestClock)
        let payload = TodoCustomTodoCreatePayload(
            title: "Custom",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-07-10",
            windowEnd: "2026-07-10",
            precision: .day,
            dueAt: Date(timeIntervalSince1970: 1_783_641_600),
            actorMemberId: "member-1",
            selection: TodoDateSelection(kind: .today),
            today: "2026-07-10",
            firstWeekday: 1
        )
        let resolution = try await client.resolveCustomTodoWindow(operationId: "operation-2", payload: payload)
        #expect(resolution.dueAt == Date(timeIntervalSince1970: 1_783_641_600))
        let body = try #require(requestBox.requests.first?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let data = try #require(body["data"] as? [String: Any])
        #expect(data["subjects"] == nil)
    }
}
