import Foundation

/// What a restoreMember reply lets the app show before it re-reads the server.
enum MemberRestoreReply: Equatable, Sendable {
    /// The server restored the Member in this call.
    case restored
    /// A replay, or a body the app cannot read. Only the server's copy can say what the Member is now.
    case unconfirmed

    static func parse(data: Data, response: URLResponse) throws -> Self {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data)
        } catch {
            return .unconfirmed
        }
        guard let result = (json as? [String: Any])?["result"] as? [String: Any],
              let isOk = result["ok"] as? Bool else { return .unconfirmed }
        // A 2xx reply can still report a failed operation (failedPermanent).
        guard isOk else { throw URLError(.badServerResponse) }
        return result["replayed"] as? Bool == false ? .restored : .unconfirmed
    }
}
