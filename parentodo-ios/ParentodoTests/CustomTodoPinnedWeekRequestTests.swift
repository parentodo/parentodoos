import Foundation
import Testing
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


/// SR-073 (Q-08): a late-drained This/Next Week create is sent without a selection, carrying
/// the picked week so the server can keep it as a pinned window.
@Suite("Custom Todo pinned week request", .serialized)
struct CustomTodoPinnedWeekRequestTests {
    @Test("a create without a selection sends its window, precision and today")
    @MainActor
    func pinnedWeekRequestSendsTheWindow() async throws {
        let requestBox = LockedRequestBox()
        let json = #"{"result":{"window_start":"2026-11-15","window_end":"2026-11-21","precision":"week","#
            + #""due_at":null,"expires_at":"2026-11-24T00:00:00.000Z"}}"#
        let responseData = Data(json.utf8)
        RecordingURLProtocol.handler = { request in
            requestBox.append(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, responseData)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        let client = TodoLifecycleAPIClientRepository(
            session: URLSession(configuration: configuration),
            bearerTokenProvider: { "token" },
            baseURL: try #require(URL(string: "https://example.test/functions")),
            databaseID: "parentodo-dev",
            clock: lifecycleTestClock
        )
        let payload = TodoCustomTodoCreatePayload(
            title: "Pack school bag", memberIds: [], subjectKind: .family, guideId: nil,
            windowStart: "2026-11-15", windowEnd: "2026-11-21", precision: .week, dueAt: nil,
            actorMemberId: "parent-1", selection: nil, today: "2026-11-17", firstWeekday: 1
        )

        let resolution = try await client.resolveCustomTodoWindow(operationId: "operation-1", payload: payload)

        #expect(resolution.windowStart == "2026-11-15")
        #expect(resolution.precision == .week)
        let body = try #require(requestBox.requests.first?.httpBody.flatMap {
            try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
        })
        let data = try #require(body["data"] as? [String: Any])
        #expect(data["selection"] == nil)
        #expect(data["windowStart"] as? String == "2026-11-15")
        #expect(data["windowEnd"] as? String == "2026-11-21")
        #expect(data["precision"] as? String == "week")
        #expect(data["today"] as? String == "2026-11-17")
    }
}
