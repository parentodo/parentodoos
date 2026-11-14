import Foundation

extension FamilyDataStore {
    func scheduleAnchorDates(for todos: [Todo]) -> [String: Date] {
        var result: [String: Date] = [:]
        for todo in todos {
            guard let ref = todo.anchorRef, let date = scheduleAnchorDate(for: ref) else { continue }
            result[todo.id] = date
        }
        return result
    }

    func scheduleAnchorDate(for ref: AnchorRef) -> Date? {
        guard let member = members.first(where: { $0.id == ref.ownerMemberId }) else { return nil }
        let explicit = member.anchors.first(where: {
            $0.kind == ref.kind && ($0.memberId == ref.ownerMemberId || $0.memberId.isEmpty)
        })?.date
        switch ref.kind {
        case .birthDate:
            return member.birthDate ?? explicit
        case .dueDate:
            return explicit ?? member.birthDate
        case .schoolEntryDate:
            return explicit ?? member.birthDate.map { ScheduleResolver.resolveSchoolEntryDate(birthDate: $0) }
        case .weddingDate:
            return explicit
        }
    }
}
