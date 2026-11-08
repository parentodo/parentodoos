import AppIntents
import Foundation

struct ParentodoAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureFuzzyTodoIntent(),
            phrases: [
                "\(.applicationName)에 할 일 추가",
                "\(.applicationName)에 일정 추가"
            ],
            shortTitle: "말로 할 일 추가",
            systemImageName: "calendar.badge.plus"
        )
    }
}
