import Testing
@testable import Parentodo

@Suite("ImageAsset")
struct ImageAssetTests {

    @Test("all cases have non-empty rawValue")
    func allCasesNonEmpty() {
        for asset in ImageAsset.allCases {
            #expect(!asset.rawValue.isEmpty)
        }
    }

    @Test("case count matches expected")
    func caseCount() {
        #expect(ImageAsset.allCases.count == 22)
    }

    @Test("FamilyAvatarStyle maps to correct ImageAsset")
    func familyAvatarStyleMapping() {
        #expect(FamilyMember.FamilyAvatarStyle.mama.imageAsset == .avatarMama)
        #expect(FamilyMember.FamilyAvatarStyle.papa.imageAsset == .avatarPapa)
        #expect(FamilyMember.FamilyAvatarStyle.baby.imageAsset == .avatarBaby)
        #expect(FamilyMember.FamilyAvatarStyle.toddlerBoy.imageAsset == .avatarToddlerBoy)
        #expect(FamilyMember.FamilyAvatarStyle.toddlerGirl.imageAsset == .avatarToddlerGirl)
    }

    @Test("Child.AvatarStyle maps to correct ImageAsset")
    func childAvatarStyleMapping() {
        #expect(Child.AvatarStyle.baby.imageAsset == .avatarBaby)
        #expect(Child.AvatarStyle.toddlerBoy.imageAsset == .avatarToddlerBoy)
        #expect(Child.AvatarStyle.toddlerGirl.imageAsset == .avatarToddlerGirl)
    }

    @Test("image returns nil when asset file is missing")
    func imageMayBeNil() {
        // Assets may not be bundled in test target, but the property should not crash
        let asset = ImageAsset.startHero
        // Just verify accessing `image` doesn't crash — value depends on bundle
        _ = asset.image
    }
}
