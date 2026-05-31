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

    // MARK: - Dependencies

    let todo: Todo
    private let store: FamilyDataStore
    private let calendar = Calendar.current

    // MARK: - Init

    init(todo: Todo, store: FamilyDataStore) {
        self.todo = todo
        self.store = store
    }

    // MARK: - Computed: Original Dates

    var currentStartDate: Date {
        Date.fromISODateString(todo.windowStart) ?? Date()
    }

    var currentEndDate: Date {
        Date.fromISODateString(todo.windowEnd) ?? Date()
    }

    // MARK: - Computed: Shifted Dates (항상 원본 기준)

    /// 원본 windowStart에 stepper 누적값을 적용한 결과.
    /// 월 경계 비가역 방지: 중간 결과가 아닌 항상 원본에서 계산.
    var shiftedStartDate: Date { applyStepperDelta(to: currentStartDate) }

    /// windowEnd에 같은 delta 적용 (window span 보존).
    var shiftedEndDate: Date { applyStepperDelta(to: currentEndDate) }

    /// stepper 누적 결과의 총 delta (일수).
    var totalDeltaDays: Int {
        calendar.dateComponents([.day], from: currentStartDate, to: shiftedStartDate).day ?? 0
    }

    /// stepper에 변경이 있는지.
    var hasStepperChanges: Bool {
        totalDeltaDays != 0
    }

    // MARK: - Computed: Guide Info

    var isGuideTodo: Bool {
        todo.guideId != nil
    }

    /// Guide 이름 조회 체인:
    /// todo.guideId → activeGuides.sourceGuideId → availableGuides.title
    var guideName: String? {
        guard let guideId = todo.guideId else { return nil }
        guard let guideRecord = store.activeGuides.first(where: { $0.id == guideId }) else { return nil }
        return store.availableGuides.first(where: { $0.id == guideRecord.sourceGuideId })?.title
    }

    // MARK: - Computed: Display Text

    /// 퀵 선택 또는 DatePicker에서 결정된 최종 날짜.
    var resolvedTargetDate: Date? {
        if let selectedDate {
            return selectedDate
        }
        if hasStepperChanges {
            return shiftedStartDate
        }
        return nil
    }

    /// 선택된 날짜와 현재 windowStart 간의 delta.
    var deltaDays: Int {
        guard let targetDate = resolvedTargetDate else { return 0 }
        let targetString = targetDate.isoDateString
        return ScheduleShiftService.daysBetween(todo.windowStart, targetString)
    }

    /// 현재 날짜 포맷 (예: "4/7 (월)").
    var formattedCurrentStart: String {
        formatDate(currentStartDate)
    }

    var formattedCurrentEnd: String {
        formatDate(currentEndDate)
    }

    /// 변경 후 날짜 포맷.
    var formattedShiftedStart: String {
        formatDate(shiftedStartDate)
    }

    var formattedShiftedEnd: String {
        formatDate(shiftedEndDate)
    }

    /// delta 요약 텍스트 (예: "+7일 미룹니다" 또는 "-3일 앞당깁니다").
    var deltaDescription: String {
        let days = totalDeltaDays
        guard days != 0 else { return "" }
        let direction = days > 0 ? "미룹니다" : "앞당깁니다"
        return "\(periodText(for: abs(days))) \(direction)"
    }

    /// delta 방향 텍스트 (미룹니다/앞당깁니다).
    var shiftDirectionText: String {
        deltaDays > 0 ? "미룹니다" : "앞당깁니다"
    }

    /// delta 기간 텍스트.
    var shiftPeriodText: String {
        periodText(for: abs(deltaDays))
    }

    /// shiftWithChain/shiftSolo 선택 화면 본문 텍스트.
    var shiftConfirmText: String {
        let particle = objectParticle(todo.title)
        let direction = shiftDirectionText
        let question = deltaDays > 0 ? "미룰까요?" : "앞당길까요?"
        return "\"\(todo.title)\"\(particle) \(shiftPeriodText) \(direction).\n"
            + "이후 일정도 함께 \(question)"
    }

    // MARK: - State: Shift Mode Selection

    var selectedShiftMode: ShiftMode?

    // MARK: - Actions: Stepper

    func adjustDays(_ value: Int) {
        shiftDays += value
        selectedDate = nil
    }

    func adjustWeeks(_ value: Int) {
        shiftWeeks += value
        selectedDate = nil
    }

    func adjustMonths(_ value: Int) {
        shiftMonths += value
        selectedDate = nil
    }

    func resetShift() {
        shiftDays = 0
        shiftWeeks = 0
        shiftMonths = 0
        selectedDate = nil
    }

    // MARK: - Actions: Navigation

    func openDatePicker() {
        sheetStep = .datePicker
        // DatePicker 초기값: 현재 windowStart
        if selectedDate == nil {
            selectedDate = Date.fromISODateString(todo.windowStart)
        }
    }

    /// 날짜 확정 후 호출. Guide todo면 shift 선택, 커스텀이면 바로 실행.
    func confirmDateSelection() {
        guard deltaDays != 0 else {
            isDismissed = true
            return
        }

        if isGuideTodo {
            sheetStep = .shiftModeSelect
        } else {
            Task { await executeCustomShift() }
        }
    }

    /// shiftWithChain 또는 shiftSolo 실행.
    func executeShift(mode: ShiftMode) async {
        guard let live = store.todos.first(where: { $0.id == todo.id }) else { return }
        guard let targetDate = liveTargetDate(live: live) else { return }
        isLoading = true

        let targetString = targetDate.isoDateString
        let delta = ScheduleShiftService.daysBetween(live.windowStart, targetString)

        switch mode {
        case .withChain:
            await store.applyShiftWithChain(todoId: todo.id, deltaDays: delta)
        case .soloRelative:
            await store.applyShiftSolo(
                todoId: todo.id,
                newStartDate: targetString,
                intent: .relative
            )
        case .soloPinned:
            await store.applyShiftSolo(
                todoId: todo.id,
                newStartDate: targetString,
                intent: .pinned
            )
        }

        isLoading = false
        isDismissed = true
    }

    /// 커스텀 todo 바로 변경.
    func executeCustomShift() async {
        guard let live = store.todos.first(where: { $0.id == todo.id }) else { return }
        guard let targetDate = liveTargetDate(live: live) else { return }
        isLoading = true

        let targetString = targetDate.isoDateString
        await store.applyCustomShift(todoId: todo.id, newStartDate: targetString)

        isLoading = false
        isDismissed = true
    }

    /// Compute target date against the live store snapshot.
    /// - If user picked an absolute DatePicker date, use it as-is (explicit intent).
    /// - If user used the stepper, rebase the delta onto the live windowStart so
    ///   concurrent Firestore updates while the sheet was open do not cause a
    ///   double-shift (the sheet showed snapshot A but live has already moved to A').
    private func liveTargetDate(live: Todo) -> Date? {
        if let selectedDate {
            return selectedDate
        }
        guard hasStepperChanges else { return nil }
        let base = Date.fromISODateString(live.windowStart) ?? currentStartDate
        return applyStepperDelta(to: base)
    }

    // MARK: - Private Helpers

    /// Apply current stepper delta (months + weeks + days) to a base date.
    /// Always computed from the original date to avoid month-boundary irreversibility.
    private func applyStepperDelta(to base: Date) -> Date {
        var date = base
        if shiftMonths != 0 {
            date = calendar.date(byAdding: .month, value: shiftMonths, to: date) ?? date
        }
        let extraDays = shiftWeeks * 7 + shiftDays
        if extraDays != 0 {
            date = calendar.date(byAdding: .day, value: extraDays, to: date) ?? date
        }
        return date
    }

    /// Format an absolute day count as a Korean period string (e.g. "하루", "3일", "2주", "1주 3일").
    private func periodText(for absDays: Int) -> String {
        if absDays == 0 { return "" }
        if absDays == 1 { return "하루" }
        if absDays < 7 { return "\(absDays)일" }
        let weeks = absDays / 7
        let remainDays = absDays % 7
        return remainDays == 0 ? "\(weeks)주" : "\(weeks)주 \(remainDays)일"
    }

    /// WindowDisplayFormatter.format()을 활용한 날짜 포맷.
    private func formatDate(_ date: Date) -> String {
        let dateString = date.isoDateString
        return WindowDisplayFormatter.format(
            windowStart: dateString,
            windowEnd: dateString,
            precision: .day
        )
    }

    /// 을/를 조사 선택 (받침 유무).
    private func objectParticle(_ text: String) -> String {
        guard let last = text.last else { return "을" }
        let unicode = last.unicodeScalars.first?.value ?? 0
        guard unicode >= 0xAC00, unicode <= 0xD7A3 else { return "을" }
        return (unicode - 0xAC00) % 28 == 0 ? "를" : "을"
    }
}
