import Foundation
import FirebaseFirestore
@testable import Parentodo

/// The fixtures anchor on 2024-01-01, so the drain is sent on that day: SR-029 drops items
/// whose window ended before the send day.
@MainActor
func makeUpgradeRepository() -> TodoRepository {
    let repository = TodoRepository(lifecycleAPI: TodoLifecycleAPIClientRepository(clock: .device))
    repository.operationDrainClock = { Date(timeIntervalSince1970: 1_704_067_200) }
    return repository
}

@MainActor
func configureUpgradeActor(on repository: TodoRepository) {
    repository.operationActorUIDProvider = { "test-uid" }
    repository.operationActorMemberIDProvider = { _, _ in "parent-1" }
    repository.syncStorageProbe.onWriteOperation = { _ in }
    repository.syncStorageProbe.onAcknowledgement = { _ in }
}

func makeUpgradeGuideRecord(memberIDs: [String]) -> GuideRecord {
    GuideRecord(
        id: "record-1",
        sourceGuideId: "guide-1",
        anchorType: .birthDate,
        subscriptions: memberIDs.map { memberID in
            GuideSubscription(
                id: "guide-1__\(memberID)",
                guideId: "guide-1",
                subjectMemberId: memberID,
                anchorRef: nil,
                guideVersion: 1,
                startedAt: Date()
            )
        }
    )
}

func makeUpgradeGuideDefinition(id: String) -> Guide {
    Guide(
        id: id,
        anchorType: .birthDate,
        schoolSystem: nil,
        title: "Upgrade guide",
        subtitle: "Integration",
        icon: "calendar",
        items: [
            GuideItem(
                id: "item-1",
                title: "First milestone",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(day: 7),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: 1,
                taskType: .preEventCountdown
            ),
            GuideItem(
                id: "item-2",
                title: "Second milestone",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(day: 14),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: 2,
                taskType: .preEventCountdown
            ),
            GuideItem(
                id: "item-3",
                title: "Third milestone",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(day: 21),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: 3,
                taskType: .preEventCountdown
            )
        ]
    )
}

func upgradeGuideDocumentV2(guideId: String) -> [String: Any] {
    let item = { (id: String, title: String, order: Int, day: Int) -> [String: Any] in
        [
            "id": id,
            "title": title,
            "sort_order": order,
            "task_type": TaskType.preEventCountdown.rawValue,
            "schedule_rule": [
                "calendar": "gregorian",
                "distance": ["day": day],
                "windowDuration": ["day": 7]
            ]
        ]
    }
    return [
        "guide_id": guideId,
        "active_version": 2,
        "active_hash": "v2",
        "hash": "v2",
        "update_policy": "critical",
        "items": [
            item("item-1", "First milestone moved", 1, 10),
            item("item-2", "Second milestone", 2, 14),
            item("item-3", "Third milestone", 3, 21)
        ]
    ]
}

// createFromGuide starts a detached drain, so an explicit drain can lose the
// lock race and return with the operation still queued.
@MainActor
func drainUpgradeOperations(repo: TodoRepository, familyId: String) async throws {
    let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
    let deadline = Date().addingTimeInterval(15)
    while Date() < deadline {
        await repo.drainOperations(familyId: familyId)
        let queued = try await familyRef.collection("operations")
            .getDocuments(source: .server).documents
            .contains { $0.data()["state"] as? String == TodoMutationState.queued.rawValue }
        if !queued { return }
        try await Task.sleep(for: .milliseconds(100))
    }
    throw GuideUpgradeTimeout()
}

enum GuideDocumentFixture {
    static func write(guideId: String, fields: [String: Any]) async throws {
        try await request(method: "PATCH", guideId: guideId, body: ["fields": fields.mapValues(encode)])
    }

    static func delete(guideId: String) async throws {
        try await request(method: "DELETE", guideId: guideId, body: nil)
    }

    private static func request(method: String, guideId: String, body: [String: Any]?) async throws {
        let urlString = "\(EmulatorEndpoints.firestoreBaseURL)/v1/projects/\(EmulatorEndpoints.projectID)"
            + "/databases/(default)/documents/guides/\(guideId)"
        guard let url = URL(string: urlString) else { throw GuideUpgradeTimeout() }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer owner", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw GuideUpgradeTimeout()
        }
    }

    private static func encode(_ value: Any) -> [String: Any] {
        switch value {
        case let value as String: return ["stringValue": value]
        case let value as Int: return ["integerValue": String(value)]
        case let value as Bool: return ["booleanValue": value]
        case _ as NSNull: return ["nullValue": NSNull()]
        case let value as [String: String]: return ["mapValue": ["fields": value.mapValues(encode)]]
        case let value as [String: Int]: return ["mapValue": ["fields": value.mapValues(encode)]]
        case let value as [String: Any]: return ["mapValue": ["fields": value.mapValues(encode)]]
        case let value as [Any]: return ["arrayValue": ["values": value.map(encode)]]
        default: fatalError("unsupported guide fixture value")
        }
    }
}

struct GuideUpgradeTimeout: Error, CustomStringConvertible {
    let description = "Guide upgrade did not reach the expected state within 15 seconds"
}

struct GuideUpgradeEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping Guide upgrade integration tests"
}
