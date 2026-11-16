import Foundation

extension FamilyDataStore {
    /// ADR 0002 backfill (a): a Member created before `birth_civil_date` gets the civil day of its
    /// `birth_date` in this device's time zone, which matches the day picked when the device is the creator's.
    func backfillBirthCivilDates(familyId: String) async {
        let pending = members.filter {
            $0.birthCivilDate == nil && $0.birthDate != nil && $0.archivedAt == nil && $0.deletedAt == nil
        }
        for member in pending {
            guard let birthDate = member.birthDate else { continue }
            let civilDate = birthDate.isoDateString
            do {
                try await familyRepo.backfillMemberBirthCivilDate(
                    familyId: familyId,
                    memberId: member.id,
                    civilDate: civilDate
                )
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
