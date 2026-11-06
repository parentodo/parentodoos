import Foundation
import FirebaseAuth
import FirebaseAppCheck
import FirebaseCore

extension FamilyRepository {
    func createInvite(familyId: String, userId: String) async throws -> InviteResult {
        try await callCreateFamilyInvite(familyId: familyId, userId: userId)
    }

    func lookupInvite(token: String) async throws -> Invite? {
        try await callLookupFamilyInvite(["token": token])
    }

    func lookupInviteByShortCode(_ code: String) async throws -> Invite? {
        try await callLookupFamilyInvite(["shortCode": code])
    }

    private func callLookupFamilyInvite(_ lookup: [String: String]) async throws -> Invite? {
        guard Auth.auth().currentUser != nil else { return nil }
        var request = URLRequest(url: try lookupFamilyInviteEndpoint())
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = try await lookupFamilyInviteIDToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let appCheckToken = try await lookupFamilyInviteAppCheckToken() {
            request.setValue(appCheckToken, forHTTPHeaderField: "X-Firebase-AppCheck")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "data": [
                "databaseId": UserRepository.databaseName
            ].merging(lookup, uniquingKeysWith: { _, value in value })
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw InviteError.inviteNotFound
        }
        guard (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["error"] == nil,
              let result = json["result"] as? [String: Any],
              let token = result["token"] as? String,
              let familyId = result["familyId"] as? String,
              let shortCode = result["shortCode"] as? String,
              let createdBy = result["createdBy"] as? String,
              let expiresAtString = result["expiresAt"] as? String,
              let expiresAt = Self.parseInviteDate(expiresAtString),
              let used = result["used"] as? Bool else {
            return try lookupFamilyInviteError(data: data)
        }
        return Invite(
            token: token,
            familyId: familyId,
            shortCode: shortCode,
            createdBy: createdBy,
            expiresAt: expiresAt,
            used: used
        )
    }

    private static func parseInviteDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private func lookupFamilyInviteEndpoint() throws -> URL {
        let projectID = FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
        let urlString = UserRepository.useEmulators
            ? "\(EmulatorEndpoints.functionsBaseURL(projectID: projectID))/lookupFamilyInvite"
            : "https://us-central1-\(projectID).cloudfunctions.net/lookupFamilyInvite"
        guard let url = URL(string: urlString) else { throw InviteError.inviteNotFound }
        return url
    }

    private func lookupFamilyInviteIDToken() async throws -> String? {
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

    private func lookupFamilyInviteAppCheckToken() async throws -> String? {
        guard !UserRepository.useEmulators else { return nil }
        return try await withCheckedThrowingContinuation { continuation in
            AppCheck.appCheck().token(forcingRefresh: false) { token, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: token?.token)
                }
            }
        }
    }

    private func lookupFamilyInviteError(data: Data) throws -> Invite? {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let message = (json?["error"] as? [String: Any])?["message"] as? String
        if message == "invite_not_found" || message == "invite_expired" {
            return nil
        }
        throw InviteError.inviteNotFound
    }
}
