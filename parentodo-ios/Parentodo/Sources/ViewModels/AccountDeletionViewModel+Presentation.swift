import Foundation

extension AccountDeletionViewModel {
    func points(for prediction: Prediction) -> [String] {
        let irreversible = AppStrings.settings(
            "settings.account_deletion.point.irreversible",
            defaultValue: "Your account and your sign-in are deleted. This cannot be undone."
        )
        let timing = AppStrings.settings(
            "settings.account_deletion.point.timing",
            defaultValue: "It usually takes a few seconds. Final cleanup finishes on our servers within an hour."
        )
        let crashReports = AppStrings.settings(
            "settings.account_deletion.point.crash_reports",
            defaultValue: "Crash reports may be kept for up to 90 days."
        )
        return [irreversible] + Self.familyPoint(for: prediction) + [timing, crashReports]
    }

    private static func familyPoint(for prediction: Prediction) -> [String] {
        switch prediction {
        case .noFamily:
            []
        case .shared:
            [AppStrings.settings(
                "settings.account_deletion.point.shared",
                defaultValue: "Your family keeps the Todos and your children's information. "
                    + "Todos assigned to you move to the family's archive. Your name is removed."
            )]
        case .lastParent:
            [AppStrings.settings(
                "settings.account_deletion.point.last_parent",
                defaultValue: "You are the only parent, so your whole family is deleted now: "
                    + "every Member, Todo and setting."
            )]
        }
    }

    static var reauthenticationFailedMessage: String {
        AppStrings.settings(
            "settings.account_deletion.reauth.failed",
            defaultValue: "We couldn't confirm it's you. Try again."
        )
    }

    static func message(for error: Error) -> String {
        switch error {
        case is AccountDeletionService.ReauthenticationFailed:
            reauthenticationFailedMessage
        case is AccountDeletionService.ReauthenticationRefused:
            AppStrings.settings(
                "settings.account_deletion.reauth.unavailable",
                defaultValue: "Log out, sign in again, and then delete your account within 5 minutes."
            )
        default:
            AppStrings.settings(
                "settings.account_deletion.failed",
                defaultValue: "Your account could not be deleted. Check your connection and try again."
            )
        }
    }
}
