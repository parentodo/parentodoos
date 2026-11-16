import Foundation
extension SettingViewModel {
    var confirmationTitle: String {
        switch confirmationAction {
        case .logout:
            AppStrings.settings("settings.logout.title", defaultValue: "로그아웃")
        case .leaveFamily:
            AppStrings.settings("settings.member.leave", defaultValue: "가족 나가기")
        }
    }

    var confirmationMessage: String {
        switch confirmationAction {
        case .logout:
            AppStrings.settings("settings.logout.confirm_message", defaultValue: "Are you sure you want to log out?")
        case .leaveFamily:
            // The %@ slot (pending-item notice) has no content yet; drop it with its space.
            AppStrings.settings(
                "settings.leave.confirm_pending",
                defaultValue: "Leaving removes access to this family and its data. %@ Continue?"
            )
            .replacingOccurrences(of: "%@ ", with: "")
        }
    }
}
