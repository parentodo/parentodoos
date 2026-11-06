import Foundation
import FirebaseAuth
import FirebaseCore
@preconcurrency import FirebaseFirestore

extension FamilyRepository {
    func joinFamily(
        familyId: String,
        userId: String,
        inviteToken: String,
        children: [ChildInput]
    ) async throws -> JoinFamilyResult {
        return try await callAcceptJoinFamily(
            familyId: familyId,
            userId: userId,
            inviteToken: inviteToken,
            children: children
        )
    }

    func archiveMember(familyId: String, memberId: String, userId: String, reason: String) async throws {
        var request = URLRequest(url: try archiveMemberEndpoint())
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let authorization = try await restoreMemberAuthorizationHeader() {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "data": [
                "databaseId": UserRepository.databaseName,
                "familyId": familyId,
                "memberId": memberId,
                "reason": reason
            ]
        ])
        let (_, response) = try await URLSession.shared.data(for: request)
        try validateRestoreMemberResponse(response)
    }

    func restoreMember(
        familyId: String,
        memberId: String,
        restoreTodos: Bool,
        expectedMemberRevision: Int
    ) async throws {
        var request = URLRequest(url: try restoreMemberEndpoint())
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let authorization = try await restoreMemberAuthorizationHeader() {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "data": [
                "databaseId": UserRepository.databaseName,
                "memberId": memberId,
                "restoreTodos": restoreTodos,
                "expectedMemberRevision": expectedMemberRevision
            ]
        ])
        let (_, response) = try await URLSession.shared.data(for: request)
        try validateRestoreMemberResponse(response)
    }

    func departParent(
        familyId: String,
        memberId: String,
        userId: String
    ) async throws {
        let familyRef = db.collection("family").document(familyId)
        let context = DepartParentTransactionContext(
            familyRef: familyRef,
            memberRef: familyRef.collection("members").document(memberId),
            userRef: db.collection("users").document(userId),
            memberId: memberId,
            userId: userId,
            now: Date()
        )
        _ = try await db.runTransaction(Self.makeDepartParentTransactionBlock(context))
    }

    private func restoreMemberEndpoint() throws -> URL {
        let projectID = FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
        let baseURL: String
        if UserRepository.useEmulators {
            baseURL = "\(EmulatorEndpoints.functionsBaseURL(projectID: projectID))/restoreMember"
        } else {
            baseURL = "https://us-central1-\(projectID).cloudfunctions.net/restoreMember"
        }
        guard let url = URL(string: baseURL) else { throw URLError(.badURL) }
        return url
    }

    private func archiveMemberEndpoint() throws -> URL {
        let projectID = FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
        let baseURL: String
        if UserRepository.useEmulators {
            baseURL = "\(EmulatorEndpoints.functionsBaseURL(projectID: projectID))/archiveMember"
        } else {
            baseURL = "https://us-central1-\(projectID).cloudfunctions.net/archiveMember"
        }
        guard let url = URL(string: baseURL) else { throw URLError(.badURL) }
        return url
    }

    private func restoreMemberAuthorizationHeader() async throws -> String? {
        guard let user = Auth.auth().currentUser else { return nil }
        let token: String = try await withCheckedThrowingContinuation { continuation in
            user.getIDToken { token, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let token {
                    continuation.resume(returning: token)
                } else {
                    continuation.resume(throwing: URLError(.userAuthenticationRequired))
                }
            }
        }
        return "Bearer \(token)"
    }

    private func validateRestoreMemberResponse(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }
}
