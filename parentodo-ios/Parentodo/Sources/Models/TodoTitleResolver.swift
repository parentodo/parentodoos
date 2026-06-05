import Foundation

/// Produces the display title for a Todo without changing the stored snapshot.
/// Stored `todo.title` remains canonical for audit/offline/history.
enum TodoTitleResolver {
    static func displayTitle(
        for todo: Todo,
        guides: [Guide],
        locale: Locale = .current
    ) -> String {
        guard let guideId = todo.guideId,
              let sourceGuideItemId = todo.sourceGuideItemId,
              let guide = guides.first(where: { $0.id == guideId }),
              let item = guide.items.first(where: { $0.id == sourceGuideItemId }),
              storedTitleStillMatchesGuideItem(todo.title, item: item)
        else {
            return todo.title
        }

        return item.displayTitle(locale: locale)
    }

    private static func storedTitleStillMatchesGuideItem(_ title: String, item: GuideItem) -> Bool {
        title == item.title
    }
}
