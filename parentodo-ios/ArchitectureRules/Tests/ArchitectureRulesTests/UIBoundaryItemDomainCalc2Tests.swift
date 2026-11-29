import XCTest
@testable import architecture_check

// The code each UI_NO_DOMAIN_CALC item moves out of the UI layer, copied from commit 8756773e (before the move).
// Each fixture sits at the path it came from and must report UI_NO_DOMAIN_CALC; the same text in Store/ must not.
final class UIBoundaryItemDomainCalc2Tests: XCTestCase {
    // ViewModels/NewEditViewModel+Saving.swift:79-116 at 8756773e
    func testN6() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "ViewModels/NewEditViewModel+Saving.swift", #"""
        struct Fixture {
            private func saveSelection() -> TodoDateSelection? {
                switch selectedChip {
                case .today:
                    return TodoDateSelection(kind: .today)
                case .tomorrow:
                    return TodoDateSelection(kind: .tomorrow)
                case .thisWeek:
                    return TodoDateSelection(kind: .thisWeek)
                case .nextWeek:
                    return TodoDateSelection(kind: .nextWeek)
                case .month(let year, let month):
                    switch selectedPortion {
                    case .early:
                        return TodoDateSelection(kind: .month, year: year, month: month, portion: .early)
                    case .mid:
                        return TodoDateSelection(kind: .month, year: year, month: month, portion: .mid)
                    case .late:
                        return TodoDateSelection(kind: .month, year: year, month: month, portion: .late)
                    case .specificDate:
                        guard let selectedDate, let monthScope, monthScope.contains(selectedDate) else {
                            return nil
                        }
                        let picked = calendar.dateComponents([.year, .month, .day], from: selectedDate)
                        guard let pickedYear = picked.year, let pickedMonth = picked.month, let pickedDay = picked.day else {
                            return nil
                        }
                        return TodoDateSelection(
                            kind: .month,
                            year: pickedYear,
                            month: pickedMonth,
                            portion: .date,
                            day: pickedDay
                        )
                    case .whole, nil:
                        return TodoDateSelection(kind: .month, year: year, month: month, portion: .all)
                    }
                }
            }
        }
        """#)
    }

    // Views/Main/TodoCompletionDateSheet.swift:63-73 at 8756773e
    func testN8() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "Views/Main/TodoCompletionDateSheet.swift", #"""
        struct Fixture {
            private var selectedCivilDate: String {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = .current
                let components = calendar.dateComponents([.year, .month, .day], from: selectedDate)
                return String(
                    format: "%04d-%02d-%02d",
                    components.year ?? 0,
                    components.month ?? 0,
                    components.day ?? 0
                )
            }
        }
        """#)
    }

    // App/CaptureExactTodoToolIntent.swift:61-86 at 8756773e
    func testN11() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "App/CaptureExactTodoToolIntent.swift", #"""
        struct Fixture {
            private func makeRequest(title: String, calendar: Calendar) -> CustomTodoCreationRequest {
                let year = calendar.component(.year, from: day)
                let month = calendar.component(.month, from: day)
                let dayOfMonth = calendar.component(.day, from: day)
                let window = DateSelection.resolve(
                    chip: .month(year: year, month: month),
                    portion: .specificDate,
                    selectedDate: day,
                    calendar: calendar
                )
                return CustomTodoCreationRequest(
                    title: title,
                    memberIds: [],
                    subjectKind: .family,
                    guideId: nil,
                    windowStart: window.windowStart,
                    windowEnd: window.windowEnd,
                    precision: window.precision,
                    dueAt: nil,
                    selection: TodoDateSelection(
                        kind: .month, year: year, month: month, portion: .date, day: dayOfMonth
                    ),
                    today: clock.now().isoDateString,
                    firstWeekday: calendar.firstWeekday
                )
            }
        }
        """#)
    }
}
