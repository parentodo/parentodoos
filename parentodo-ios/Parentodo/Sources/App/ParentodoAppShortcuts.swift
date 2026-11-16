import AppIntents
import Foundation

struct ParentodoAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureFuzzyTodoIntent(),
            phrases: [
                "\(.applicationName)에 할 일 추가",
                "\(.applicationName)에 일정 추가",
                "\(.applicationName)에 투두 추가",
                "\(.applicationName)에 투두 추가하고 싶어",
                "\(.applicationName)에 할 일 추가하고 싶어",
                "\(.applicationName)에 일정 추가하고 싶어",
                "\(.applicationName)에 할 일 잡아줘",
                "\(.applicationName)에 투두 잡아줘",
                "\(.applicationName)에 일정 잡아줘"
            ],
            shortTitle: LocalizedStringResource("Add a Todo", table: "Siri"),
            systemImageName: "calendar.badge.plus"
        )
        AppShortcut(
            intent: OpenParentodoIntent(),
            phrases: [
                "\(.applicationName) 열기",
                "\(.applicationName) 실행"
            ],
            shortTitle: LocalizedStringResource("Open ParenTodo", table: "Siri"),
            systemImageName: "house"
        )
    }
}
