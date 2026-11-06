import Foundation
import FirebaseAuth
import FirebaseCore
@preconcurrency import FirebaseFirestore

extension FamilyRepository {
    func callAcceptJoinFamily(
        familyId: String,
        userId: String,
        inviteToken: String,
        children: [ChildInput]
    ) async throws -> JoinFamilyResult {
        let endpoint = try Self.acceptJoinFamilyEndpoint()
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = try await Self.currentIDToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let payload: [String: Any] = [
            "data": [
                "databaseId": UserRepository.databaseName,
                "familyId": familyId,
                "userId": userId,
                "inviteToken": inviteToken,
                "children": children.map(Self.jsonChild)
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw InviteError.familyNotFound
        }
        return try Self.parseAcceptJoinFamilyResult(data: data, statusCode: http.statusCode)
    }

    func callCreateFamilyInvite(familyId: String, userId: String) async throws -> InviteResult {
        guard Auth.auth().currentUser?.uid == userId else {
            throw InviteError.familyNotFound
        }
        let endpoint = try Self.createFamilyInviteEndpoint()
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = try await Self.currentIDToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "data": [
                "databaseId": UserRepository.databaseName,
                "familyId": familyId
            ]
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw InviteError.familyNotFound
        }
        return try Self.parseCreateFamilyInviteResult(data: data, statusCode: http.statusCode)
    }

    static func parseCreateFamilyInviteResult(data: Data, statusCode: Int) throws -> InviteResult {
        guard (200..<300).contains(statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["error"] == nil,
              let result = json["result"] as? [String: Any],
              let token = result["token"] as? String,
              let shortCode = result["shortCode"] as? String,
              result["expiresAt"] != nil else {
            throw InviteError.familyNotFound
        }
        return InviteResult(token: token, shortCode: shortCode)
    }

    static func parseAcceptJoinFamilyResult(data: Data, statusCode: Int) throws -> JoinFamilyResult {
        guard (200..<300).contains(statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["error"] == nil,
              let result = json["result"] as? [String: Any],
              let resultFamilyId = result["familyId"] as? String,
              let parentMemberId = result["parentMemberId"] as? String,
              let childMemberIds = result["childMemberIds"] as? [String] else {
            throw Self.acceptJoinFamilyCallableError(from: data, statusCode: statusCode)
        }
        return JoinFamilyResult(
            familyId: resultFamilyId,
            parentMemberId: parentMemberId,
            childMemberIds: childMemberIds
        )
    }

    private static func currentIDToken() async throws -> String? {
        guard let user = Auth.auth().currentUser else { return nil }
        return try await withCheckedThrowingContinuation { continuation in
            user.getIDToken { token, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: token)
                }
            }
        }
    }

    static func acceptJoinFamilyEndpoint() throws -> URL {
        let projectID = FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
        let urlString: String
        if UserRepository.useEmulators {
            urlString = "\(EmulatorEndpoints.functionsBaseURL(projectID: projectID))/acceptJoinFamily"
        } else {
            urlString = "https://us-central1-\(projectID).cloudfunctions.net/acceptJoinFamily"
        }
        guard let url = URL(string: urlString) else {
            throw InviteError.familyNotFound
        }
        return url
    }

    static func createFamilyInviteEndpoint() throws -> URL {
        let projectID = FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
        let urlString: String
        if UserRepository.useEmulators {
            urlString = "\(EmulatorEndpoints.functionsBaseURL(projectID: projectID))/createFamilyInvite"
        } else {
            urlString = "https://us-central1-\(projectID).cloudfunctions.net/createFamilyInvite"
        }
        guard let url = URL(string: urlString) else {
            throw InviteError.familyNotFound
        }
        return url
    }

    static func acceptJoinFamilyCallableError(from data: Data, statusCode: Int) -> Error {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let error = json?["error"] as? [String: Any]
        switch error?["message"] as? String {
        case "invite_expired":
            return InviteError.inviteExpired
        case "invite_already_used":
            return InviteError.inviteAlreadyUsed
        case "invite_not_found":
            return InviteError.inviteNotFound
        case "already_in_family":
            return InviteError.alreadyInFamily
        case "family_not_found", "family_deleted":
            return InviteError.familyNotFound
        default:
            if statusCode == 401 || error?["status"] as? String == "UNAUTHENTICATED" {
                return InviteError.inviteNotFound
            }
            return InviteError.familyNotFound
        }
    }

    static func jsonChild(_ child: ChildInput) -> [String: Any] {
        [
            "name": child.name,
            "gender": child.gender,
            "birthDate": ISO8601DateFormatter().string(from: child.birthDate),
            "isBorn": child.isBorn
        ]
    }
}
