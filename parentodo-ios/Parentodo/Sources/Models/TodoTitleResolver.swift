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

    /// Copies of `todos` carrying the title Home shows, for text built outside a view (notifications).
    static func displayTitled(_ todos: [Todo], guides: [Guide], locale: Locale = .current) -> [Todo] {
        todos.map { todo in
            var titled = todo
            titled.title = displayTitle(for: todo, guides: guides, locale: locale)
            return titled
        }
    }

    private static func storedTitleStillMatchesGuideItem(_ title: String, item: GuideItem) -> Bool {
        title == item.title
    }
}
