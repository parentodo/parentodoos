import Foundation

extension FamilyDataStore {
    /// Idempotent reset owned by the data store. Cancels listeners and clears all
    /// session-scoped state so the next authenticated session starts clean.
    func resetSession() {
        familyContextGeneration += 1
        todoMutationOwners = [:]
        todoMutationResultOwners = [:]
        permanentDeleteOwners = [:]
        todosListenerHandle?.cancel()
        todosListenerHandle = nil
        mutationOperationsListenerHandle?.cancel()
        mutationOperationsListenerHandle = nil
        activityFeedRequestID = UUID()
        todosListenerFailed = false
        subscriptionsListenerFailed = false
        authoritativeTodos = []
        mutationOperations = []
        reportedTerminalOperationIDs = []
        todos = []
        members = []
        activeGuides = []
        activityFeed = []
        isActivityFeedLoading = false
        activityFeedError = nil
        clearHomeFilters()
        guideUpgradeNotice = nil
        lastError = nil
        familyId = nil
        currentUserId = nil
        isLoaded = false
        availableGuides = GuideLoader.loadAll()
    }
}
