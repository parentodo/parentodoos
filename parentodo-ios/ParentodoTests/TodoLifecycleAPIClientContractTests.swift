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
}
