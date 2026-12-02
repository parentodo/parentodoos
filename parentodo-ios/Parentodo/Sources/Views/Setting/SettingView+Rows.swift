import SwiftUI

extension SettingView {
    func archiveMember(_ member: FamilyMemberInfo) async {
        guard let uid = appState.currentUserUID else { return }
        do {
            try await store.archiveMember(memberId: member.id, by: uid, reason: "memberArchived")
        } catch {
            lifecycleError = AppStrings.settings(
                "settings.member.archive_failed",
                defaultValue: "Failed to archive member."
            )
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "archiveMember"]))
        }
    }

    func restoreMember(_ member: FamilyMemberInfo) async {
        do {
            try await store.restoreMember(memberId: member.id, restoreTodos: true)
        } catch {
            lifecycleError = AppStrings.settings(
                "settings.member.restore_failed",
                defaultValue: "Failed to restore member."
            )
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "restoreMember"]))
        }
    }

    func updateBirthDate(_ member: FamilyMemberInfo, to date: Date) async {
        if let message = await viewModel?.updateBirthDate(member: member, to: date, store: store) {
            lifecycleError = message
        }
    }

    func unsubscribeGuide(_ recordID: String) async {
        do {
            try await store.guides?.unsubscribe(recordID: recordID)
        } catch {
            lifecycleError = AppStrings.settings(
                "settings.guide.remove_failed",
                defaultValue: "Failed to remove guide."
            )
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "unsubscribeGuide"]))
        }
    }

    func approveGuideUpgrade(_ recordID: String) async {
        do {
            try await store.guides?.approveUpgrade(recordID: recordID)
        } catch {
            lifecycleError = AppStrings.settings(
                "settings.guide.upgrade_failed",
                defaultValue: "Failed to approve guide upgrade."
            )
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "approveGuideUpgrade"]))
        }
    }
}
