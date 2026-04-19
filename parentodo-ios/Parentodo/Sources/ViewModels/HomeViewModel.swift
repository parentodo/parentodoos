import Foundation
import Observation

// HomeViewModel is now a thin wrapper — FamilyDataStore is the source of truth.
// Kept as a separate type for HomeView-specific UI state (isRescheduleExpanded etc.)
// but delegates data access to the shared store.

@Observable @MainActor
final class HomeViewModel {
    static let nonRescheduleCategories = TimeCategory.allCases.filter {
        $0 != .reschedule
    }
}
