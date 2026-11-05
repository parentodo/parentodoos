import SwiftUI
import UIKit

// MARK: - Image Asset Catalog

enum ImageAsset: String, CaseIterable {
    // Avatars
    case avatarBaby = "avatar_baby"
    case avatarMama = "avatar_mama"
    case avatarPapa = "avatar_papa"
    case avatarToddlerBoy = "avatar_toddler_boy"
    case avatarToddlerGirl = "avatar_toddler_girl"

    // Start / Splash
    case startHero = "start_hero"

    // Child count selection cards
    case childSingle = "child_single"
    case childTwins = "child_twins"
    case childTwoKids = "child_two_kids"

    // Todo set illustrations
    case todosetPrenatal = "todoset_prenatal"
    case todosetBirthPrep = "todoset_birth_prep"
    case todosetPostpartum = "todoset_postpartum"
    case todosetAdmin = "todoset_admin"
    case todosetDiet = "todoset_diet"
    case todosetMilestones = "todoset_milestones"
    case todosetVaccination = "todoset_vaccination"
    case todosetBabyFood = "todoset_baby_food"
    case todosetBabyItems = "todoset_baby_items"
    case todosetGrowth = "todoset_growth"
    case todosetElementary = "todoset_elementary"
    case todosetSchoolEvents = "todoset_school_events"

    // Banner
    case adBanner = "ad_banner"

    var image: Image? {
        guard let uiImage = UIImage(named: rawValue) else { return nil }
        return Image(uiImage: uiImage)
    }
}

// MARK: - FamilyAvatarStyle → ImageAsset Mapping

extension FamilyMember.FamilyAvatarStyle {
    var imageAsset: ImageAsset {
        switch self {
        case .mama: return .avatarMama
        case .papa: return .avatarPapa
        case .baby: return .avatarBaby
        case .toddlerBoy: return .avatarToddlerBoy
        case .toddlerGirl: return .avatarToddlerGirl
        }
    }
}

// MARK: - Child.AvatarStyle → ImageAsset Mapping

extension Child.AvatarStyle {
    var imageAsset: ImageAsset {
        switch self {
        case .baby: return .avatarBaby
        case .toddlerBoy: return .avatarToddlerBoy
        case .toddlerGirl: return .avatarToddlerGirl
        }
    }
}
