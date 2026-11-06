import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - MockAuthRepository Protocol Conformance Tests


@Suite("TodoRepository Activity writer")
struct TodoRepositoryActivityWriterTests {
    @Test("Guide activity writer emits transition identity fields and retains legacy action wire value")
    func guideActivityWriterCompatibility() {
        let data = TodoRepository.guideActivityData(
            todoIDs: [],
            actorMemberId: "member-1",
            actorName: "Authenticated Member"
        )

        #expect(data["action"] as? String == ".subscriptionSubscribed")
        #expect(data["created_by"] as? String == "member-1")
        #expect(data["actor_member_id"] as? String == "member-1")
        #expect(data["actor_name"] as? String == "Authenticated Member")
        #expect((data["target_todo_ids"] as? [String])?.isEmpty == true)
        #expect((data["before_snapshot"] as? [Any])?.isEmpty == true)
        #expect((data["after_snapshot"] as? [Any])?.isEmpty == true)
    }

    @Test("Activity action reader accepts Round 5 member-anchor aliases")
    func memberAnchorActionCompatibility() {
        #expect(TodoActivityAction(rawValue: ".memberAnchorRecalculated") == .memberAnchorRecalculated)
        #expect(TodoActivityAction(rawValue: "memberAnchorRecalculated") == .memberAnchorRecalculated)
        #expect(TodoActivityAction.memberAnchorRecalculated.rawValue == ".memberAnchorRecalculated")
    }
}
