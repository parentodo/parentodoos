import Foundation
import Testing
import FirebaseFirestore
import os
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

@Suite("Todo lifecycle error contract", .serialized)
struct TodoLifecycleErrorContractTests {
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

    @Test("callable errors classify stale, invalid argument, and permission denied")
    @MainActor
    func errorClassification() async throws {
        for (status, callableStatus, expected) in [(412, "FAILED_PRECONDITION", TodoLifecycleAPIError.stale), (400, "INVALID_ARGUMENT", TodoLifecycleAPIError.invalidRequest("bad argument")), (403, "PERMISSION_DENIED", TodoLifecycleAPIError.permissionDenied)] {
            let (client, _) = try makeClient(responseStatus: status, responseBody: ["error": ["status": callableStatus, "message": "bad argument"]])
            do {
                _ = try await client.hardDeleteExpiredTodo(familyId: "f", todoId: "t", expectedUpdatedAt: Date())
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
            _ = try await client.hardDeleteExpiredTodo(
                familyId: "family-1", todoId: "todo-1", expectedUpdatedAt: Date()
            )
            Issue.record("Expected oversized Activity rejection")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .activityTooLarge)
            #expect(error.errorDescription == AppStrings.guides("schedule.error.activity_too_large",
                defaultValue: "This change is too large to save its complete history. Divide the change into smaller scopes."
            ))
        }
        let genericQuota = TodoLifecycleErrorClassifier.classify(
            data: Data(#"{"error":{"status":"RESOURCE_EXHAUSTED","message":"quota"}}"#.utf8), status: 429
        )
        #expect(genericQuota == .server("quota"))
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
    @Test("a shift whose send waits past local midnight carries the zone, and the server's past refusal reads as not moved (SR-006, SR-083)")
    @MainActor
    func shiftSentAfterMidnightCarriesZone() async throws {
        let requestBox = LockedRequestBox()
        let refusal = Data(#"{"error":{"status":"FAILED_PRECONDITION","message":"window_end_before_today"}}"#.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!, refusal)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        // 2026-11-24 23:59 in Seoul. The token wait stands in for a suspended app and ends at 00:01 on 2026-11-25.
        let instant = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_795_532_340))
        let client = TodoLifecycleAPIClientRepository(
            session: URLSession(configuration: configuration),
            bearerTokenProvider: {
                instant.withLock { $0 = $0.addingTimeInterval(120) }
                return "token"
            },
            baseURL: baseURL,
            databaseID: databaseID,
            clock: AppClock(now: { instant.withLock { $0 } }, calendar: lifecycleTestClock.calendar)
        )
        let expected = Date(timeIntervalSince1970: 1_752_000_000)
        let shift = TodoMutationOperation(familyId: "family-1", todoId: "todo-1", payload: .scheduleShift(.init(offset: DateComponents(day: 1), affectedTodoIds: ["todo-1"], actorMemberId: "member-1", expectedUpdatedAtByTodoId: ["todo-1": expected])), expectedUpdatedAt: expected)
        do {
            _ = try await client.apply(shift)
            Issue.record("Expected the server's past refusal")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .scheduleInPast)
            #expect(error.errorDescription == ErrorText.lifecycleScheduleInPast)
            let code = TodoRepository.operationErrorCode(for: error)
            #expect(TodoMutationTerminalMapper.map(code) == .reject(.scheduleInPast), "a past refusal is not retried")
            let rejected = shift.withServerState(state: .rejected, attemptCount: 1, lastErrorCode: code, updatedAt: expected)
            #expect(FamilyDataStore.terminalOperationMessage(for: rejected) == ErrorText.lifecycleScheduleInPast)
        }
        let body = try #require(requestBox.requests.first?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["data"] as? [String: Any])
        #expect(instant.withLock { $0 } == Date(timeIntervalSince1970: 1_795_532_460), "the request left after local midnight")
        #expect(body["time_zone"] as? String == "Asia/Seoul", "the server derives today from the zone when it evaluates")
        #expect(body["today"] == nil, "no day stamped before the wait reaches the server")
    }
    @Test("a shift refused with invalid_client_time_zone is a terminal invalid request with the generic copy (SR-006)")
    @MainActor
    func invalidClientTimeZoneIsTerminal() async throws {
        let (client, _) = try makeClient(responseStatus: 400, responseBody: ["error": ["status": "INVALID_ARGUMENT", "message": "invalid_client_time_zone"]])
        let expected = Date(timeIntervalSince1970: 1_752_000_000)
        let shift = TodoMutationOperation(familyId: "family-1", todoId: "todo-1", payload: .scheduleShift(.init(offset: DateComponents(day: 1), affectedTodoIds: ["todo-1"], actorMemberId: "member-1", expectedUpdatedAtByTodoId: ["todo-1": expected])), expectedUpdatedAt: expected)
        do {
            _ = try await client.apply(shift)
            Issue.record("Expected invalid_client_time_zone to fail the shift")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .invalidRequest("invalid_client_time_zone"))
            let code = TodoRepository.operationErrorCode(for: error)
            #expect(TodoMutationTerminalMapper.map(code) == .reject(.invalidRequest), "a refused zone is not retried")
            let rejected = shift.withServerState(state: .rejected, attemptCount: 1, lastErrorCode: code, updatedAt: expected)
            #expect(FamilyDataStore.terminalOperationMessage(for: rejected) == AppStrings.family("store.todo.error.invalid_request", defaultValue: "The Todo could not be saved."))
        }
    }
}
