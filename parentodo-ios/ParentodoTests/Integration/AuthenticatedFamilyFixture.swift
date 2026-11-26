import Foundation
import FirebaseAuth
import FirebaseFirestore
@testable import Parentodo

/// Authenticated emulator identity and its canonical family graph.
@MainActor
struct AuthenticatedFamilyFixture {
    let auth: AuthResult
    let email: String
    let password: String
    let familyId: String
    let parentMemberId: String
    let childMemberIds: [String]

    var uid: String { auth.uid }

    static func make(
        prefix: String,
        createFamily: Bool = true,
        includeChild: Bool = false,
        childBirthDate: Date = Date(timeIntervalSince1970: 1_704_067_200)
    ) async throws -> Self {
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)
        let email = "\(prefix)-\(suffix)@test.com".lowercased()
        let password = "TestPass123!"
        let auth = try await AuthRepository().createAccountWithEmail(email: email, password: password)
        let userRepository = UserRepository()
        try await userRepository.createOrUpdateUser(from: auth, loginCity: nil, loginCountry: nil)
        guard createFamily else {
            return Self(auth: auth, email: email, password: password, familyId: "", parentMemberId: "", childMemberIds: [])
        }
        let family = try await FamilyRepository().createFamily(
            userId: auth.uid,
            memberName: "Parent",
            gender: "unspecified",
            birthDate: nil,
            children: includeChild ? [
                ChildInput(name: "Child", gender: "unspecified", birthDate: childBirthDate, isBorn: true)
            ] : []
        )
        TodoCreatorScanRegistry.register(familyId: family.familyId)
        guard let parentMemberId = try await UserRepository.firestoreDB
            .collection("users").document(auth.uid).getDocument().data()?["member_id"] as? String else {
            throw FixtureError.missingParent
        }
        return Self(auth: auth, email: email, password: password, familyId: family.familyId, parentMemberId: parentMemberId, childMemberIds: family.childMemberIds)
    }

    func signOut() {
        guard Auth.auth().currentUser?.uid == uid else { return }
        try? Auth.auth().signOut()
    }
}

@MainActor
func makeAuthenticatedUserFixture(prefix: String) async throws -> AuthenticatedFamilyFixture {
    try await AuthenticatedFamilyFixture.make(prefix: prefix, createFamily: false)
}
private enum FixtureError: Error {
    case missingParent
}
