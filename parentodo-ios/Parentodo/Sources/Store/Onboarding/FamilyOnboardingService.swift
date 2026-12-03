import Foundation

struct OnboardingRequest: Sendable {
    let uid: String
    let parentName: String
    let children: [Child]
    let selectedGuideIDs: Set<String>
    let inviteToken: String?
    let inviteFamilyId: String?
}

@MainActor
final class FamilyOnboardingService {
    private let familyRepository: FamilyRepositoryProtocol
    private let userRepository: UserRepositoryProtocol
    private let store: FamilyDataStore

    init(
        familyRepository: FamilyRepositoryProtocol,
        userRepository: UserRepositoryProtocol,
        store: FamilyDataStore
    ) {
        self.familyRepository = familyRepository
        self.userRepository = userRepository
        self.store = store
    }

    func lookupInvite(token: String) async throws -> Invite? {
        try await familyRepository.lookupInvite(token: token)
    }

    func lookupInvite(shortCode: String) async throws -> Invite? {
        try await familyRepository.lookupInviteByShortCode(shortCode)
    }

    func joinOrCreateFamily(
        uid: String,
        parentName: String,
        inviteToken: String?,
        inviteFamilyId: String?,
        children: [ChildInput]
    ) async throws -> FamilyCreationResult {
        if let inviteToken, let inviteFamilyId {
            let joined = try await familyRepository.joinFamily(
                familyId: inviteFamilyId,
                userId: uid,
                inviteToken: inviteToken,
                children: children
            )
            return FamilyCreationResult(
                familyId: joined.familyId,
                childMemberIds: joined.childMemberIds
            )
        }
        return try await familyRepository.createFamily(
            userId: uid,
            memberName: parentName.trimmingCharacters(in: .whitespacesAndNewlines),
            gender: "",
            birthDate: nil,
            children: children
        )
    }

    func completeOnboarding(_ request: OnboardingRequest) async throws {
        let childInputs = childInputs(from: request.children)
        do {
            let family = try await joinOrCreateFamily(
                uid: request.uid,
                parentName: request.parentName,
                inviteToken: request.inviteToken,
                inviteFamilyId: request.inviteFamilyId,
                children: childInputs
            )
            try await store.prepareFamilyContext(familyId: family.familyId, uid: request.uid)
            if !family.childMemberIds.isEmpty {
                try await addGuides(
                    childMemberIds: family.childMemberIds,
                    childInputs: childInputs,
                    selectedGuideIDs: request.selectedGuideIDs
                )
            }
            try await userRepository.setOnboarded(uid: request.uid)
        } catch InviteError.alreadyInFamily {
            try await adoptExistingFamily(uid: request.uid)
        }
    }

    func childInputs(from children: [Child]) -> [ChildInput] {
        let calendar = store.calendar()
        let birthdayFormatter = DateFormatter()
        birthdayFormatter.calendar = Calendar.gregorian(matching: calendar)
        birthdayFormatter.locale = Locale(identifier: "en_US_POSIX")
        birthdayFormatter.timeZone = calendar.timeZone
        birthdayFormatter.dateFormat = "yyyy/MM/dd"
        return children.map { child in
            ChildInput(
                name: child.name,
                gender: child.gender.rawValue,
                birthDate: birthdayFormatter.date(from: child.birthday) ?? store.clock(),
                isBorn: child.isBorn
            )
        }
    }

    private func addGuides(
        childMemberIds: [String],
        childInputs: [ChildInput],
        selectedGuideIDs: Set<String>
    ) async throws {
        let registeredChildren = zip(childMemberIds, childInputs).map { memberId, input in
            RegisteredChild(memberId: memberId, birthDate: input.birthDate, isBorn: input.isBorn)
        }
        _ = try await store.guides?.addForOnboarding(selectedGuideIDs, children: registeredChildren)
    }

    private func adoptExistingFamily(uid: String) async throws {
        let familyId: String?
        do {
            familyId = try await userRepository.fetchFamilyId(uid: uid)
        } catch {
            throw FamilyOnboardingError.adoptionFailed(underlying: error)
        }
        guard let familyId else { throw FamilyOnboardingError.alreadyInFamilyWithoutFamily }
        do {
            try await store.prepareFamilyContext(familyId: familyId, uid: uid)
            try await userRepository.setOnboarded(uid: uid)
        } catch {
            throw FamilyOnboardingError.adoptionFailed(underlying: error)
        }
    }
}

enum FamilyOnboardingError: Error {
    case alreadyInFamilyWithoutFamily
    case adoptionFailed(underlying: Error)
}
