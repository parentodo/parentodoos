import Foundation
import Observation

// MARK: - ScheduleEditViewModel

/// 일정 수정 플로우 ViewModel.
/// Multi-step 시트 상태 관리 + shift 로직 오케스트레이션.
@Observable @MainActor
final class ScheduleEditViewModel {

    // MARK: - Types

    enum SheetStep {
        case stepperSelect
        case datePicker
        case shiftModeSelect
    }

    enum ShiftMode {
        case soloRelative
        case soloPinned
        case withChain
    }

    // MARK: - State

    var sheetStep: SheetStep = .stepperSelect
    var shiftDays: Int = 0
    var shiftWeeks: Int = 0
    var shiftMonths: Int = 0
    var selectedDate: Date?
    var isLoading = false
    var isDismissed = false
    var errorMessage: String?
    var selectedShiftMode: ShiftMode?

    // MARK: - Dependencies

    let todo: Todo
    let store: FamilyDataStore
    let calendar = ScheduleResolver.gregorianCalendar

    var mutationReadiness: TodoMutationReadiness { store.mutationReadiness(for: todo.id) }

    // MARK: - Init

    init(todo: Todo, store: FamilyDataStore) {
        self.todo = todo
        self.store = store
    }
}

extension Int {
    var nilIfZero: Int? { self == 0 ? nil : self }
}
