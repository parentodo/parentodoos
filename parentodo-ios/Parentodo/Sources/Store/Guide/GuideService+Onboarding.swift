import Foundation

extension GuideService {
    // MARK: - Onboarding

    /// Adds each selected Guide to every registered child whose anchor type it matches.
    /// The matching and anchor resolution that used to live in `OnboardingFlowViewModel` are here.
    func addForOnboarding(_ guideIds: Set<String>, children: [RegisteredChild]) async throws -> [GuideAddResult] {
        let selected = store.availableGuides.filter { guideIds.contains($0.id) }
        var results: [GuideAddResult] = []
        for guide in selected {
            for child in children where guideMatches(guide, child) {
                let anchor = ScheduleResolver.resolveAnchorDate(
                    anchorType: guide.anchorType,
                    birthDate: child.birthDate,
                    isBorn: child.isBorn,
                    schoolSystem: guide.schoolSystem
                )
                try await store.createFromGuide(guide: guide, memberId: child.memberId, anchorDate: anchor)
                let createdCount = GuideCreationItems.unended(
                    guide,
                    anchorDate: anchor,
                    today: todayCivilDate,
                    timeZone: store.calendar().timeZone
                ).items.count
                results.append(GuideAddResult(createdCount: createdCount))
            }
        }
        return results
    }

    private func guideMatches(_ guide: Guide, _ child: RegisteredChild) -> Bool {
        switch guide.anchorType {
        case .dueDate:
            return !child.isBorn
        case .birthDate, .schoolEntryDate:
            return child.isBorn
        case .weddingDate:
            return false
        }
    }
}
