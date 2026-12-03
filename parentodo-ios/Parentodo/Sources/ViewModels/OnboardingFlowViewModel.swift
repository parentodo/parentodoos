import Foundation
import Observation

@Observable @MainActor
final class OnboardingFlowViewModel {
    private let service: FamilyOnboardingService

    var isCreatingFamily = false
    var joinError: String?
    /// False when repeating the same onboarding submit cannot succeed.
    var joinErrorIsRetryable = true
    var codeResolvedInvite: Invite?
    var parentName = ""

    /// Invite token from Universal Link.
    var inviteToken: String?
    /// Family ID from Universal Link.
    var inviteFamilyId: String?

    init(
        onboardingService: FamilyOnboardingService,
        inviteToken: String? = nil,
        inviteFamilyId: String? = nil
    ) {
        self.service = onboardingService
        self.inviteToken = inviteToken
        self.inviteFamilyId = inviteFamilyId
    }

    func updateInvite(token: String?, familyId: String?) {
        inviteToken = token
        inviteFamilyId = familyId
    }

    // MARK: - Computed Properties

    /// Effective invite: from Universal Link or code entry
    var effectiveInviteToken: String? {
        inviteToken ?? codeResolvedInvite?.token
    }

    var effectiveFamilyId: String? {
        inviteFamilyId ?? codeResolvedInvite?.familyId
    }

    // MARK: - Onboarding Actions

    @discardableResult
    func completeOnboarding(
        uid: String,
        onboardingState: OnboardingState,
        onSuccess: @escaping () -> Void,
        onCrash: @escaping (Error, String) -> Void
    ) -> Task<Void, Never>? {
        guard !isCreatingFamily else { return nil }
        isCreatingFamily = true
        joinError = nil
        joinErrorIsRetryable = true

        let request = OnboardingRequest(
            uid: uid,
            parentName: parentName,
            children: onboardingState.children,
            selectedGuideIDs: onboardingState.selectedGuideIDs,
            inviteToken: effectiveInviteToken,
            inviteFamilyId: effectiveFamilyId
        )

        return Task {
            do {
                try await service.completeOnboarding(request)
                isCreatingFamily = false
                onSuccess()
            } catch {
                isCreatingFamily = false
                handleCompletionFailure(error, inviteToken: request.inviteToken, onCrash: onCrash)
            }
        }
    }

    private func handleCompletionFailure(
        _ error: Error,
        inviteToken: String?,
        onCrash: @escaping (Error, String) -> Void
    ) {
        switch error {
        case let onboardingError as FamilyOnboardingError:
            switch onboardingError {
            case .alreadyInFamilyWithoutFamily:
                joinError = errorMessage(for: .alreadyInFamily)
                joinErrorIsRetryable = false
            case .adoptionFailed(let underlying):
                joinError = genericCompletionMessage
                onCrash(underlying, "reopenExistingFamily")
            }
        case let inviteError as InviteError:
            joinError = errorMessage(for: inviteError)
        default:
            joinError = genericCompletionMessage
            onCrash(error, inviteToken != nil ? "joinFamily" : "createFamily")
        }
    }

    private var genericCompletionMessage: String {
        AppStrings.onboarding(
            "onboarding.error.generic",
            defaultValue: "We couldn't finish setup. Check your connection and try again."
        )
    }

    func errorMessage(for error: InviteError) -> String {
        switch error {
        case .inviteExpired:
            return AppStrings.onboarding("onboarding.error.invite_expired", defaultValue: "This invite has expired.")
        case .inviteAlreadyUsed:
            return AppStrings.onboarding(
                "onboarding.error.invite_used",
                defaultValue: "This invite has already been used."
            )
        case .inviteNotFound:
            return AppStrings.onboarding(
                "onboarding.error.invite_not_found",
                defaultValue: "We couldn't find that invite. Check the code and try again."
            )
        case .alreadyInFamily:
            return AppStrings.onboarding(
                "onboarding.error.already_in_family",
                defaultValue: "You are already in a family."
            )
        case .familyNotFound:
            return AppStrings.onboarding(
                "onboarding.error.family_not_found",
                defaultValue: "We couldn't find that family. Check the invite and try again."
            )
        }
    }
}
