import Foundation
import Testing
@testable import Parentodo

/// The GuideService entry points that the old ViewModels computed: add count, subscription
/// summaries, notices, the onboarding completion condition and onboarding matching.
@Suite("GuideService", .serialized)
@MainActor
struct GuideServiceTests {

    @Test("add reports the same created count as the preview")
    func addReportsThePreviewCount() async throws {
        let repo = MockTodoRepository()
        let child = GuideServiceFixtures.child("child-1", birthDate: GuideServiceFixtures.now)
        let guide = GuideServiceFixtures.guide()
        let store = GuideServiceFixtures.makeStore(
            repo: repo,
            members: [GuideServiceFixtures.parent(), child],
            guides: [guide],
            familyId: "family-1",
            userId: GuideServiceFixtures.parentUserID
        )
        let service = try #require(store.guides)
        let preview = try #require(service.preview(
            guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil
        ))

        let results = try await service.add(
            guideId: guide.id, for: [child.id], entryYearAdjust: 0, pickedBirthDate: nil
        )

        #expect(results.map(\.createdCount) == [preview.futureItemCount])
        #expect(repo.createTodosCalled)
        #expect(repo.capturedGuideMemberPairs.map { $0.memberId } == [child.id])
    }

    @Test("preview and add use the same injected calendar day")
    func previewAndAddAgreeUnderInjectedCalendar() async throws {
        let instant = GuideServiceFixtures.instant(year: 2014, month: 1, day: 1, hour: 4, timeZone: .gmt)
        let calendars = [
            GuideServiceFixtures.calendar(in: "Asia/Tokyo"),
            GuideServiceFixtures.calendar(in: "America/Los_Angeles"),
        ]
        var days: Set<String> = []

        for calendar in calendars {
            let repo = MockTodoRepository()
            let child = GuideServiceFixtures.child("child-1", birthDate: instant)
            let guide = GuideServiceFixtures.guide(items: [
                GuideServiceFixtures.item(id: "next-day", startDay: 1, lengthDays: 0, sortOrder: 1)
            ])
            let store = GuideServiceFixtures.makeStore(
                repo: repo,
                members: [GuideServiceFixtures.parent(), child],
                guides: [guide],
                calendar: { calendar },
                familyId: "family-1",
                userId: GuideServiceFixtures.parentUserID,
                now: instant
            )
            let service = try #require(store.guides)
            let preview = try #require(service.preview(
                guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil
            ))
            let results = try await service.add(
                guideId: guide.id, for: [child.id], entryYearAdjust: 0, pickedBirthDate: nil
            )

            #expect(service.todayCivilDate == instant.isoDateString(in: calendar.timeZone))
            #expect(results.map(\.createdCount) == [preview.futureItemCount])
            days.insert(service.todayCivilDate)
        }
        #expect(days == ["2014-01-01", "2013-12-31"])
    }

    @Test("subscribed summaries match the old New Edit display items")
    func subscribedMatchesLegacyDisplayItems() throws {
        let guide = GuideServiceFixtures.guide()
        let record = GuideServiceFixtures.record(
            id: "record-1", sourceGuideId: guide.id, memberIds: ["child-1", "child-2"]
        )
        let store = GuideServiceFixtures.makeStore(
            members: [GuideServiceFixtures.parent()], guides: [guide], activeGuides: [record]
        )
        let summary = try #require(store.guides?.subscribed.first)

        #expect(summary.id == record.id)
        #expect(summary.guideId == record.sourceGuideId)
        #expect(summary.title == guide.displayTitle)
        #expect(summary.icon == guide.icon)
        #expect(summary.subjectMemberIds == ["child-1", "child-2"])
        #expect(!summary.isUnsubscribed)
        #expect(summary.pendingUpgradeTo == nil)
    }

    @Test("presentation rows hide unsubscribed records and name each subject")
    func presentationRowsMatchLegacySettingsRows() throws {
        let guide = GuideServiceFixtures.guide()
        let child = GuideServiceFixtures.child("child-1", birthDate: GuideServiceFixtures.now)
        let active = GuideServiceFixtures.record(
            id: "record-active", sourceGuideId: guide.id, memberIds: [child.id], pendingUpgradeTo: 2
        )
        let ended = GuideServiceFixtures.record(
            id: "record-ended", sourceGuideId: guide.id, memberIds: [child.id],
            unsubscribedAt: GuideServiceFixtures.now
        )
        let missing = GuideServiceFixtures.record(
            id: "record-missing", sourceGuideId: "unknown", memberIds: []
        )
        let store = GuideServiceFixtures.makeStore(
            members: [GuideServiceFixtures.parent(), child],
            guides: [guide],
            activeGuides: [active, ended, missing]
        )
        let rows = try #require(store.guides?.presentationRows())

        #expect(rows.map(\.id) == ["record-active", "record-missing"])
        #expect(rows[0].title == guide.displayTitle)
        #expect(rows[0].subjectSummary.contains(child.name))
        #expect(rows[0].hasPendingUpgrade)
        #expect(rows[1].title == AppStrings.settings(
            "settings.guide.unavailable", defaultValue: "Unavailable Guide"
        ))
        #expect(rows[1].icon == "📌")
    }

    @Test("the month range takes the latest end among pending Todos of that Guide")
    func monthRangeMatchesLegacyMaxWindowEnd() throws {
        let store = GuideServiceFixtures.makeStore(members: [GuideServiceFixtures.parent()])
        store.todos = [
            GuideServiceFixtures.todo(
                id: "pending-late", guideId: "record-1", windowEnd: "2026-12-15", status: .pending
            ),
            GuideServiceFixtures.todo(
                id: "pending-early", guideId: "record-1", windowEnd: "2026-07-01", status: .pending
            ),
            GuideServiceFixtures.todo(
                id: "done-later", guideId: "record-1", windowEnd: "2027-01-31", status: .done
            ),
            GuideServiceFixtures.todo(
                id: "other-guide", guideId: "record-2", windowEnd: "2027-06-01", status: .pending
            ),
        ]

        #expect(store.guides?.maxActiveWindowEnd(for: "record-1") == "2026-12-15")
        #expect(store.guides?.maxActiveWindowEnd(for: "record-2") == "2027-06-01")
        #expect(store.guides?.maxActiveWindowEnd(for: "record-3") == nil)
    }

    @Test("an upgrade notice outranks an add that created nothing")
    func noticePrefersUpgrade() throws {
        let store = GuideServiceFixtures.makeStore(
            members: [GuideServiceFixtures.parent()], familyId: "family-notice"
        )
        let log = GuideEndedNoticeLog(defaults: UserDefaults(suiteName: "GuideServiceTests-\(UUID())")!)
        store.guideEndedNotices = log
        let ended = GuideEndedNotice(familyId: "family-notice", guideId: "g", guideTitle: "Guide")
        log.record(ended)
        store.guideUpgradeNotice = "upgrade copy"

        let service = try #require(store.guides)
        #expect(service.notice == .upgrade("upgrade copy"))
        service.dismiss(.upgrade("upgrade copy"))
        #expect(store.guideUpgradeNotice == nil)
        #expect(service.notice == .addedNothing(ended))
        service.dismiss(.addedNothing(ended))
        #expect(service.notice == nil)
    }

    @Test("the onboarding completion condition lives in OnboardingState")
    func completionConditionLivesInState() {
        let state = OnboardingState()
        #expect(!state.guideSelectionComplete)
        #expect(state.selectedGuideCount == 0)

        state.toggleGuide("guide-a")
        #expect(state.isGuideSelected("guide-a"))
        #expect(state.selectedGuideCount == 1)
        #expect(state.guideSelectionComplete)

        state.toggleGuide("guide-a")
        #expect(!state.guideSelectionComplete)
    }

    @Test("addForOnboarding matches each Guide to the children whose status it anchors on")
    func addForOnboardingMatchesLegacyPairs() async throws {
        let repo = MockTodoRepository()
        let born = GuideServiceFixtures.child("born-child", birthDate: GuideServiceFixtures.now, isBorn: true)
        let unborn = GuideServiceFixtures.child("unborn-child", birthDate: GuideServiceFixtures.now, isBorn: false)
        let bornGuide = GuideServiceFixtures.guide(id: "born-guide", anchorType: .birthDate)
        let dueGuide = GuideServiceFixtures.guide(id: "due-guide", anchorType: .dueDate)
        let weddingGuide = GuideServiceFixtures.guide(id: "wedding-guide", anchorType: .weddingDate)
        let store = GuideServiceFixtures.makeStore(
            repo: repo,
            members: [GuideServiceFixtures.parent()],
            guides: [bornGuide, dueGuide, weddingGuide],
            familyId: "family-1",
            userId: GuideServiceFixtures.parentUserID
        )
        let service = try #require(store.guides)
        let children = [
            RegisteredChild(memberId: born.id, birthDate: GuideServiceFixtures.now, isBorn: true),
            RegisteredChild(memberId: unborn.id, birthDate: GuideServiceFixtures.now, isBorn: false),
        ]

        let results = try await service.addForOnboarding(
            [bornGuide.id, dueGuide.id, weddingGuide.id],
            children: children
        )

        let created = repo.capturedGuideMemberPairs.map { "\($0.guideId)|\($0.memberId)" }
        #expect(created == ["born-guide|born-child", "due-guide|unborn-child"])
        #expect(results.count == 2)
    }
}
