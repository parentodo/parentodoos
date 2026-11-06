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
