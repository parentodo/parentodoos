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
        operationDrainRetries.removeValue(forKey: familyId)?.cancel()
        guard !operationDrainFamilies.contains(familyId) else {
            operationDrainFamilies.insert(pendingOperationDrainKey(familyId: familyId))
            return false
        }
        operationDrainFamilies.insert(familyId)
        return true
    }

    func finishOperationDrain(familyId: String) {
        operationDrainFamilies.remove(familyId)
        if operationDrainFamilies.contains(pendingOperationDrainKey(familyId: familyId)) {
            scheduleOperationDrainRetry(familyId: familyId)
        }
    }

    func scheduleOperationDrainRetry(familyId: String) {
        guard operationDrainRetries[familyId] == nil else { return }
        let attempt = min(operationDrainRetryAttempts[familyId, default: 0] + 1, 5)
        operationDrainRetryAttempts[familyId] = attempt
        let delay = Duration.seconds(1 << (attempt - 1))
        let actorUID = operationActorUIDProvider()
        let wait = operationDrainRetryWait
        operationDrainRetries[familyId] = Task { [weak self] in
            do { try await wait(delay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            operationDrainRetries.removeValue(forKey: familyId)
            guard operationActorUIDProvider() == actorUID else { return }
            await drainOperations(familyId: familyId)
        }
    }
}
