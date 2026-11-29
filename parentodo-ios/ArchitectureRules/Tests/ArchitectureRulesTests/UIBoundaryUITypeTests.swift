import XCTest
@testable import architecture_check

// A UI type stays in the UI paths: a ViewModel or View extension moved into Store/ or Models/ keeps its logic in the UI type.
final class UIBoundaryUITypeTests: XCTestCase {
    private let rule = "UI_TYPE_STAYS_IN_UI"

    static let dateSelection = #"""
import Foundation

extension NewEditViewModel {
    struct DatePrefill {
        let chip: DateChipCategory
        let portion: MonthPortionSelection?
        let date: Date?
    }

    /// Month chip scope: first day 00:00 ... last second of the month.
    /// nil for every non-month chip.
    var monthScope: ClosedRange<Date>? {
        guard case .month(let year, let month) = selectedChip else { return nil }
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let nextMonthStart = calendar.addingCivilMonths(1, to: start),
              let end = calendar.date(byAdding: .second, value: -1, to: nextMonthStart)
        else { return nil }
        return start...end
    }

    /// Picker seed: today when the chip is the current month, otherwise day 1 of that month.
    var datePickerSeedDate: Date {
        let now = clock.now()
        guard case .month(let year, let month) = selectedChip else { return now }
        let today = calendar.dateComponents([.year, .month], from: now)
        if today.year == year, today.month == month { return calendar.startOfDay(for: now) }
        return calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? now
    }

    var datePickerSelection: Date {
        selectedDate ?? datePickerSeedDate
    }

    var isSpecificDateSelectionIncomplete: Bool {
        selectedPortion == .specificDate && selectedDate == nil
    }

    func selectChip(_ chip: DateChipCategory) {
        selectedChip = chip
        selectedDate = nil
        showCalendarPicker = false
        selectedPortion = chip.isMonth ? .whole : nil
    }

    func selectPortion(_ portion: MonthPortionSelection) {
        selectedPortion = portion
        showCalendarPicker = portion == .specificDate
    }

    func selectSpecificDate(_ date: Date) {
        selectedDate = date
    }

    static func prefillDateSelection(
        for todo: Todo,
        today: Date,
        calendar: Calendar = .current
    ) -> DatePrefill? {
        let fixedCandidates = [
            DatePrefill(chip: .today, portion: nil, date: nil),
            DatePrefill(chip: .tomorrow, portion: nil, date: nil),
            DatePrefill(chip: .thisWeek, portion: nil, date: nil),
            DatePrefill(chip: .nextWeek, portion: nil, date: nil)
        ]
        if let fixed = fixedCandidates.first(where: {
            matches($0, todo: todo, today: today, calendar: calendar)
        }) {
            return fixed
        }

        guard let start = Date.fromISODateString(todo.windowStart) else {
            return nil
        }
        let components = calendar.dateComponents([.year, .month], from: start)
        guard let year = components.year, let month = components.month else {
            return nil
        }
        let monthChip = DateChipCategory.month(year: year, month: month)
        let monthCandidates = [
            DatePrefill(chip: monthChip, portion: .whole, date: nil),
            DatePrefill(chip: monthChip, portion: .early, date: nil),
            DatePrefill(chip: monthChip, portion: .mid, date: nil),
            DatePrefill(chip: monthChip, portion: .late, date: nil),
            DatePrefill(chip: monthChip, portion: .specificDate, date: start)
        ]
        return monthCandidates.first(where: {
            matches($0, todo: todo, today: today, calendar: calendar)
        })
    }

