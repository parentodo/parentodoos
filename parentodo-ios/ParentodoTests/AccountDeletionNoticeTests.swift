import Foundation
import Testing
@testable import Parentodo

@Suite("AccountDeletionNotice")
struct AccountDeletionNoticeTests {
    @Test("every state has its own message")
    func statesDiffer() {
        let messages = [AccountDeletionNotice.State.deleted, .finishingSoon, .alreadyRequested]
            .map { AccountDeletionNotice(state: $0).message }
        #expect(Set(messages).count == 3)
        #expect(messages.allSatisfy { !$0.isEmpty })
    }
}
