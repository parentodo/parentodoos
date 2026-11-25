import Foundation
@testable import Parentodo

/// Where a replayed device's code waits for the model's next step. A step releases one hold; the driver then waits
/// until every live task of every device waits at the holds the model's successor names.
@MainActor
final class FormalSyncHold {
    enum Kind: String {
        case request, clientTxn, ack, failure, load, store, retry
    }

    let kind: Kind
    let operationId: String?
    let origin: Origin
    fileprivate var proceed: ((FormalSyncRelease) -> Void)?
    fileprivate(set) var wire: FormalSyncURLProtocol?
    fileprivate(set) var body: [String: Any] = [:]
    /// The model's day when the client handed the request to the network: its today.
    fileprivate(set) var day = 0

    enum Origin: String {
        case direct, drain
        case none = "-"
    }

    init(kind: Kind, operationId: String?, origin: Origin) {
        self.kind = kind
        self.operationId = operationId
        self.origin = origin
    }
}

enum FormalSyncRelease {
    case proceed
    case fail(any Error)
    /// The transaction commits on the server and the device sees this error (a lost response).
    case proceedThenFail(any Error)
}

@MainActor
final class FormalSyncHolds {
    private(set) var holds: [FormalSyncHold] = []
    var origin = FormalSyncHold.Origin.none
    var closed = false

    func wait(_ kind: FormalSyncHold.Kind, operationId: String?) async -> FormalSyncRelease {
        if closed { return .fail(CancellationError()) }
        let hold = FormalSyncHold(
            kind: kind, operationId: operationId,
            origin: kind == .store ? .direct : kind == .load ? .drain : origin
        )
        return await withCheckedContinuation { continuation in
            hold.proceed = { continuation.resume(returning: $0) }
            holds.append(hold)
        }
    }

    func waitRetry() async throws {
        if closed || Task.isCancelled { throw CancellationError() }
        let hold = FormalSyncHold(kind: .retry, operationId: nil, origin: .none)
        let release: FormalSyncRelease = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                hold.proceed = { continuation.resume(returning: $0) }
                holds.append(hold)
            }
        } onCancel: {
            Task { @MainActor in self.release(hold, .fail(CancellationError())) }
        }
        if case .fail(let error) = release { throw error }
    }

    func add(request wire: FormalSyncURLProtocol, body: [String: Any], day: Int) {
        if closed {
            wire.fail(.cancelled)
            return
        }
        let hold = FormalSyncHold(kind: .request, operationId: body["operationId"] as? String, origin: origin)
        hold.wire = wire
        hold.body = body
        hold.day = day
        holds.append(hold)
    }

    func release(_ hold: FormalSyncHold, _ release: FormalSyncRelease) {
        guard let index = holds.firstIndex(where: { $0 === hold }) else { return }
        holds.remove(at: index)
        if let wire = hold.wire {
            wire.fail(.cancelled)
        } else {
            hold.proceed?(release)
        }
    }

    func take(_ hold: FormalSyncHold) -> FormalSyncURLProtocol? {
        guard let index = holds.firstIndex(where: { $0 === hold }) else { return nil }
        holds.remove(at: index)
        return hold.wire
    }

    func releaseAll() {
        closed = true
        while let hold = holds.first { release(hold, .fail(CancellationError())) }
    }
}

@MainActor
final class FormalSyncGatedStorage: TodoSyncStorage {
    let base: FakeTodoSyncStorage
    let holds: FormalSyncHolds
    /// Called with each op doc the device writes, so the driver can name it op-N.
    var onWriteOperation: ((TodoMutationOperation) -> Void)?
    private(set) var registrations: [String: [String: Any]] = [:]

    init(base: FakeTodoSyncStorage, holds: FormalSyncHolds) {
        self.base = base
        self.holds = holds
    }

    func writeOperation(_ operation: TodoMutationOperation) {
        onWriteOperation?(operation)
        base.writeOperation(operation)
        registrations[operation.id] = TodoRepository.operationDocumentData(operation)
    }

    func cachedOperations(familyId: String) async -> [TodoMutationOperation] {
        _ = await holds.wait(.load, operationId: nil)
        return await base.cachedOperations(familyId: familyId)
    }

    func cachedTodoUpdatedAt(familyId: String, todoId: String) async throws -> Date {
        try await base.cachedTodoUpdatedAt(familyId: familyId, todoId: todoId)
    }

    func runTransaction(_ body: @escaping TodoSyncTransactionBody, kind: TodoSyncTransactionKind) async throws {
        let (hold, operationId): (FormalSyncHold.Kind, String) = switch kind {
        case .clientLifecycle(let id): (.clientTxn, id)
        case .acknowledgement(let id): (.ack, id)
        case .failure(let id): (.failure, id)
        case .guideCreate(let id), .customTodoCreate(let id): (.clientTxn, id)
        }
        switch await holds.wait(hold, operationId: operationId) {
        case .proceed:
            try await base.runTransaction(body, kind: kind)
        case .fail(let error):
            throw error
        case .proceedThenFail(let error):
            try? await base.runTransaction(body, kind: kind)
            throw error
        }
    }

    func listenTodos(
        familyId: String,
        onChange: @MainActor @escaping ([(id: String, data: [String: Any])]) -> Void,
        onError: @MainActor @escaping (String) -> Void
    ) -> ListenerHandle {
        base.listenTodos(familyId: familyId, onChange: onChange, onError: onError)
    }

    func listenOperations(
        familyId: String,
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle? {
        base.listenOperations(familyId: familyId, onChange: onChange)
    }
}

private struct FormalSyncWire: @unchecked Sendable {
    let value: FormalSyncURLProtocol
    let body: [String: Any]
}

/// The lifecycle API's transport for a replay: every request to *.formal-sync.invalid is held until the driver
/// answers it with the edge's wire reply or a transport error. The real client builds the request and decodes the
/// reply (TodoLifecycleResponseDecoder, TodoLifecycleErrorClassifier).
final class FormalSyncURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) private static var handlers: [String: @MainActor (FormalSyncURLProtocol, [String: Any]) -> Void] = [:]
    private static let lock = NSLock()

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FormalSyncURLProtocol.self]
        return URLSession(configuration: configuration)
    }()

    static func register(host: String, _ handler: @escaping @MainActor (FormalSyncURLProtocol, [String: Any]) -> Void) {
        lock.withLock { handlers[host] = handler }
    }

    static func unregister(host: String) {
        _ = lock.withLock { handlers.removeValue(forKey: host) }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.hasSuffix(".formal-sync.invalid") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host ?? ""
        let handler = Self.lock.withLock { Self.handlers[host] }
        let wire = FormalSyncWire(value: self, body: Self.body(of: request))
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let handler { handler(wire.value, wire.body) } else { wire.value.fail(.cannotFindHost) }
            }
        }
    }

    override func stopLoading() {}

    func respond(status: Int, json: Any) {
        guard let url = request.url,
              let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]
              ),
              let body = try? JSONSerialization.data(withJSONObject: json) else {
            fail(.cannotParseResponse)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    func fail(_ code: URLError.Code) {
        client?.urlProtocol(self, didFailWithError: URLError(code))
    }

    private static func body(of request: URLRequest) -> [String: Any] {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                body.append(buffer, count: count)
            }
        }
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        return json?["data"] as? [String: Any] ?? [:]
    }
}
