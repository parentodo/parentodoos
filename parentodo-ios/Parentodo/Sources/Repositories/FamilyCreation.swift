import Foundation
@preconcurrency import FirebaseFirestore

extension FamilyRepository {
    func createFamily(
        userId: String, memberName: String, gender: String,
        birthDate: Date?, children: [ChildInput]
    ) async throws -> FamilyCreationResult {
        let familyRef = db.collection("family").document()
        let parentMemberRef = familyRef.collection("members").document(userId)
        let userRef = db.collection("users").document(userId)

        let batch = db.batch()
        let parentBirth = birthDate.map { MemberBirthDate.fields(pickedDate: $0) }

        batch.setData([
            "created_by": userId,
            "user_ids": [userId],
            "active_parent_user_ids": [userId],
            "archived_parent_user_ids": [],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: familyRef)
        let parentBirthDate: Any = parentBirth.map { Timestamp(date: $0.timestamp) } ?? NSNull()
        var parentData: [String: Any] = [
            "name": memberName, "gender": gender,
            "birth_date": parentBirthDate,
            "role": "parent", "user_id": userId,
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ]
        if let parentBirth { parentData["birth_civil_date"] = parentBirth.civilDate }
        batch.setData(parentData, forDocument: parentMemberRef)

        let childMemberIds = addChildMembers(to: batch, familyRef: familyRef, children: children)

        batch.updateData([
            "family_id": familyRef.documentID,
            "member_id": parentMemberRef.documentID,
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: userRef)

        try await batch.commit()
        return FamilyCreationResult(
            familyId: familyRef.documentID,
            childMemberIds: childMemberIds
        )
    }

    func fetchMembersWithNullBirthDate(familyId: String) async throws -> [[String: Any]] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("members")
            .whereField("birth_date", isEqualTo: NSNull())
            .getDocuments()
        return snapshot.documents.map { $0.data() }
    }

    func createExtendedMember(familyId: String, label: String) async throws -> FamilyMemberInfo {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(
                domain: "FamilyRepository",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Enter a label before adding an extended member."]
            )
        }

        let ref = db.collection("family").document(familyId)
            .collection("members").document()
        try await ref.setData([
            "name": trimmed,
            "role": MemberRole.extended.rawValue,
            "gender": "unknown",
            "is_born": true,
            "birth_date": NSNull(),
            "anchors": [],
            "user_id": NSNull(),
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "scheduled_hard_delete_at": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])

        return FamilyMemberInfo(
            id: ref.documentID,
            name: trimmed,
            role: MemberRole.extended.rawValue,
            gender: "unknown",
            isBorn: true,
            birthDate: nil
        )
    }

    /// Add child member documents to a batch write, returns child member IDs in order.
    @discardableResult
    private func addChildMembers(
        to batch: WriteBatch,
        familyRef: DocumentReference,
        children: [ChildInput]
    ) -> [String] {
        var childIds: [String] = []
        for child in children {
            let childRef = familyRef.collection("members").document()
            childIds.append(childRef.documentID)
            let birth = MemberBirthDate.fields(pickedDate: child.birthDate)
            batch.setData([
                "name": child.name, "gender": child.gender,
                "birth_date": Timestamp(date: birth.timestamp),
                "birth_civil_date": birth.civilDate,
                "is_born": child.isBorn,
                "role": "child", "user_id": NSNull(),
                "created_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: childRef)
        }
        return childIds
    }
}
