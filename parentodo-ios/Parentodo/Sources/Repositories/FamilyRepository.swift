import Foundation
import FirebaseFirestore

// MARK: - Protocol (Foundation-only types)

struct ChildInput {
    let name: String
    let gender: String
    let birthDate: Date
}

@MainActor
protocol FamilyRepositoryProtocol: Sendable {
    func createFamily(userId: String, memberName: String, gender: String, birthDate: Date?, children: [ChildInput]) async throws -> String
    func fetchMembersWithNullBirthDate(familyId: String) async throws -> [[String: Any]]
}

// MARK: - Implementation

@MainActor
final class FamilyRepository: FamilyRepositoryProtocol {
    private lazy var db = Firestore.firestore(database: UserRepository.databaseName)

    func createFamily(userId: String, memberName: String, gender: String, birthDate: Date?, children: [ChildInput]) async throws -> String {
        let familyRef = db.collection("family").document()
        let parentMemberRef = familyRef.collection("members").document()
        let userRef = db.collection("users").document(userId)

        let batch = db.batch()

        // birth_date: explicit null (NSNull) when not provided, so the field
        // exists in Firestore and `where birth_date == null` queries work.
        let birthDateValue: Any = birthDate.map { Timestamp(date: $0) } ?? NSNull()

        batch.setData(["created_by": userId, "user_ids": [userId]], forDocument: familyRef)
        batch.setData([
            "name": memberName,
            "gender": gender,
            "birth_date": birthDateValue,
            "role": "parent",
            "user_id": userId
        ], forDocument: parentMemberRef)

        for child in children {
            let childRef = familyRef.collection("members").document()
            batch.setData([
                "name": child.name,
                "gender": child.gender,
                "birth_date": Timestamp(date: child.birthDate),
                "role": "child",
                "user_id": NSNull()
            ], forDocument: childRef)
        }

        batch.updateData([
            "family_id": familyRef.documentID,
            "member_id": parentMemberRef.documentID
        ], forDocument: userRef)

        try await batch.commit()
        return familyRef.documentID
    }

    func fetchMembersWithNullBirthDate(familyId: String) async throws -> [[String: Any]] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("members")
            .whereField("birth_date", isEqualTo: NSNull())
            .getDocuments()
        return snapshot.documents.map { $0.data() }
    }
}
