import Foundation

/// What the app reports about the Sign in with Apple token (deleteAccount's `appleRevocation`).
/// The server records it for audit and accepts only these three values.
enum AppleRevocation: String, Equatable, Sendable {
    case revoked
    case failed
    case notApple
}

/// The provider behind the current sign-in, which decides how the user signs in again.
enum AccountSignInProvider: Equatable, Sendable {
    case apple
    case google
    /// Firebase reports "password" for a password sign-in and for an email-link sign-in alike.
    case emailPassword
    case other(String)
}

/// The deleteAccount callable's reply.
enum AccountDeletionResponse: Equatable, Sendable {
    case completed([AccountFamilyCase])
    /// The deletion is recorded; the server finishes it within the hour.
    case inProgress([AccountFamilyCase])
    /// The sign-in is older than the server allows. Nothing was written.
    case reauthenticationRequired

    /// The server allows 45 s for the inline run and URLSession's default is 60 s.
    static let timeout: TimeInterval = 120

    static func request(
        url: URL, idToken: String, databaseId: String, appleRevocation: AppleRevocation
    ) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "data": ["databaseId": databaseId, "appleRevocation": appleRevocation.rawValue]
        ])
        return request
    }

    static func parse(status: Int, body: Data) throws -> Self {
        let reply: [String: Any]
        do {
            reply = try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
        } catch {
            throw URLError(.badServerResponse)
        }
        if let error = reply["error"] as? [String: Any] {
            let isReauth = error["status"] as? String == "FAILED_PRECONDITION"
                && error["message"] as? String == "reauth_required"
            if isReauth { return .reauthenticationRequired }
        }
        guard (200..<300).contains(status), let result = reply["result"] as? [String: Any] else {
            throw URLError(.badServerResponse)
        }
        let cases = (result["family_cases"] as? [String] ?? []).compactMap(AccountFamilyCase.init(rawValue:))
        switch result["state"] as? String {
        case "completed": return .completed(cases)
        case "inProgress": return .inProgress(cases)
        default: throw URLError(.badServerResponse)
        }
    }
}
