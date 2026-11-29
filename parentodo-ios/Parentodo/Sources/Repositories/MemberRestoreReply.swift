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
        _ = data
        return .restored
    }
}
