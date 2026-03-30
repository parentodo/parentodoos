import Foundation
import Observation

@Observable @MainActor
final class InviteCodeEntryViewModel {
    private let familyRepository: FamilyRepositoryProtocol

    var code = ""
    var isLoading = false
    var errorMessage: String?

    init(familyRepository: FamilyRepositoryProtocol) {
        self.familyRepository = familyRepository
    }

    // MARK: - Input Validation

    /// Filters input to numeric-only, max 6 digits. Returns true if auto-submit should fire.
    func filterInput(_ newValue: String) -> Bool {
        let filtered = String(newValue.prefix(6).filter(\.isNumber))
        if filtered != newValue {
            code = filtered
        }
        errorMessage = nil
        return filtered.count == 6
    }

    var isReadyToSubmit: Bool {
        code.count == 6 && !isLoading
    }

    // MARK: - Submit

    func submitCode(onResolved: @escaping (Invite) -> Void) {
        guard code.count == 6, !isLoading else { return }
        isLoading = true
        errorMessage = nil

        Task {
            do {
                if let invite = try await familyRepository
                    .lookupInviteByShortCode(code) {
                    isLoading = false
                    onResolved(invite)
                } else {
                    errorMessage = "Invalid or expired code"
                    isLoading = false
                }
            } catch {
                errorMessage = "Invalid or expired code"
                isLoading = false
                CrashLogger.recordError(
                    error,
                    context: ["action": "lookupInviteByShortCode"]
                )
            }
        }
    }
}
