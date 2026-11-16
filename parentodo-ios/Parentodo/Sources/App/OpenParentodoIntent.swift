import AppIntents

struct OpenParentodoIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Open ParenTodo", table: "Siri")
    static let description = IntentDescription("Opens ParenTodo. Does not add, change, or save a Todo.")
    static var openAppWhenRun: Bool { true }

    func perform() async throws -> some IntentResult {
        .result()
    }
}
