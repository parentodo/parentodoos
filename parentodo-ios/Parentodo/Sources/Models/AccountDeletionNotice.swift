import Foundation

/// What the server did with a family the deleted account was in (deleteAccount's `family_cases`).
enum AccountFamilyCase: String, CaseIterable, Equatable, Sendable {
    /// Another parent remains: the family and its Todos stay, the deleted parent's Member loses its name.
    case shared
    /// No other parent remains: the whole family is deleted.
    case lastParent
    /// The parent had already left this family.
    case formerMember
}

/// What the login screen tells a person whose account is deleted.
struct AccountDeletionNotice: Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// The server finished inside the request.
        case deleted
        /// The request is recorded and the server finishes it within the hour.
        case finishingSoon
        /// A sign-in or a launch found the deletion already requested, on this or another device.
        case alreadyRequested
    }

    let state: State
    var familyCases: [AccountFamilyCase] = []
    /// The server reported a family the confirm screen could not see, one in the other build's database.
    var includesUnpredictedFamily = false

    var message: String {
        let reported = AccountFamilyCase.allCases.filter(familyCases.contains).map(Self.line)
        let otherBuild = includesUnpredictedFamily ? [Self.otherBuildLine] : []
        return ([stateLine] + reported + otherBuild).joined(separator: "\n\n")
    }

    private var stateLine: String {
        switch state {
        case .deleted:
            AppStrings.settings(
                "settings.account_deletion.notice.deleted",
                defaultValue: "Your account and your sign-in were deleted."
            )
        case .finishingSoon:
            AppStrings.settings(
                "settings.account_deletion.notice.finishing",
                defaultValue: "Your account is being deleted. Final cleanup finishes on our servers within an hour."
            )
        case .alreadyRequested:
            AppStrings.settings(
                "settings.account_deletion.notice.already_requested",
                defaultValue: "This account was deleted, so you can't sign in to it."
            )
        }
    }

    private static func line(for familyCase: AccountFamilyCase) -> String {
        switch familyCase {
        case .shared:
            AppStrings.settings(
                "settings.account_deletion.notice.case.shared",
                defaultValue: "Your family keeps its Todos and your children's information. Your name was removed."
            )
        case .lastParent:
            AppStrings.settings(
                "settings.account_deletion.notice.case.last_parent",
                defaultValue: "You were the only parent, so your whole family was deleted: "
                    + "every Member, Todo and setting."
            )
        case .formerMember:
            AppStrings.settings(
                "settings.account_deletion.notice.case.former_member",
                defaultValue: "Your name was removed from the family you had left."
            )
        }
    }

    private static var otherBuildLine: String {
        AppStrings.settings(
            "settings.account_deletion.notice.other_build",
            defaultValue: "A family from another version of this app was included."
        )
    }
}

/// A sign-in or launch that found the account's deletion already requested. The session is signed out.
struct AccountDeletionRequested: LocalizedError {
    var errorDescription: String? { AccountDeletionNotice(state: .alreadyRequested).message }
}
