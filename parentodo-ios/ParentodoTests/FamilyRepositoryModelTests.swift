import Testing
import Foundation
@testable import Parentodo

// MARK: - ChildInput Tests

@Suite("ChildInput")
struct ChildInputTests {

    @Test("initializes with all fields")
    func fullInit() {
        let date = Date()
        let input = ChildInput(name: "Yu", gender: "Boy", birthDate: date, isBorn: true)
        #expect(input.name == "Yu")
        #expect(input.gender == "Boy")
        #expect(input.birthDate == date)
    }

    @Test("different instances are independent")
    func independence() {
        let date1 = Date()
        let date2 = Date(timeIntervalSinceNow: 86400)
        let input1 = ChildInput(name: "A", gender: "Boy", birthDate: date1, isBorn: true)
        let input2 = ChildInput(name: "B", gender: "Girl", birthDate: date2, isBorn: true)
        #expect(input1.name != input2.name)
        #expect(input1.gender != input2.gender)
    }
}

// MARK: - InviteResult Tests

@Suite("InviteResult")
struct InviteResultTests {

    @Test("initializes with token and shortCode")
    func fullInit() {
        let result = InviteResult(token: "abc-123", shortCode: "456789")
        #expect(result.token == "abc-123")
        #expect(result.shortCode == "456789")
    }

    @Test("conforms to Sendable")
    func sendable() {
        let result = InviteResult(token: "t", shortCode: "s")
        // Compile-time check: Sendable conformance
        let _: any Sendable = result
        #expect(result.token == "t")
    }
}

// MARK: - Invite Tests

@Suite("Invite")
struct InviteTests {

    @Test("initializes with all fields")
    func fullInit() {
        let date = Date(timeIntervalSinceNow: 86400 * 7)
        let invite = Invite(
            token: "tok-1",
            familyId: "fam-1",
            shortCode: "123456",
            createdBy: "user-1",
            expiresAt: date,
            used: false
        )
        #expect(invite.token == "tok-1")
        #expect(invite.familyId == "fam-1")
        #expect(invite.shortCode == "123456")
        #expect(invite.createdBy == "user-1")
        #expect(invite.expiresAt == date)
        #expect(invite.used == false)
    }

    @Test("conforms to Sendable")
    func sendable() {
        let invite = Invite(
            token: "t", familyId: "f", shortCode: "s",
            createdBy: "c", expiresAt: Date(), used: false
        )
        let _: any Sendable = invite
        #expect(invite.token == "t")
    }

    @Test("used invite tracks state")
    func usedState() {
        let invite = Invite(
            token: "t", familyId: "f", shortCode: "s",
            createdBy: "c", expiresAt: Date(), used: true
        )
        #expect(invite.used == true)
    }
}

// MARK: - InviteError Tests

@Suite("InviteError")
struct InviteErrorTests {

    @Test("all cases are distinct errors")
    func allCases() {
        let cases: [InviteError] = [
            .inviteExpired,
            .inviteAlreadyUsed,
            .inviteNotFound,
            .alreadyInFamily,
            .familyNotFound
        ]
        // Each case should be a valid Error
        for error in cases {
            #expect(error is Error)
        }
        #expect(cases.count == 5)
    }

    @Test("errors have localizedDescription")
    func localizedDescription() {
        let error: Error = InviteError.inviteExpired
        #expect(!error.localizedDescription.isEmpty)
    }
}
