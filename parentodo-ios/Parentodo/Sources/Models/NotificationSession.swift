import Foundation

struct NotificationSession: Hashable, Sendable {
    let userId: String
    let familyId: String
    let generation: Int
}
