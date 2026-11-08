import AppIntents

struct OpenParentodoIntent: AppIntent {
    static let title: LocalizedStringResource = "ParenTodo 열기"
    static let description = IntentDescription("ParenTodo를 엽니다.")
    static var openAppWhenRun: Bool { true }

    func perform() async throws -> some IntentResult {
        .result()
    }
}
