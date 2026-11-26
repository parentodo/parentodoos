import Foundation
import Testing
@testable import Parentodo

@Suite("Device user data")
@MainActor
struct DeviceUserDataTests {
    @Test("erasing removes every key that holds the signed-in user's data and keeps the rest")
    func eraseRemovesUserKeys() throws {
        let suite = "DeviceUserDataTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let userKeys = [
            "com.parentodo.pendingSignInEmail",
            "home.categoryOrder",
            "home.hiddenCategories",
            "debug_childBirthDate",
            "guide_ended_notices",
            "account.deletionReauthPending"
        ]
        for key in userKeys { defaults.set("value", forKey: key) }
        defaults.set("kept", forKey: "unrelated.device.setting")

        PreferenceStore.eraseUserData(in: defaults)

        for key in userKeys {
            #expect(defaults.object(forKey: key) == nil, "\(key) must be erased")
        }
        #expect(defaults.string(forKey: "unrelated.device.setting") == "kept")
    }

    @Test("the erased keys are exactly the user keys PreferenceStore and the notice log own")
    func userDataKeysAreListed() {
        #expect(Set(PreferenceStore.userDataKeys) == [
            PreferenceStore.pendingSignInEmailKey,
            PreferenceStore.homeCategoryOrderKey,
            PreferenceStore.hiddenHomeCategoriesKey,
            PreferenceStore.debugChildBirthDateKey,
            PreferenceStore.accountDeletionReauthPendingKey,
            GuideEndedNoticeLog.storageKey
        ])
    }

    @Test("erasing the notice log drops the notices already in memory")
    func eraseNoticeLog() throws {
        let suite = "DeviceUserDataTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let log = GuideEndedNoticeLog(defaults: defaults)
        log.record(GuideEndedNotice(familyId: "family", guideId: "guide", guideTitle: "Guide"))
        #expect(!log.notices.isEmpty)

        log.eraseAll()

        #expect(log.notices.isEmpty)
        #expect(defaults.object(forKey: GuideEndedNoticeLog.storageKey) == nil)
    }

    @Test("erasing the habit streak file removes it, and a missing file is not an error")
    func eraseHabitStreakFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("habit-\(UUID().uuidString).json")
        try Data("{}".utf8).write(to: url)

        RescheduleCoordinator.eraseHabitStreaksFile(at: url)
        RescheduleCoordinator.eraseHabitStreaksFile(at: url)

        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
