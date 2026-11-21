import XCTest
@testable import architecture_check

final class SilentFailureRuleTests: XCTestCase {
    // 2035c714 App/RescheduleCoordinator.swift: habit streaks are lost when decode or write fails.
    func testTryOptionalAroundCodecAndWriteIsRejected() throws {
        let found = try violations(at: "App/RescheduleCoordinator.swift", """
        final class RescheduleCoordinator {
            private func loadHabitStreaksFromDisk() {
                guard let data = try? Data(contentsOf: url),
                      let streaks = try? JSONDecoder().decode([String: HabitStreak].self, from: data) else {
                    return
                }
            }

            private func saveHabitStreamsToDisk() {
                guard let data = try? JSONEncoder().encode(habitStreaks) else { return }
                try? data.write(to: Self.habitStreaksFileURL, options: .atomic)
            }
        }
        """)
        XCTAssertEqual(count("NO_TRY_OPTIONAL_CODEC", in: found), 3)
    }

    func testTryOptionalElsewhereIsAccepted() throws {
        let found = try violations(at: "Models/Parser.swift", """
        struct Parser {
            func number(_ text: String) -> Int? { try? Int(text, format: .number) }
            func later() { try? perform { JSONEncoder().encode(1) } }
        }
        """)
        XCTAssertEqual(count("NO_TRY_OPTIONAL_CODEC", in: found), 0)
    }

    // d845a306 Views/Auth/ATTPromptView.swift: a failed ATT status write vanishes.
    func testTryOptionalAwaitInViewIsRejected() throws {
        let found = try violations(at: "Views/Auth/ATTPromptView.swift", """
        struct ATTPromptView: View {
            var body: some View { EmptyView() }
            func request() async {
                try? await userRepository.updateATTStatus(uid: uid, status: status.statusString)
                try? await Task.sleep(for: .seconds(1))
            }
        }
        """)
        XCTAssertEqual(count("VIEW_NO_SWALLOWED_ASYNC_ERROR", in: found), 1)
    }

    // d845a306 ViewModels/LoginViewModel.swift: Firebase error text shown to the parent.
    func testRawErrorTextIsRejectedInViewModelsOnly() throws {
        let viewModel = try violations(at: "ViewModels/LoginViewModel.swift", """
        @Observable
        final class LoginViewModel {
            func fail(_ error: Error) { errorMessage = error.localizedDescription }
        }
        """)
        let repository = try violations(at: "Repositories/AuthRepository.swift", """
        final class AuthRepository {
            func log(_ error: Error) { print(error.localizedDescription) }
        }
        """)
        XCTAssertEqual(count("NO_RAW_ERROR_TEXT", in: viewModel), 1)
        XCTAssertEqual(count("NO_RAW_ERROR_TEXT", in: repository), 0)
    }
}
