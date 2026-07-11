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

    // MARK: - Dependencies

    let todo: Todo
    private let store: FamilyDataStore
    private let calendar = ScheduleResolver.gregorianCalendar

    // MARK: - Init

    init(todo: Todo, store: FamilyDataStore) {
        self.todo = todo
        self.store = store
    }

    // MARK: - Computed: Original Dates

    var currentStartDate: Date? {
        Date.fromISODateString(todo.windowStart)
    }

    var currentEndDate: Date? {
        Date.fromISODateString(todo.windowEnd)
    }

    // MARK: - Computed: Shifted Dates (항상 원본 기준)

    var shiftedStartDate: Date? { applyStepperDelta(to: currentStartDate) }

    var shiftedEndDate: Date? { applyStepperDelta(to: currentEndDate) }

    var totalDeltaDays: Int {
        guard let currentStartDate, let shiftedStartDate else { return 0 }
        return calendar.dateComponents([.day], from: currentStartDate, to: shiftedStartDate).day ?? 0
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
        return store.availableGuides.first(where: { $0.id == guideRecord.sourceGuideId })?.displayTitle
    }

    // MARK: - Computed: Display Text

    /// 퀵 선택 또는 DatePicker에서 결정된 최종 날짜.
    var resolvedTargetDate: Date? {
        if let selectedDate {
            return normalizedDateOnly(selectedDate)
        }
        if hasStepperChanges {
            return shiftedStartDate
        }
        return nil
    }

    /// 선택된 날짜와 현재 windowStart 간의 delta.
    /// 선택된 날짜와 현재 windowStart 간의 delta.
    var deltaDays: Int? {
        guard let targetDate = resolvedTargetDate else { return nil }
        let targetString = targetDate.isoDateString
        return try? ScheduleShiftService.daysBetween(todo.windowStart, targetString)
    }

    /// 현재 날짜 포맷 (예: "4/7 (월)").
    var formattedCurrentStart: String {
        formatDate(currentStartDate)
    }

    var formattedCurrentEnd: String {
        formatDate(currentEndDate)
    }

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
        let direction = days > 0
            ? AppStrings.localized("schedule.shift.direction.forward", defaultValue: "later")
            : AppStrings.localized("schedule.shift.direction.backward", defaultValue: "earlier")
        return "\(periodText(for: abs(days))) \(direction)"
    }

    /// delta 방향 텍스트 (미룹니다/앞당깁니다).
    var shiftDirectionText: String {
        (deltaDays ?? 0) > 0
            ? AppStrings.localized("schedule.shift.direction.forward", defaultValue: "later")
            : AppStrings.localized("schedule.shift.direction.backward", defaultValue: "earlier")
    }

    /// delta 기간 텍스트.
    var shiftPeriodText: String {
        periodText(for: abs(deltaDays ?? 0))
    }

    /// shiftWithChain/shiftSolo 선택 화면 본문 텍스트.
    var shiftConfirmText: String {
        String(
            format: AppStrings.localized(
                "schedule.shift.confirm",
                defaultValue: "\"%@\" will move %@ %@.\nMove following todos too?"
            ),
            store.displayTitle(for: todo),
            shiftPeriodText,
            shiftDirectionText
        )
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
        errorMessage = nil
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
        guard validateDatePickerSelection() else { return }

        let delta: Int
        do {
            delta = try validatedDeltaDays()
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
            isDismissed = false
            return
        }

        guard delta != 0 else {
            isDismissed = true
            return
        }

        if isGuideTodo {
            guard validateGuideIntervalSelection() else { return }
            sheetStep = .shiftModeSelect
        } else {
            Task { await executeCustomShift() }
        }
    }

    /// shiftWithChain 또는 shiftSolo 실행.
    func executeShift(mode: ShiftMode) async {
        guard validateDatePickerSelection() else { return }
        guard let live = store.todos.first(where: { $0.id == todo.id }) else {
            errorMessage = "The selected Todo is no longer available."
            return
        }
        guard let targetDate = liveTargetDate(live: live) else {
            if errorMessage == nil {
                errorMessage = "The selected schedule date is invalid."
            }
            return
        }
        isLoading = true
        errorMessage = nil

        let offset: DateComponents
        do {
            offset = try liveShiftOffset(live: live, targetDate: targetDate)
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
            return
        }

        switch mode {
        case .withChain:
            await store.applyShiftWithChain(todoId: todo.id, offset: offset)
        case .soloRelative:
            await store.applyShiftSolo(
                todoId: todo.id,
                offset: offset,
                intent: .relative
            )
        case .soloPinned:
            await store.applyShiftSolo(
                todoId: todo.id,
                offset: offset,
                intent: .pinned
            )
        }

        isLoading = false
        if let lastError = store.lastError {
            errorMessage = lastError
            return
        }
        isDismissed = true
    }

    /// 커스텀 todo 바로 변경.
    func executeCustomShift() async {
        guard validateDatePickerSelection() else { return }
        guard let live = store.todos.first(where: { $0.id == todo.id }) else {
            errorMessage = "The selected Todo is no longer available."
            return
        }
        guard let targetDate = liveTargetDate(live: live) else {
            if errorMessage == nil {
                errorMessage = "The selected schedule date is invalid."
            }
            return
        }
        isLoading = true
        errorMessage = nil

        let targetString = targetDate.isoDateString
        await store.applyCustomShift(todoId: todo.id, newStartDate: targetString)

        isLoading = false
        if let lastError = store.lastError {
            errorMessage = lastError
            return
        }
        isDismissed = true
    }

    /// Compute target date against the live store snapshot.
    /// - If user picked an absolute DatePicker date, use it as-is (explicit intent).
    /// - If user used the stepper, rebase the delta onto the live windowStart so
    ///   concurrent Firestore updates while the sheet was open do not cause a
    ///   double-shift (the sheet showed snapshot A but live has already moved to A').
    private func liveTargetDate(live: Todo) -> Date? {
        if let selectedDate {
            return normalizedDateOnly(selectedDate)
        }
        guard hasStepperChanges else { return nil }
        guard let base = Date.fromISODateString(live.windowStart) else {
            errorMessage = "The current Todo has an invalid start date."
            return nil
        }
        return applyStepperDelta(to: base)
    }

    private func liveShiftOffset(live: Todo, targetDate: Date) throws -> DateComponents {
        guard selectedDate != nil else { return stepperShiftOffset }
        return DateComponents(day: try ScheduleShiftService.daysBetween(live.windowStart, targetDate.isoDateString))
    }

    // MARK: - Private Helpers

    /// Apply current stepper delta (months + weeks + days) to a base date.
    /// Always computed from the original date to avoid month-boundary irreversibility.
    private func applyStepperDelta(to base: Date?) -> Date? {
        guard let base else { return nil }
        return stepperShiftOffset.applyingAsSingleTodoOffset(to: base, calendar: calendar)
    }

    private var stepperShiftOffset: DateComponents {
        DateComponents(month: shiftMonths.nilIfZero, day: shiftDays.nilIfZero, weekOfYear: shiftWeeks.nilIfZero)
    }

    func normalizeDatePickerSelection(_ date: Date) {
        selectedDate = normalizedDateOnly(date)
        errorMessage = nil
    }

    private func validateDatePickerSelection() -> Bool {
        guard let selectedDate else { return true }
        let unsupportedFields = unsupportedDatePickerFields(in: selectedDate)
        guard !unsupportedFields.isEmpty else { return true }

        errorMessage = "Schedule edits support date-only changes. Unsupported fields: "
            + "\(unsupportedFields.joined(separator: ", "))."
        isLoading = false
        isDismissed = false
        return false
    }

    private func validateGuideIntervalSelection() -> Bool {
        guard let live = store.todos.first(where: { $0.id == todo.id }) else {
            errorMessage = "The selected Todo is no longer available."
            return false
        }
        guard let targetDate = liveTargetDate(live: live) else {
            if errorMessage == nil {
                errorMessage = "The selected Todo has an invalid schedule."
            }
            return false
        }

        do {
            let offset = try liveShiftOffset(live: live, targetDate: targetDate)
            _ = try ScheduleShiftService.shiftSolo(
                target: live,
                allTodos: store.todos,
                offset: offset,
                intent: .relative
            )
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
            isDismissed = false
            return false
        }
    }

    private func unsupportedDatePickerFields(in date: Date) -> [String] {
        let components = calendar.dateComponents(
            [.hour, .minute, .second, .nanosecond],
            from: date
        )
        var fields: [String] = []
        if let hour = components.hour, hour != 0, hour != 12 {
            fields.append("hour")
        }
        if let minute = components.minute, minute != 0 {
            fields.append("minute")
        }
        if let second = components.second, second != 0 {
            fields.append("second")
        }
        if let nanosecond = components.nanosecond, nanosecond != 0 {
            fields.append("nanosecond")
        }
        return fields
    }

    private func normalizedDateOnly(_ date: Date) -> Date {
        Date.fromISODateString(date.isoDateString) ?? date
    }

    /// Format an absolute day count as a Korean period string (e.g. "하루", "3일", "2주", "1주 3일").
    private func periodText(for absDays: Int) -> String {
        if absDays == 0 { return "" }
        if absDays < 7 {
            let key = absDays == 1 ? "schedule.period.day" : "schedule.period.days"
            let fallback = absDays == 1 ? "%d day" : "%d days"
            return String(format: AppStrings.localized(key, defaultValue: fallback), absDays)
        }
        let weeks = absDays / 7
        let remainDays = absDays % 7
        let weekKey = weeks == 1 ? "schedule.period.week" : "schedule.period.weeks"
        let weekFallback = weeks == 1 ? "%d week" : "%d weeks"
        let weekText = String(format: AppStrings.localized(weekKey, defaultValue: weekFallback), weeks)
        guard remainDays > 0 else { return weekText }
        let dayKey = remainDays == 1 ? "schedule.period.day" : "schedule.period.days"
        let dayFallback = remainDays == 1 ? "%d day" : "%d days"
        let dayText = String(format: AppStrings.localized(dayKey, defaultValue: dayFallback), remainDays)
        return "\(weekText) \(dayText)"
    }

    /// WindowDisplayFormatter.format()을 활용한 날짜 포맷.
    private func formatDate(_ date: Date?) -> String {
        guard let date else {
            return AppStrings.localized(
                "schedule.error.invalid_date",
                defaultValue: "This Todo has invalid schedule dates."
            )
        }
        let dateString = date.isoDateString
        return WindowDisplayFormatter.format(windowStart: dateString, windowEnd: dateString, precision: .day)
    }
    private func validatedDeltaDays() throws -> Int {
        let targetString = resolvedTargetDate?.isoDateString ?? todo.windowStart
        return try ScheduleShiftService.daysBetween(todo.windowStart, targetString)
    }
}
private extension Int {
    var nilIfZero: Int? { self == 0 ? nil : self }
}
