import Foundation

extension FamilyDataStore {
    /// The Guide name a Todo shows: its subscription names the source Guide, which carries the display title (U18).
    func guideName(for todo: Todo) -> String? {
        guard let guideId = todo.guideId,
              let record = activeGuides.first(where: { $0.id == guideId }),
              let guide = availableGuides.first(where: { $0.id == record.sourceGuideId }) else {
            return nil
        }
        return guide.displayTitle
    }
}
