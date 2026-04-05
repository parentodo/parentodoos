import Foundation
import FirebaseFirestore

// MARK: - Todo Firestore Model

/// Firestore document representation of a resolved todo.
struct Todo: Identifiable, Sendable {
    let id: String                    // Firestore document ID
    let guideId: String?                // null = custom todo
    let guideItemId: String?       // null = custom todo
    var title: String
    let assignedMemberId: String
    let scheduleRule: ScheduleRule?   // immutable, null for custom
    var userDeltaDays: Int
    var sortOrder: Int
    var windowStart: String           // "YYYY-MM-DD"
    var windowEnd: String             // "YYYY-MM-DD"
    let precision: Precision
    let dueAt: Date?
    var memo: String?
    var status: TodoStatus
    var completedAt: Date?
}

enum TodoStatus: String, Codable, Sendable {
    case open
    case done
    case deleted
}

// MARK: - Guide Firestore Model

/// Firestore document for a guide instance (created when user picks a template).
struct GuideRecord: Identifiable, Sendable {
    let id: String                    // Firestore document ID
    let sourceGuideId: String         // matches Guide.id
    let anchorType: AnchorType
    let assignedMemberIds: [String]
}

// MARK: - Protocol

@MainActor
protocol TodoRepositoryProtocol: Sendable {
    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date
    ) async throws

    func fetchTodos(familyId: String) async throws -> [Todo]
    func fetchGuides(familyId: String) async throws -> [GuideRecord]
    func toggleTodoStatus(familyId: String, todoId: String, currentStatus: TodoStatus) async throws
    func softDeleteTodo(familyId: String, todoId: String) async throws
}

// MARK: - Implementation

@MainActor
final class TodoRepository: TodoRepositoryProtocol {
    lazy var db = Firestore.firestore(database: UserRepository.databaseName)

    /// Create a guide and all its resolved todos in a single atomic batch.
    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date
    ) async throws {
        let familyRef = db.collection("family").document(familyId)
        let guideRef = familyRef.collection("guides").document()
        let batch = db.batch()

        // 1. Create guide document
        batch.setData([
            "source_guide_id": guide.id,
            "anchor_type": guide.anchorType.rawValue,
            "assigned_member_ids": [memberId],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: guideRef)

        // 2. Create individual todo documents
        for item in guide.items {
            let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
            let todoRef = familyRef.collection("todos").document()

            var data: [String: Any] = [
                "guide_id": guideRef.documentID,
                "guide_item_id": item.id,
                "title": item.title,
                "assigned_member_id": memberId,
                "user_delta_days": 0,
                "sort_order": item.sortOrder,
                "window_start": window.windowStart,
                "window_end": window.windowEnd,
                "precision": window.precision.rawValue,
                "status": TodoStatus.open.rawValue,
                "memo": NSNull(),
                "completed_at": NSNull(),
                "created_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ]

            // Encode schedule_rule as nested map
            if let ruleData = encodeScheduleRule(item.scheduleRule) {
                data["schedule_rule"] = ruleData
            }

            // due_at: only for exact-day precision
            if let dueAt = window.dueAt {
                data["due_at"] = Timestamp(date: dueAt)
            } else {
                data["due_at"] = NSNull()
            }

            batch.setData(data, forDocument: todoRef)
        }

        try await batch.commit()
    }

    /// Fetch all todos for a family, ordered by window_start.
    func fetchTodos(familyId: String) async throws -> [Todo] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("todos")
            .order(by: "window_start")
            .getDocuments()

        return snapshot.documents.compactMap { doc in
            todoFromDocument(doc)
        }
    }

    func fetchGuides(familyId: String) async throws -> [GuideRecord] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("guides")
            .getDocuments()

        return snapshot.documents.compactMap { doc in
            let data = doc.data()
            guard let sourceGuideId = data["source_guide_id"] as? String,
                  let anchorTypeRaw = data["anchor_type"] as? String,
                  let anchorType = AnchorType(rawValue: anchorTypeRaw) else { return nil }
            let memberValues = data["assigned_member_ids"] as? [String] ?? []
            return GuideRecord(
                id: doc.documentID,
                sourceGuideId: sourceGuideId,
                anchorType: anchorType,
                assignedMemberIds: memberValues
            )
        }
    }

    /// Toggle a todo between open and done.
    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus
    ) async throws {
        let ref = db.collection("family").document(familyId)
            .collection("todos").document(todoId)

        let newStatus: TodoStatus = (currentStatus == .open) ? .done : .open
        var updates: [String: Any] = [
            "status": newStatus.rawValue,
            "updated_at": FieldValue.serverTimestamp()
        ]

        if newStatus == .done {
            updates["completed_at"] = FieldValue.serverTimestamp()
        } else {
            updates["completed_at"] = NSNull()
        }

        try await ref.updateData(updates)
    }

    /// Soft-delete a todo by setting its status to deleted.
    func softDeleteTodo(familyId: String, todoId: String) async throws {
        let ref = db.collection("family").document(familyId)
            .collection("todos").document(todoId)
        try await ref.updateData([
            "status": TodoStatus.deleted.rawValue,
            "updated_at": FieldValue.serverTimestamp()
        ])
    }

    /// Fetch all family members as FamilyMemberInfo (Foundation-only type).
    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("members")
            .getDocuments()

        return snapshot.documents.compactMap { doc in
            let data = doc.data()
            guard let name = data["name"] as? String,
                  let role = data["role"] as? String,
                  let gender = data["gender"] as? String else { return nil }
            let birthDate = (data["birth_date"] as? Timestamp)?.dateValue()
            return FamilyMemberInfo(
                id: doc.documentID,
                name: name,
                role: role,
                gender: gender,
                isBorn: data["is_born"] as? Bool ?? true,
                birthDate: birthDate
            )
        }
    }

    // MARK: - Private Helpers

    private func todoFromDocument(_ doc: QueryDocumentSnapshot) -> Todo? {
        let data = doc.data()
        guard let windowStart = data["window_start"] as? String,
              let windowEnd = data["window_end"] as? String,
              let precisionRaw = data["precision"] as? String,
              let precision = Precision(rawValue: precisionRaw),
              let statusRaw = data["status"] as? String,
              let status = TodoStatus(rawValue: statusRaw) else { return nil }

        return Todo(
            id: doc.documentID,
            guideId: data["guide_id"] as? String,
            guideItemId: data["guide_item_id"] as? String,
            title: data["title"] as? String ?? "",
            assignedMemberId: data["assigned_member_id"] as? String ?? "",
            scheduleRule: nil, // Not decoded from Firestore (immutable, guide definition has it)
            userDeltaDays: data["user_delta_days"] as? Int ?? 0,
            sortOrder: data["sort_order"] as? Int ?? 0,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: (data["due_at"] as? Timestamp)?.dateValue(),
            memo: data["memo"] as? String,
            status: status,
            completedAt: (data["completed_at"] as? Timestamp)?.dateValue()
        )
    }

    private func encodeScheduleRule(_ rule: ScheduleRule) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(rule),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return dict
    }
}
