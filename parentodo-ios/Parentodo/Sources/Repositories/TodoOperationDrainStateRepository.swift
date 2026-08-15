import Foundation

@MainActor
extension TodoRepository {
    func pendingOperationDrainKey(familyId: String) -> String {
        "\(familyId)\u{0}pending-drain"
    }

    func consumePendingOperationDrain(familyId: String) -> Bool {
        operationDrainFamilies.remove(pendingOperationDrainKey(familyId: familyId)) != nil
    }

    func beginOperationDrain(familyId: String) -> Bool {
        guard !operationDrainFamilies.contains(familyId) else {
            operationDrainFamilies.insert(pendingOperationDrainKey(familyId: familyId))
            return false
        }
        operationDrainFamilies.insert(familyId)
        return true
    }

}
