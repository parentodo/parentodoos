import Foundation
import Testing
@testable import Parentodo

/// A Guide add that created no Todo tells the parent why: every item had ended (S-6), the drain
/// refused it (GR-05 anchor mismatch, GR-10 date range), or the server rejected it.
@Suite("Guide add notice", .serialized) @MainActor
struct GuideAddNoticeTests {
    private static let refusedAnchor = GuideEndedNotice(
        familyId: "family-1", guideId: "guide-1", guideTitle: "Newborn checkups", outcome: .refused(.anchorMismatch)
    )

    @Test("a drain refusal maps to its reason, and any other rejection to its error code")
    func rejectionMapsToOutcome() {
        #expect(TodoRepository.guideAddOutcome(rejectedBy: TodoLifecycleAPIError.invalidRequest("anchor_mismatch"))
            == .refused(.anchorMismatch))
        #expect(TodoRepository.guideAddOutcome(rejectedBy: TodoLifecycleAPIError.invalidRequest("date_out_of_range"))
            == .refused(.dateOutOfRange))
        #expect(TodoRepository.guideAddOutcome(rejectedBy: TodoLifecycleAPIError.permissionDenied)
            == .rejected(.permissionDenied))
        #expect(TodoRepository.guideAddOutcome(rejectedBy: TodoLifecycleAPIError.invalidRequest("bad payload"))
            == .rejected(.invalidRequest))
    }

    @Test("each refusal names the Guide and says why it was not added")
    func refusalMessagesNameTheGuide() {
        let outOfRange = GuideEndedNotice(
            familyId: "family-1", guideId: "guide-1", guideTitle: "Newborn checkups", outcome: .refused(.dateOutOfRange)
        )

        #expect(Self.refusedAnchor.title == "Guide Not Added")
        #expect(Self.refusedAnchor.message
            == "“Newborn checkups” was not added because it was already added for this child with a different date.")
        #expect(outOfRange.title == "Guide Not Added")
        #expect(outOfRange.message == "“Newborn checkups” was not added because its dates fall outside 1900–2100.")
    }

    @Test("a server rejection reads as a failed Guide add with its reason")
    func rejectionUsesGuideFailureCopy() {
        let notice = GuideEndedNotice(
            familyId: "family-1",
            guideId: "guide-1",
            guideTitle: "Newborn checkups",
            outcome: .rejected(.permissionDenied)
        )

        #expect(notice.title == "Guide Not Added")
        #expect(notice.message == "The Guide was not added because permission was denied.")
    }

    @Test("an all-ended add keeps the S-6 title and message")
    func itemsEndedKeepsItsCopy() {
        let notice = GuideEndedNotice(familyId: "family-1", guideId: "guide-1", guideTitle: "Newborn checkups")

        #expect(notice.outcome == .itemsEnded)
        #expect(notice.title == "No Todos Added")
        #expect(notice.message == "All items in “Newborn checkups” have already ended, so no Todos were added.")
    }

    @Test("the refusal copy ships in every app language")
    func refusalCopyShipsInEveryLanguage() throws {
        let missing = "__missing__"
        let keys = [
            "home.alert.guide_add_refused.title",
            "home.alert.guide_add_refused.anchor_mismatch",
            "home.alert.guide_add_refused.date_out_of_range"
        ]
        for key in keys {
            for language in ["en", "ja", "ko"] {
                let languageBundle = Bundle.main.path(forResource: language, ofType: "lproj")
                    .flatMap { Bundle(path: $0) }
                let bundle = try #require(language == "en" ? languageBundle ?? .main : languageBundle)
                let value = bundle.localizedString(forKey: key, value: missing, table: "Home")
                #expect(value != missing, "\(key) missing in \(language)")
            }
        }
    }

    @Test("a notice stored before outcomes existed still loads as all-ended")
    func oldFormatDecodesAsItemsEnded() throws {
        let defaults = try Self.isolatedDefaults()
        let stored = #"[{"familyId":"family-1","guideId":"guide-1","guideTitle":"Newborn checkups"}]"#
        defaults.set(Data(stored.utf8), forKey: "guide_ended_notices")

        #expect(GuideEndedNoticeLog(defaults: defaults).pending(familyId: "family-1")
            == GuideEndedNotice(familyId: "family-1", guideId: "guide-1", guideTitle: "Newborn checkups"))
    }

    @Test("a pending all-ended notice does not hide a refusal of the same Guide")
    func itemsEndedAndRefusalAreTwoNotices() throws {
        let log = GuideEndedNoticeLog(defaults: try Self.isolatedDefaults())
        let ended = GuideEndedNotice(familyId: "family-1", guideId: "guide-1", guideTitle: "Newborn checkups")

        log.record(ended)
        log.record(Self.refusedAnchor)
        log.record(Self.refusedAnchor)

        #expect(log.notices == [ended, Self.refusedAnchor])
    }

    @Test("a refusal survives a relaunch and is gone after it is dismissed")
    func refusalSurvivesRelaunch() throws {
        let defaults = try Self.isolatedDefaults()

        GuideEndedNoticeLog(defaults: defaults).record(Self.refusedAnchor)
        let relaunched = GuideEndedNoticeLog(defaults: defaults)

        #expect(relaunched.pending(familyId: "family-1") == Self.refusedAnchor)
        relaunched.dismiss(Self.refusedAnchor)
        #expect(GuideEndedNoticeLog(defaults: defaults).pending(familyId: "family-1") == nil)
    }

    @Test("Home reads a recorded refusal from the store with its own title and message")
    func storeShowsRefusal() throws {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        store.guideEndedNotices = GuideEndedNoticeLog(defaults: try Self.isolatedDefaults())
        store.familyId = "family-1"

        store.guideEndedNotices.record(Self.refusedAnchor)

        let notice = try #require(store.guideEndedNotice)
        #expect(notice.title == "Guide Not Added")
        #expect(notice.message == Self.refusedAnchor.message)
        store.dismissGuideEndedNotice()
        #expect(store.guideEndedNotice == nil)
    }

    private static func isolatedDefaults() throws -> UserDefaults {
        let suite = "guide-add-notice-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}
