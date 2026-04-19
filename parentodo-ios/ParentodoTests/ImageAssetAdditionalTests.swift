import Testing
@testable import Parentodo

@Suite("ImageAsset Additional")
struct ImageAssetAdditionalTests {

    @Test("all rawValues are unique")
    func uniqueRawValues() {
        let rawValues = ImageAsset.allCases.map(\.rawValue)
        let unique = Set(rawValues)
        #expect(rawValues.count == unique.count)
    }

    @Test("avatar assets start with 'avatar_'")
    func avatarPrefix() {
        let avatarAssets: [ImageAsset] = [
            .avatarBaby, .avatarMama, .avatarPapa, .avatarToddlerBoy, .avatarToddlerGirl
        ]
        for asset in avatarAssets {
            #expect(asset.rawValue.hasPrefix("avatar_"), "\(asset.rawValue) should start with avatar_")
        }
    }

    @Test("todoset assets start with 'todoset_'")
    func todosetPrefix() {
        let todosetAssets: [ImageAsset] = [
            .todosetPrenatal, .todosetBirthPrep, .todosetPostpartum, .todosetAdmin,
            .todosetDiet, .todosetMilestones, .todosetVaccination, .todosetBabyFood,
            .todosetBabyItems, .todosetGrowth, .todosetElementary, .todosetSchoolEvents
        ]
        for asset in todosetAssets {
            #expect(asset.rawValue.hasPrefix("todoset_"), "\(asset.rawValue) should start with todoset_")
        }
    }

    @Test("child count assets start with 'child_'")
    func childPrefix() {
        let childAssets: [ImageAsset] = [.childSingle, .childTwins, .childTwoKids]
        for asset in childAssets {
            #expect(asset.rawValue.hasPrefix("child_"), "\(asset.rawValue) should start with child_")
        }
    }

    @Test("image property does not crash for any case")
    func imageDoesNotCrash() {
        for asset in ImageAsset.allCases {
            _ = asset.image // Should not crash, may return nil in test bundle
        }
    }

    @Test("ImageAsset can be initialized from rawValue")
    func initFromRawValue() {
        for asset in ImageAsset.allCases {
            let reconstructed = ImageAsset(rawValue: asset.rawValue)
            #expect(reconstructed == asset)
        }
    }

    @Test("invalid rawValue returns nil")
    func invalidRawValue() {
        let invalid = ImageAsset(rawValue: "nonexistent_asset")
        #expect(invalid == nil)
    }

    @Test("FamilyAvatarStyle covers all 5 styles")
    func allAvatarStyles() {
        let styles: [FamilyMember.FamilyAvatarStyle] = [
            .mama, .papa, .baby, .toddlerBoy, .toddlerGirl
        ]
        let assets = styles.map(\.imageAsset)
        let unique = Set(assets.map(\.rawValue))
        #expect(unique.count == 5)
    }

    @Test("Child.AvatarStyle covers all 3 styles")
    func allChildStyles() {
        let styles: [Child.AvatarStyle] = [.baby, .toddlerBoy, .toddlerGirl]
        let assets = styles.map(\.imageAsset)
        let unique = Set(assets.map(\.rawValue))
        #expect(unique.count == 3)
    }

    @Test("FamilyAvatarStyle and Child.AvatarStyle share correct mappings")
    func sharedMappings() {
        #expect(FamilyMember.FamilyAvatarStyle.baby.imageAsset == Child.AvatarStyle.baby.imageAsset)
        #expect(FamilyMember.FamilyAvatarStyle.toddlerBoy.imageAsset == Child.AvatarStyle.toddlerBoy.imageAsset)
        #expect(FamilyMember.FamilyAvatarStyle.toddlerGirl.imageAsset == Child.AvatarStyle.toddlerGirl.imageAsset)
    }
}
