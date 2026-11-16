import Foundation

extension FamilyDataStore {
    func backfillBirthCivilDates(familyId: String) async {
        let pending = members.filter {
            $0.birthCivilDate == nil && $0.archivedAt == nil && $0.deletedAt == nil
        }
        for member in pending {
            guard let birthDate = member.birthDate else { continue }
            let civilDate = birthDate.isoDateString
            do {
                guard try await familyRepo.backfillMemberBirthCivilDate(
                    familyId: familyId,
                    memberId: member.id,
                    civilDate: civilDate
                ) else { continue }
            } catch {
                CrashLogger.debugLog("[FamilyDataStore] birth_civil_date backfill error: \(error)")
                continue
            }
            guard self.familyId == familyId else { return }
            members = members.map { $0.id == member.id ? $0.withBirthCivilDate(civilDate) : $0 }
        }
    }
}

private extension FamilyMemberInfo {
    func withBirthCivilDate(_ civilDate: String) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id,
            name: name,
            role: role,
            gender: gender,
            isBorn: isBorn,
            birthDate: birthDate,
            birthCivilDate: civilDate,
            anchors: anchors,
            archivedAt: archivedAt,
            archivedBy: archivedBy,
            deletedAt: deletedAt,
            scheduledHardDeleteAt: scheduledHardDeleteAt,
            userId: userId,
            revision: revision
        )
    }
}
