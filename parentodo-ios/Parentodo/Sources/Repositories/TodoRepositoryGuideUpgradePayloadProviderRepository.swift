import Foundation

@MainActor
enum TodoRepositoryGuideUpgradePayloadProvider {
    static var load: (String, Int) -> Guide? = { guideId, _ in
        GuideLoader.load(id: guideId)
    }
}
