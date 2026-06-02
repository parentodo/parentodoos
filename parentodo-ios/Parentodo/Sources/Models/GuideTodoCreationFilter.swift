import Foundation

struct ResolvedGuideTodoItem: Sendable {
    let item: GuideItem
    let window: ResolvedWindow
}

enum GuideTodoCreationFilter {
    static func itemsToCreate(
        guide: Guide,
        anchorDate: Date,
        today: Date,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> [ResolvedGuideTodoItem] {
        let startOfToday = calendar.startOfDay(for: today)

        return guide.items.compactMap { item in
            let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
            guard shouldCreate(window: window, startOfToday: startOfToday) else { return nil }
            return ResolvedGuideTodoItem(item: item, window: window)
        }
    }

    private static func shouldCreate(window: ResolvedWindow, startOfToday: Date) -> Bool {
        guard let windowEnd = Date.fromISODateString(window.windowEnd) else { return false }
        return windowEnd >= startOfToday
    }
}
