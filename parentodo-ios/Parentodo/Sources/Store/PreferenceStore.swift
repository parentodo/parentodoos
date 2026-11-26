import Foundation

// MARK: - UserDefaults boundary

/// The single door for `UserDefaults` in the app. Raw key strings are the
/// persisted contract with shipped builds; `PreferenceStoreContractTests` pins them.
enum PreferenceStore {
    /// Email address that a magic-link sign-in is waiting on.
    static let pendingSignInEmailKey = "com.parentodo.pendingSignInEmail"
    /// Home section order; also the Settings period-order key.
    static let homeCategoryOrderKey = "home.categoryOrder"
    /// Home categories the user hid.
    static let hiddenHomeCategoriesKey = "home.hiddenCategories"
    /// DEBUG-only child birth date seeded from `--childBirthDate=`.
    static let debugChildBirthDateKey = "debug_childBirthDate"

    /// Every key that holds the signed-in user's data. Sign-out removes them.
    static let userDataKeys = [
        pendingSignInEmailKey, homeCategoryOrderKey, hiddenHomeCategoriesKey,
        debugChildBirthDateKey, accountDeletionReauthPendingKey, GuideEndedNoticeLog.storageKey
    ]

    static func eraseUserData(in defaults: UserDefaults = .standard) {
        for key in userDataKeys { defaults.removeObject(forKey: key) }
    }

    // MARK: - Data kept after a sign-out

    /// The uid whose data a sign-out kept on the device (r2 B3). Not in userDataKeys: it describes the data,
    /// so it outlives the user-data erase and is cleared explicitly.
    static let retainedDataUIDKey = "session.retainedDataUID"

    static func retainedDataUID(in defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: retainedDataUIDKey)
    }

    static func saveRetainedDataUID(_ uid: String, in defaults: UserDefaults = .standard) {
        defaults.set(uid, forKey: retainedDataUIDKey)
    }

    static func clearRetainedDataUID(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: retainedDataUIDKey)
    }

    // MARK: - Account deletion re-login

    /// Set while an emailed sign-in link is out for the re-login before an account deletion, so the
    /// returning link reopens the confirm screen instead of the "already signed in" notice.
    static let accountDeletionReauthPendingKey = "account.deletionReauthPending"

    static func accountDeletionReauthPending() -> Bool {
        UserDefaults.standard.bool(forKey: accountDeletionReauthPendingKey)
    }

    static func setAccountDeletionReauthPending(_ pending: Bool) {
        if pending {
            UserDefaults.standard.set(true, forKey: accountDeletionReauthPendingKey)
        } else {
            UserDefaults.standard.removeObject(forKey: accountDeletionReauthPendingKey)
        }
    }

    // MARK: - Pending sign-in email

    static func pendingSignInEmail() -> String? {
        UserDefaults.standard.string(forKey: pendingSignInEmailKey)
    }

    static func savePendingSignInEmail(_ email: String) {
        UserDefaults.standard.set(email, forKey: pendingSignInEmailKey)
    }

    static func clearPendingSignInEmail() {
        UserDefaults.standard.removeObject(forKey: pendingSignInEmailKey)
    }

    // MARK: - Home category order

    static func homeCategoryOrder() -> [String]? {
        UserDefaults.standard.stringArray(forKey: homeCategoryOrderKey)
    }

    static func saveHomeCategoryOrder(_ rawValues: [String]) {
        UserDefaults.standard.set(rawValues, forKey: homeCategoryOrderKey)
    }

    // MARK: - Hidden home categories

    static func hiddenHomeCategories() -> [String] {
        UserDefaults.standard.stringArray(forKey: hiddenHomeCategoriesKey) ?? []
    }

    static func saveHiddenHomeCategories(_ rawValues: [String]) {
        UserDefaults.standard.set(rawValues, forKey: hiddenHomeCategoriesKey)
    }

    // MARK: - Debug child birth date

    static func debugChildBirthDate() -> String? {
        UserDefaults.standard.string(forKey: debugChildBirthDateKey)
    }

    static func saveDebugChildBirthDate(_ value: String) {
        UserDefaults.standard.set(value, forKey: debugChildBirthDateKey)
    }

    static func clearDebugChildBirthDate() {
        UserDefaults.standard.removeObject(forKey: debugChildBirthDateKey)
    }
}
