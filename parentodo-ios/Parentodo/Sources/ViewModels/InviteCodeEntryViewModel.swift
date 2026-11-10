import Foundation
import Observation

@Observable @MainActor
final class InviteCodeEntryViewModel {
    private let familyRepository: FamilyRepositoryProtocol

    var code = ""
    var isLoading = false
    var errorMessage: String?
    private var submissionGeneration = 0

    init(familyRepository: FamilyRepositoryProtocol) {
        self.familyRepository = familyRepository
    }

    /// Invalidates an in-flight lookup before leaving the screen.
    /// Repositories may not cancel their underlying request, so the generation
    /// check in `submitCode` also prevents a late result from changing flow state.
    func cancelSubmission() {
        submissionGeneration += 1
        isLoading = false
        errorMessage = nil
    }

    // MARK: - Input Validation

    /// Filters input to numeric-only, max 6 digits. The Boolean is retained for
    /// compatibility with callers that previously used auto-submit.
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
        submissionGeneration += 1
        let generation = submissionGeneration

        Task {
            do {
                let invite = try await familyRepository
                    .lookupInviteByShortCode(code)
                finishLookup(invite, generation: generation, onResolved: onResolved)
            } catch {
                failLookup(error, generation: generation)
            }
        }
    }

    private func finishLookup(
        _ invite: Invite?,
        generation: Int,
        onResolved: @escaping (Invite) -> Void
    ) {
        guard generation == submissionGeneration else { return }
        if let invite {
            isLoading = false
            onResolved(invite)
        } else {
            errorMessage = AppStrings.onboarding(
                "onboarding.invite.code.error.invalid",
                defaultValue: "This code is invalid or has expired. Check it and try again."
            )
            isLoading = false
        }
    }

    private func failLookup(_ error: Error, generation: Int) {
        guard generation == submissionGeneration else { return }
        errorMessage = AppStrings.onboarding(
            "onboarding.invite.code.error.network",
            defaultValue: "We couldn't check the code. Check your connection and try again."
        )
        isLoading = false
        CrashLogger.record(DiagnosticEvent(
            error: error,
            context: ["action": "lookupInviteByShortCode"]
        ))
    }
}
