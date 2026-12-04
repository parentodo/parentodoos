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
    /// One Confirm tap starts one write. Stays set after success so a late tap
    /// cannot start a second write while the sheet animates closed.
    var isApplying = false
    /// `today` reads the clock on every call; this tick is what tells an open sheet to ask again.
    private(set) var dayChangeTick = 0

    // MARK: - Dependencies

    let todo: Todo
    let store: FamilyDataStore
    var calendar: Calendar { Calendar.gregorian(matching: store.calendar()) }
    let now: () -> Date

    var mutationReadiness: TodoMutationReadiness { store.mutationReadiness(for: todo.id) }

    // MARK: - Init

    init(todo: Todo, store: FamilyDataStore, now: @escaping () -> Date = Date.init) {
        self.todo = todo
        self.store = store
        self.now = now
    }

    /// Past midnight an enabled earlier arrow can become a move that ends before today.
    func civilDayMayHaveChanged() {
        dayChangeTick &+= 1
    }
}

extension Int {
    var nilIfZero: Int? { self == 0 ? nil : self }
}

extension ScheduleEditViewModel.ShiftMode {
    var todoShiftMode: TodoShiftMode {
        switch self {
        case .soloRelative: return .soloRelative
        case .soloPinned: return .soloPinned
        case .withChain: return .chain
        }
    }
}
