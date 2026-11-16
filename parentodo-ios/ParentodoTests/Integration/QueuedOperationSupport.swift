import Foundation
import FirebaseFirestore
@testable import Parentodo

/// Types of the operation documents the server holds for one Guide subscription.
///
/// The app queues each Guide unsubscribe and upgrade as an operation document, then calls
/// the lifecycle API. A denied queue write leaves the API result intact, so only a server
/// read after the pending writes settle shows that the document was accepted.
@MainActor
func persistedOperationTypes(familyId: String, subscriptionId: String) async throws -> [String] {
    let database = UserRepository.firestoreDB
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        database.waitForPendingWrites { error in
            if let error {
                continuation.resume(throwing: error)
            } else {
                continuation.resume()
            }
        }
    }
    let operations = try await database.collection("family").document(familyId)
        .collection("operations").getDocuments(source: .server)
    return operations.documents.compactMap { document in
        let data = document.data()
        let payload = data["payload"] as? [String: Any]
        guard payload?["subscription_id"] as? String == subscriptionId else { return nil }
        return data["type"] as? String
    }
}
