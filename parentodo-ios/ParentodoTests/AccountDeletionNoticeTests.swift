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

    @Test("the message says what happened to each family the server reported", arguments: AccountFamilyCase.allCases)
    func familyCaseIsNamed(familyCase: AccountFamilyCase) {
        let plain = AccountDeletionNotice(state: .deleted).message
        let withCase = AccountDeletionNotice(state: .deleted, familyCases: [familyCase]).message
        #expect(withCase.hasPrefix(plain))
        #expect(withCase.count > plain.count)
    }

    @Test("a family the confirm screen did not predict is called out")
    func unpredictedFamilyIsCalledOut() {
        let predicted = AccountDeletionNotice(state: .deleted, familyCases: [.lastParent, .shared])
        let unpredicted = AccountDeletionNotice(
            state: .deleted, familyCases: [.lastParent, .shared], includesUnpredictedFamily: true
        )
        #expect(unpredicted.message.count > predicted.message.count)
    }

    @Test("a repeated case is told once")
    func repeatedCaseIsToldOnce() {
        let once = AccountDeletionNotice(state: .deleted, familyCases: [.shared]).message
        let twice = AccountDeletionNotice(state: .deleted, familyCases: [.shared, .shared]).message
        #expect(once == twice)
    }
}
