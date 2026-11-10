import Foundation
import Testing
@testable import Parentodo

/// Characterisation pins for `PreferenceStore`: the UserDefaults keys are the
/// persisted contract with shipped builds, so each raw string must stay verbatim.
@Suite("PreferenceStore contract")
struct PreferenceStoreContractTests {
    @Test("pending sign-in email key is pinned")
    func pendingSignInEmailKeyIsPinned() {
        #expect(PreferenceStore.pendingSignInEmailKey == "com.parentodo.pendingSignInEmail")
    }

    @Test("home category order key is pinned")
    @MainActor func homeCategoryOrderKeyIsPinned() {
        #expect(PreferenceStore.homeCategoryOrderKey == "home.categoryOrder")
        #expect(FamilyDataStore.homeCategoryOrderKey == "home.categoryOrder")
        #expect(SettingViewLayout.periodOrderKey == "home.categoryOrder")
    }

    @Test("hidden home categories key is pinned")
    @MainActor func hiddenHomeCategoriesKeyIsPinned() {
        #expect(PreferenceStore.hiddenHomeCategoriesKey == "home.hiddenCategories")
        #expect(FamilyDataStore.hiddenHomeCategoriesKey == "home.hiddenCategories")
    }

    @Test("debug child birth date key is pinned")
    func debugChildBirthDateKeyIsPinned() {
        #expect(PreferenceStore.debugChildBirthDateKey == "debug_childBirthDate")
    }

    @Test("accessors read and write the pinned keys")
    func accessorsUsePinnedKeys() {
        let defaults = UserDefaults.standard
        let originalOrder = defaults.stringArray(forKey: PreferenceStore.homeCategoryOrderKey)
        defer {
            if let originalOrder {
                defaults.set(originalOrder, forKey: PreferenceStore.homeCategoryOrderKey)
            } else {
                defaults.removeObject(forKey: PreferenceStore.homeCategoryOrderKey)
            }
        }

        PreferenceStore.saveHomeCategoryOrder(["morning", "evening"])

        #expect(defaults.stringArray(forKey: "home.categoryOrder") == ["morning", "evening"])
        #expect(PreferenceStore.homeCategoryOrder() == ["morning", "evening"])
    }
}
