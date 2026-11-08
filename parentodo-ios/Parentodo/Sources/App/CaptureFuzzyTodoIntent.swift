import AppIntents
import FirebaseAuth
import Foundation

@MainActor
protocol FuzzyTodoCapturing: AnyObject {
    func prepareForSiriCapture() async
    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws
}

extension FamilyDataStore: FuzzyTodoCapturing {
    func prepareForSiriCapture() async {
        guard familyId == nil, let uid = Auth.auth().currentUser?.uid else { return }
        await loadIfNeeded(uid: uid)
    }

    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws {
        try await createCustomTodos(request: request)
    }
}

@MainActor
enum FuzzyTodoCaptureRuntime {
    static weak var capture: (any FuzzyTodoCapturing)?

    static func submit(_ request: CustomTodoCreationRequest) async throws -> Bool {
        guard let capture else { return false }
        await capture.prepareForSiriCapture()
        try await capture.captureCustomTodo(request)
        return true
    }
}

enum FuzzyTodoCaptureOutcome {
    case saved(FuzzyTodoCapturePlan)
    case needsYear
    case unrecognized
    case appNotReady
    case failed
}

enum FuzzyTodoCaptureFlow {
    static func run(_ request: String, year: Int?) async -> FuzzyTodoCaptureOutcome {
        let plan: FuzzyTodoCapturePlan
        do {
            plan = try FuzzyTodoPhrase.parse(request, today: .now, explicitYear: year)
        } catch FuzzyTodoPhraseError.missingYear {
            return .needsYear
        } catch {
            return .unrecognized
        }

        do {
            let submitted = try await FuzzyTodoCaptureRuntime.submit(
                FuzzyTodoPhrase.request(for: plan, today: .now)
            )
            return submitted ? .saved(plan) : .appNotReady
        } catch {
            return .failed
        }
    }

    static func dialog(for outcome: FuzzyTodoCaptureOutcome) -> IntentDialog {
        switch outcome {
        case .saved(let plan):
            return IntentDialog(stringLiteral: savedText(for: plan))
        case .needsYear:
            return "몇 년도 일정인가요? '2027년 1월 중순'처럼 연도를 함께 말해 주세요."
        case .unrecognized:
            return "언제 할 일인지 알아듣지 못했어요. '다음 달 중순에 ...'처럼 말해 주세요."
        case .appNotReady:
            return "ParenTodo 앱을 열고 로그인한 뒤 다시 말해 주세요."
        case .failed:
            return "저장하지 못했어요. ParenTodo 앱을 열어 확인해 주세요."
        }
    }

    private static func savedText(for plan: FuzzyTodoCapturePlan) -> String {
        let portion: String
        switch plan.portion {
        case .early: portion = "상순"
        case .mid: portion = "중순"
        case .late: portion = "하순"
        case .all, .date: portion = ""
        }
        let scope = portion.isEmpty ? "\(plan.month)월" : "\(plan.month)월 \(portion)"
        return "\(plan.year)년 \(scope) '\(plan.title)' 일정을 저장했어요."
    }
}

struct CaptureFuzzyTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "말로 할 일 추가"
    static let description = IntentDescription(
        "말한 시기를 상순·중순·하순 범위로 읽어 ParenTodo에 할 일을 만듭니다."
    )

    @Parameter(
        title: "요청",
        description: "예: 다음달 중순에 노재 만날거니까 일정 잡아줘",
        requestValueDialog: "무엇을 언제 할지 말해 주세요."
    )
    var request: String

    @Parameter(title: "연도", requestValueDialog: "몇 년도 일정인가요?")
    var year: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$request) 추가")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await FuzzyTodoCaptureFlow.run(request, year: year)
        if case .needsYear = outcome {
            throw $year.needsValueError("몇 년도 일정인가요?")
        }
        return .result(dialog: FuzzyTodoCaptureFlow.dialog(for: outcome))
    }
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct CaptureFuzzyTodoToolIntent: AppIntent {
    static let title: LocalizedStringResource = "말로 기간 일정 추가"
    static let description = IntentDescription(
        "상순·중순·하순 같은 기간 표현을 그대로 읽어 ParenTodo에 할 일을 만듭니다."
    )

    @Parameter(
        title: "요청",
        description: "예: 다음달 중순에 노재 만날거니까 일정 잡아줘",
        requestValueDialog: "무엇을 언제 할지 말해 주세요."
    )
    var request: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await FuzzyTodoCaptureFlow.run(request, year: nil)
        return .result(dialog: FuzzyTodoCaptureFlow.dialog(for: outcome))
    }
}
