import Foundation

private struct TodoLifecycleRequestContext {
    let endpoint: String
    let values: [String: Any]
    let databaseID: String
    let bearerToken: String
    let baseURL: URL

    func urlRequest() throws -> URLRequest {
        var request = Endpoint.request(for: baseURL.appendingPathComponent(endpoint))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "data": values.merging(["databaseId": databaseID]) { _, replacement in replacement }
        ])
        return request
    }
}

private struct TodoLifecycleHTTPResponse {
    let data: Data
}

extension TodoLifecycleAPIClientRepository {
    func committedCall(
        _ name: String,
        _ values: [String: Any],
        snapshotKey: String = "updatedTodos"
    ) async throws -> [TodoLifecycleMutationReceipt] {
        let response = try await performCall(name, values: values)
        return try TodoLifecycleResponseDecoder.committedReceipts(
            from: response.data,
            snapshotKey: snapshotKey
        )
    }

    func call(
        _ name: String,
        _ values: [String: Any]
    ) async throws -> TodoMutationResult {
        let response = try await performCall(name, values: values)
        let body = try TodoLifecycleResponseDecoder.resultBody(from: response.data)
        return try TodoLifecycleResponseDecoder.mutationResult(from: body)
    }

    func resultObject(
        _ name: String,
        _ values: [String: Any]
    ) async throws -> [String: Any] {
        let response = try await performCall(name, values: values)
        return try TodoLifecycleResponseDecoder.resultBody(from: response.data)
    }

    func classify(data: Data, status: Int) -> TodoLifecycleAPIError {
        TodoLifecycleErrorClassifier.classify(data: data, status: status)
    }

    func iso(_ date: Date) -> String {
        TodoMutationTimestampRepository.iso(date)
    }

    private func performCall(
        _ endpoint: String,
        values: [String: Any]
    ) async throws -> TodoLifecycleHTTPResponse {
        let token = try await bearerToken()
        let context = TodoLifecycleRequestContext(
            endpoint: endpoint,
            values: values,
            databaseID: databaseID,
            bearerToken: token,
            baseURL: baseURL
        )
        return try await execute(context)
    }

    private func bearerToken() async throws -> String {
        do {
            return try await bearerTokenProvider()
        } catch let error as TodoLifecycleAPIError {
            throw error
        } catch {
            throw TodoLifecycleAPIError.network(String(describing: error))
        }
    }

    private func execute(
        _ context: TodoLifecycleRequestContext
    ) async throws -> TodoLifecycleHTTPResponse {
        let request = try context.urlRequest()
        let response: (Data, URLResponse)
        do {
            response = try await session.data(for: request)
        } catch {
            throw TodoLifecycleAPIError.network(String(describing: error))
        }
        guard let httpResponse = response.1 as? HTTPURLResponse else {
            throw TodoLifecycleAPIError.network("Invalid response")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw classify(data: response.0, status: httpResponse.statusCode)
        }
        return TodoLifecycleHTTPResponse(data: response.0)
    }

}
