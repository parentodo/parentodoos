import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

/// A Guide add the drain refuses tells the parent who added it, at once or at the next launch.
@Suite("Guide create refusal notice (emulator)", .serialized, .tags(.integration), .todoCreatorScan, .timeLimit(.minutes(10)))
struct GuideCreateRefusalNoticeIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw GuideCreateRefusalNoticeEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("GR-05: a re-add with another anchor is rejected and leaves a notice for the family")
    @MainActor
    func reAddWithOtherAnchorLeavesNotice() async throws {
        let setup = try await RefusalDrainSetup.make(prefix: "guide-refusal-anchor")
        defer { setup.tearDown() }
        try await setup.add(anchorDate: RefusalDrainSetup.anchorDate)
        #expect(setup.notices.pending(familyId: setup.familyId) == nil)

        try await setup.add(anchorDate: RefusalDrainSetup.otherAnchorDate)

        #expect(try await setup.operationStates() == ["acknowledged", "rejected"])
        #expect(try await setup.operationErrorCodes() == ["invalid_request"])
        let notice = try #require(setup.notices.pending(familyId: setup.familyId))
        #expect(notice.guideId == setup.guide.id)
        #expect(notice.outcome == .refused(.anchorMismatch))
    }

    @Test("an all-ended re-add with another anchor sent late is refused, not settled as all-ended")
    @MainActor
    func lateAllEndedReAddWithOtherAnchorIsRefused() async throws {
        let setup = try await RefusalDrainSetup.make(prefix: "guide-refusal-ended")
        defer { setup.tearDown() }
        try await setup.add(anchorDate: RefusalDrainSetup.anchorDate)

        try await setup.add(anchorDate: RefusalDrainSetup.otherAnchorDate, sentOn: RefusalDrainSetup.lateSendDate)

        #expect(try await setup.operationStates() == ["acknowledged", "rejected"])
        #expect(try await setup.operationErrorCodes() == ["invalid_request"])
        #expect(setup.notices.notices.count == 1)
        let notice = try #require(setup.notices.pending(familyId: setup.familyId))
        #expect(notice.guideId == setup.guide.id)
        #expect(notice.outcome == .refused(.anchorMismatch))
    }
}

@MainActor
private struct RefusalDrainSetup {
    static let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)
    static let otherAnchorDate = anchorDate.addingTimeInterval(86_400)
    /// Every item of the re-add (anchor + 1, last window ends anchor + 36) has ended by then.
    static let lateSendDate = anchorDate.addingTimeInterval(60 * 86_400)

    let fixture: AuthenticatedFamilyFixture
    let familyId: String
    let parentId: String
    let childId: String
    let guide: Guide
    let repo: TodoRepository
    let noticeSuite: String

    var notices: GuideEndedNoticeLog { repo.guideEndedNotices }
    var familyRef: DocumentReference { UserRepository.firestoreDB.collection("family").document(familyId) }
    var subscriptionId: String { "\(guide.id)__\(childId)" }

    static func make(prefix: String) async throws -> Self {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: prefix, includeChild: true)
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)
        let repo = TodoRepository()
        let noticeSuite = "guide-refusal-notice-\(UUID().uuidString)"
        repo.guideEndedNotices = GuideEndedNoticeLog(defaults: try #require(UserDefaults(suiteName: noticeSuite)))
        return Self(
            fixture: fixture,
            familyId: fixture.familyId,
            parentId: fixture.parentMemberId,
            childId: try #require(fixture.childMemberIds.first),
            guide: refusalGuide(id: "\(prefix)-\(suffix)"),
            repo: repo,
            noticeSuite: noticeSuite
        )
    }

    func tearDown() {
        fixture.signOut()
        UserDefaults.standard.removePersistentDomain(forName: noticeSuite)
    }

    /// Queues while the drain is held, then sends on `sentOn` and waits for that send to finish.
    func add(anchorDate: Date, sentOn: Date = Self.anchorDate) async throws {
        #expect(repo.beginOperationDrain(familyId: familyId))
        _ = try await repo.queueGuideCreate(
            familyId: familyId, guide: guide, memberId: childId, anchorDate: anchorDate, actorMemberId: parentId
        )
        repo.finishOperationDrain(familyId: familyId)
        repo.operationDrainFamilies = []
        repo.operationDrainClock = { sentOn }
        await repo.drainOperations(familyId: familyId)
    }

    func operationStates() async throws -> [String] {
        try await guideCreateOperations().compactMap { $0["state"] as? String }.sorted()
    }

    func operationErrorCodes() async throws -> [String] {
        try await guideCreateOperations().compactMap { $0["last_error_code"] as? String }.sorted()
    }

    private func guideCreateOperations() async throws -> [[String: Any]] {
        try await familyRef.collection("operations").getDocuments(source: .server).documents
            .map { $0.data() }
            .filter {
                $0["type"] as? String == "guideCreate"
                    && ($0["payload"] as? [String: Any])?["subscription_id"] as? String == subscriptionId
            }
    }
}

private func refusalGuide(id: String) -> Guide {
    func item(_ number: Int, distanceDays: Int) -> GuideItem {
        GuideItem(
            id: "item-\(number)",
            title: "Milestone \(number)",
            scheduleRule: ScheduleRule(
                distance: DateComponents(day: distanceDays),
                windowDuration: .components(DateComponents(day: 7))
            ),
            sortOrder: number,
            taskType: nil
        )
    }
    return Guide(
        id: id, anchorType: .birthDate, schoolSystem: nil, title: "Refusal guide", subtitle: "Integration",
        icon: "calendar", items: [item(1, distanceDays: 1), item(2, distanceDays: 14), item(3, distanceDays: 28)]
    )
}

private struct GuideCreateRefusalNoticeEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable, skipping Guide create refusal notice integration tests"
}
