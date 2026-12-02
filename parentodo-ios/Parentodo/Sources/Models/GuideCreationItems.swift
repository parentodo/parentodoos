import Foundation

/// SR-029 (Q-11): adding a Guide creates no Todo whose window already ended.
/// An item that ends today is still created. The assignment screen's "past"
/// marker and saved count use the same test, so they match what is created.
/// "today" is the device today when the queued create is sent, so the drain and
/// the queued projection filter again with that day.
enum GuideCreationItems {
    static func hasEnded(_ window: ResolvedWindow, today: String) -> Bool {
        window.windowEnd < today
    }

    /// The queued Todo creates whose window has not ended on `today`.
    static func unended(_ creates: [TodoGuideTodoCreate], today: String) -> [TodoGuideTodoCreate] {
        creates.filter { $0.windowEnd >= today }
    }

    /// The Guide with only the items whose window has not ended on `today`, in `timeZone`.
    static func unended(_ guide: Guide, anchorDate: Date, today: String, timeZone: TimeZone) -> Guide {
        Guide(
            id: guide.id,
            anchorType: guide.anchorType,
            schoolSystem: guide.schoolSystem,
            title: guide.title,
            subtitle: guide.subtitle,
            localizedTitle: guide.localizedTitle,
            localizedSubtitle: guide.localizedSubtitle,
            icon: guide.icon,
            items: guide.items.filter {
                !hasEnded(
                    ScheduleResolver.resolve(anchor: anchorDate, rule: $0.scheduleRule, timeZone: timeZone),
                    today: today
                )
            }
        )
    }
}
