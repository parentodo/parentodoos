import Foundation
import Testing
import SwiftUI
@testable import Parentodo

@Suite("SharedComponents Render")
struct SharedComponentsRenderTests {
    @Test("BottomActionButton renders")
    @MainActor func bottomActionButton() {
        let view = BottomActionButton(title: "テスト", action: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("DualBottomButtons renders")
    @MainActor func dualBottomButtons() {
        let view = DualBottomButtons(backTitle: "Back", nextTitle: "Next", onBack: {}, onNext: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("SectionHeader renders")
    @MainActor func sectionHeader() {
        let view = SectionHeader(title: "テスト")
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("AvatarImageView renders mama style")
    @MainActor func avatarMama() {
        let view = AvatarImageView(style: .mama, size: 40)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("AvatarImageView renders papa style")
    @MainActor func avatarPapa() {
        let view = AvatarImageView(style: .papa, size: 40)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("AvatarImageView renders baby style")
    @MainActor func avatarBaby() {
        let view = AvatarImageView(style: .baby, size: 40)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("FeltDollAvatar renders all styles")
    @MainActor func feltDollAllStyles() {
        let styles: [FamilyMember.FamilyAvatarStyle] = [.mama, .papa, .baby, .toddlerBoy, .toddlerGirl]
        for style in styles {
            let view = FeltDollAvatar(style: style, size: 60)
            let image = RenderTestHelpers.render(view)
            #expect(image != nil)
        }
    }

    @Test("FeltDollIllustration renders all variants")
    @MainActor func feltDollIllustrationAllVariants() {
        let variants: [FeltDollIllustration.Variant] = [
            .singleBaby, .twins, .twoKids, .familyOnBook, .babyProfile
        ]
        for variant in variants {
            let view = FeltDollIllustration(variant: variant, height: 140)
            let image = RenderTestHelpers.render(view)
            #expect(image != nil)
        }
    }

    @Test("GuideImageView renders with SF Symbol fallback")
    @MainActor func guideImageView() {
        let guide = HardcodedData.guides.first!
        let view = GuideImageView(guide: guide, size: 56)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("IllustrationImageView renders with fallback")
    @MainActor func illustrationImageView() {
        let view = IllustrationImageView(
            assetName: "nonexistent",
            fallbackVariant: .singleBaby,
            height: 140
        )
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("SmilePath produces a non-empty path")
    @MainActor func smilePath() {
        let smile = SmilePath()
        let path = smile.path(in: CGRect(x: 0, y: 0, width: 20, height: 10))
        #expect(!path.isEmpty)
    }

    @Test("BookBaseShape produces a non-empty path")
    @MainActor func bookBaseShape() {
        let shape = BookBaseShape()
        let path = shape.path(in: CGRect(x: 0, y: 0, width: 160, height: 24))
        #expect(!path.isEmpty)
    }

    @Test("BookPageShape produces non-empty path for both sides")
    @MainActor func bookPageShape() {
        let rect = CGRect(x: 0, y: 0, width: 50, height: 62)
        let left = BookPageShape(isLeft: true).path(in: rect)
        let right = BookPageShape(isLeft: false).path(in: rect)
        #expect(!left.isEmpty)
        #expect(!right.isEmpty)
    }

}
