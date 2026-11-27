import Foundation
import FirebaseAuth

extension UserRepository {
    func requestAccountDeletion(appleRevocation: AppleRevocation) async throws -> AccountDeletionResponse {
        guard let user = Auth.auth().currentUser else {
            throw URLError(.userAuthenticationRequired)
        }
        let request = try AccountDeletionResponse.request(
            url: Endpoint.cloudFunctions(name: "deleteAccount").url,
            idToken: try await user.getIDToken(),
            databaseId: Self.databaseName,
            appleRevocation: appleRevocation
        )
        let (body, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return try AccountDeletionResponse.parse(status: http.statusCode, body: body)
    }
}
