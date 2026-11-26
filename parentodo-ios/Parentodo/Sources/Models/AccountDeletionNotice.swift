import Foundation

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

    var message: String {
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
}

/// A sign-in or launch that found the account's deletion already requested. The session is signed out.
struct AccountDeletionRequested: LocalizedError {
    var errorDescription: String? { AccountDeletionNotice(state: .alreadyRequested).message }
}
