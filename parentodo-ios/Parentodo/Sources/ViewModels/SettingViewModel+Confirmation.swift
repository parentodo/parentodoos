import Foundation
extension SettingViewModel {
    var confirmationTitle: String {
        switch confirmationAction {
        case .logout:
            AppStrings.localized("settings.logout.title", defaultValue: "로그아웃")
        case .leaveFamily:
            AppStrings.localized("settings.member.leave", defaultValue: "가족 나가기")
        }
    }

    var confirmationMessage: String {
        switch confirmationAction {
        case .logout:
            AppStrings.localized(
                "settings.logout.confirm_message",
                defaultValue: "Are you sure you want to log out?"
            )
        case .leaveFamily:
            String(
                format: AppStrings.localized(
                    "settings.leave.confirm_pending",
                    defaultValue: "Leaving removes access to this family and its data. %@ Continue?"
                ),
                ""
            )
        }
    }
}
