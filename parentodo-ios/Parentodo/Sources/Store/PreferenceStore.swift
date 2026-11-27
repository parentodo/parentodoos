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

    // MARK: - Owner of the device's user data

    /// The uid whose data (Firestore cache and its unsynced writes, preferences) is on the device. It is
    /// written when a user signs in or a launch finds one signed in, before the token refresh can sign them
    /// out (r3 B4), and cleared by a sign-out that erases. Not in userDataKeys: it describes the data, so the
    /// user-data erase does not drop it.
    static let dataOwnerUIDKey = "session.dataOwnerUID"

    static func dataOwnerUID(in defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: dataOwnerUIDKey)
    }

    static func saveDataOwnerUID(_ uid: String, in defaults: UserDefaults = .standard) {
        defaults.set(uid, forKey: dataOwnerUIDKey)
    }

    static func clearDataOwnerUID(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: dataOwnerUIDKey)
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