    private static func matches(
        _ prefill: DatePrefill,
        todo: Todo,
        today: Date,
        calendar: Calendar
    ) -> Bool {
        let resolved = DateSelection.resolve(
            chip: prefill.chip,
            portion: prefill.portion,
            selectedDate: prefill.date,
            calendar: calendar,
            today: today
        )
        return resolved.windowStart == todo.windowStart
            && resolved.windowEnd == todo.windowEnd
            && resolved.precision == todo.precision
    }
}
"""#

    private func expectCount(_ expected: Int, files: [String: String], line: UInt = #line) throws {
        XCTAssertEqual(count(rule, in: try violations(files: files)), expected, "\(files.keys.sorted())", line: line)
    }

    // MARK: The reviewer's move and the fixtures of the review

    func testViewModelDateSelectionMovedToStoreIsRed() throws {
        try expectCount(1, files: ["Store/NewEditViewModel+DateSelection.swift": Self.dateSelection])
        try expectCount(1, files: ["Models/NewEditViewModel+DateSelection.swift": Self.dateSelection])
    }

    func testTheSameTextInViewModelsIsGreen() throws {
        try expectCount(0, files: ["ViewModels/NewEditViewModel+DateSelection.swift": Self.dateSelection])
    }

    func testExtensionOfAViewModelOutsideTheUIPathsIsRed() throws {
        let source = "extension HomeViewModel { func f() { _ = loader.load() } }"
        for path in ["Store/HomeViewModel+Guides.swift", "Models/HomeViewModel+X.swift", "Repositories/X.swift", "App/Session.swift"] {
            try expectCount(1, files: [path: source])
        }
    }

    func testExtensionOfAViewOutsideTheUIPathsIsRed() throws {
        try expectCount(1, files: ["Models/SplashView+Logic.swift": "extension SplashView { var ready: Bool { true } }"])
        try expectCount(1, files: ["App/Session.swift": "extension RootView { func g() { _ = userRepository } }"])
        try expectCount(1, files: ["App/AppState.swift": "extension SplashView { func g() { _ = store.activeGuides } }"])
    }

    func testTheSameExtensionsInsideTheUIPathsAreGreen() throws {
        let source = "extension HomeViewModel { func f() {} }\nextension SplashView { func g() {} }\nextension RootView { func h() {} }"
        for path in ["Views/X.swift", "ViewModels/X.swift", "DesignSystem/X.swift", "App/RootView.swift"] {
            try expectCount(0, files: [path: source])
        }
    }

    // MARK: Declaring a UI type

    func testDeclaringAViewOrViewModelOutsideTheUIPathsIsRed() throws {
        for kind in ["struct", "class", "enum", "actor", "protocol"] {
            try expectCount(1, files: ["Store/FooViewModel.swift": "\(kind) FooViewModel {}"])
            try expectCount(1, files: ["Models/FooView.swift": "\(kind) FooView {}"])
            try expectCount(0, files: ["ViewModels/FooViewModel.swift": "\(kind) FooViewModel {}"])
            try expectCount(0, files: ["Views/FooView.swift": "\(kind) FooView {}"])
        }
        try expectCount(1, files: ["Store/X.swift": "struct Outer { struct InnerView {} }"])
        try expectCount(1, files: ["App/ParentodoApp.swift": "struct SideView {}"])
    }

    func testNamesThatOnlyContainViewAreNotUITypes() throws {
        try expectCount(0, files: ["Store/X.swift": "struct Overview {}\nstruct ViewState {}\nstruct ViewModelFactory {}\nextension Overview {}"])
    }

    // MARK: Types declared in the UI paths

    func testExtensionOfAnyTypeDeclaredInAUIPathIsRedOutsideIt() throws {
        for ui in ["Views/GuideCard.swift", "ViewModels/GuideCard.swift", "DesignSystem/GuideCard.swift", "App/RootView.swift"] {
            try expectCount(1, files: [ui: "struct GuideCard {}", "Store/GuideCard+Logic.swift": "extension GuideCard { func f() {} }"])
        }
        try expectCount(1, files: ["Views/Screen.swift": "struct Screen { enum Mode {} }", "Store/Mode.swift": "extension Screen.Mode { var x: Int { 1 } }"])
        try expectCount(1, files: ["Views/Screen.swift": "protocol Pickable {}", "Models/X.swift": "extension Pickable { func f() {} }"])
    }

    func testExtensionOfATypeDeclaredInAUIPathIsGreenInsideTheUIPaths() throws {
        try expectCount(0, files: ["Views/GuideCard.swift": "struct GuideCard {}", "ViewModels/GuideCard+X.swift": "extension GuideCard { func f() {} }"])
        try expectCount(0, files: ["Views/GuideCard.swift": "struct GuideCard {}\nextension GuideCard { func f() {} }"])
    }

    func testOnlyRootViewItselfIsAUIFileInApp() throws {
        try expectCount(0, files: ["App/RootViewSupport.swift": "struct Plain {}", "Store/X.swift": "extension Plain { func f() {} }"])
        try expectCount(1, files: ["App/RootView.swift": "struct Plain {}", "Store/X.swift": "extension Plain { func f() {} }"])
    }

    func testTheAppTypeOfTheAssemblyFileIsExtendedInStoreAsAUIType() throws {
        let app = "@main struct ParentodoApp: App { var body: some Scene { WindowGroup { RootView() } } }"
        try expectCount(0, files: ["App/ParentodoApp.swift": app])
        try expectCount(0, files: ["App/ParentodoApp.swift": app + "\nextension ParentodoApp { func g() {} }"])
        try expectCount(1, files: ["App/ParentodoApp.swift": app, "Store/X.swift": "extension ParentodoApp { func f() {} }"])
        try expectCount(1, files: ["Store/ParentodoApp.swift": app])
    }

    func testTheExtendedNameIsTheLastComponentWithGenericsAndBackticksLookedThrough() throws {
        for extended in ["Models.HomeViewModel", "`HomeViewModel`", "Parentodo.RootView"] {
            try expectCount(1, files: ["Store/X.swift": "extension \(extended) { func f() {} }"])
        }
    }

    // MARK: Greens

    func testExtensionsOfEngineAndFrameworkTypesStayGreenInTheEngine() throws {
        let source = "extension FamilyDataStore { func f() {} }\nextension Todo { var x: Int { 1 } }\nextension Array { func g() {} }\nextension Calendar { func h() {} }"
        for path in ["Store/X.swift", "Models/X.swift"] {
            try expectCount(0, files: [path: source])
        }
    }

    func testAppTypeAndFrameworkExtensionsInTheDesignSystemStayGreen() throws {
        try expectCount(0, files: ["App/ParentodoApp.swift": "@main struct ParentodoApp: App { var body: some Scene { WindowGroup { RootView() } } }"])
        try expectCount(0, files: ["DesignSystem/X.swift": "extension Color { static let a = Color.red }\nextension View { func f() -> some View { self } }\nextension ShapeStyle {}"])
    }

    func testTheRuleIsAHardBan() {
        XCTAssertFalse(LayerConfig.ratchetedRuleIDs.contains(rule))
    }
}
