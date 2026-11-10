import Foundation

struct MemberID: Hashable, Sendable {
    let raw: String
}

/// Who a statistic belongs to. A display name is not a key: two members can share
/// one, and a family-wide row is not a member at all.
enum StatSubject: Hashable, Sendable, Identifiable {
    case member(MemberID)
    case family
    case undetermined

    var id: Self { self }

    var memberId: MemberID? {
        guard case let .member(memberId) = self else { return nil }
        return memberId
    }
}
