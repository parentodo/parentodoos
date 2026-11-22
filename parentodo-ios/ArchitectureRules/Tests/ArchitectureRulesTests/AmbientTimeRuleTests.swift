import XCTest
@testable import architecture_check

final class AmbientTimeRuleTests: XCTestCase {
    // 4de35227^ Store/FamilyDataStoreLifecycle.swift: the status filter compared Gregorian
    // strings in the device calendar, the bug 4de35227 fixed.
    func testDeviceCalendarAndNowDefaultsAreRejected() throws {
        let found = try violations(at: "Store/FamilyDataStoreLifecycle.swift", """
        extension FamilyDataStore {
            func filteredTodos(for period: StatusPeriod, calendar: Calendar = .current, now: Date = Date()) -> [Todo] {
                todos
            }
        }
        """)
        XCTAssertEqual(count("NO_AMBIENT_CALENDAR", in: found), 1)
        XCTAssertEqual(count("NO_RAW_NOW", in: found), 1)
    }

    // 76043383^ App/SiriDialog.swift: Siri spoke dates in the device calendar.
    func testCalendarCurrentDefaultInAppIsRejected() throws {
        let found = try violations(at: "App/SiriDialog.swift", """
        enum SiriDialog {
            static func spokenDate(_ date: Date, spoken: String, deviceCalendar: Calendar = .current) -> String {
                ""
            }
        }
        """)
        XCTAssertEqual(count("NO_AMBIENT_CALENDAR", in: found), 1)
    }

    func testTimeZoneCurrentIsRejected() throws {
        let found = try violations(at: "Models/Policy.swift", "let zone = TimeZone.current")
        XCTAssertEqual(count("NO_AMBIENT_CALENDAR", in: found), 1)
    }

    // 5403841a ViewModels/OnboardingFlowViewModel.swift: a child whose birthday fails to
    // parse is saved as born today.
    func testNowFallbackIsReportedOnceUnderItsOwnRule() throws {
        let found = try violations(at: "ViewModels/OnboardingFlowViewModel.swift", """
        @Observable
        final class OnboardingFlowViewModel {
            func member(_ child: ChildInfo) -> Member {
                Member(birthDate: Self.dateFormatter.date(from: child.birthday) ?? Date())
            }
        }
        """)
        XCTAssertEqual(count("NO_NOW_FALLBACK", in: found), 1)
        XCTAssertEqual(count("NO_RAW_NOW", in: found), 0)
    }

    func testNowFormsAreRejected() throws {
        let found = try violations(at: "Models/Policy.swift", """
        struct Policy {
            let provider: () -> Date = Date.init
            var stamp: Date = .now
            func today() -> Date { Date.now }
            func later(_ value: Date?) -> Date { value ?? .now }
        }
        """)
        XCTAssertEqual(count("NO_RAW_NOW", in: found), 3)
        XCTAssertEqual(count("NO_NOW_FALLBACK", in: found), 1)
    }

    func testFixedDatesAreAccepted() throws {
        let found = try violations(at: "Models/Policy.swift", """
        struct Policy {
            let epoch = Date(timeIntervalSince1970: 0)
            let other = Date.init(timeIntervalSince1970: 1)
            let past = Date.distantPast
            func now(clock: AppClock) -> Date { clock.now() }
        }
        """)
        XCTAssertEqual(found.filter { $0.ruleID.hasPrefix("NO_") }.count, 0)
    }

    // The NO_RAW_NOW and NO_AMBIENT_CALENDAR fix text sends Views here.
    func testViewReadingTheEnvironmentClockAndPreviewWithFixedDateAreAccepted() throws {
        let found = try violations(at: "Views/Main/TodoCompletionDateSheet.swift", """
        struct TodoCompletionDateSheet: View {
            @Environment(\\.appClock) private var clock
            @State private var selected: Date?
            var body: some View {
                DatePicker("Done", selection: .constant(selected ?? clock.now()), in: ...clock.now())
                    .accessibilityIdentifier("todo-completion-date")
                    .environment(\\.calendar, clock.calendar())
                    .onAppear { selected = clock.now() }
            }
        }
        #Preview { TodoCompletionDateSheet(start: Date(timeIntervalSince1970: 1_767_225_600)) }
        """)
        XCTAssertTrue(found.isEmpty, "\(found.map(\.ruleID))")
    }

    func testClockSeamFileMayReadTheDevice() throws {
        let found = try violations(at: "App/AppClock+Device.swift", """
        extension AppClock {
            static let device = AppClock(now: { Date() }, calendar: { Calendar.current })
        }
        """)
        XCTAssertTrue(found.isEmpty, "\(found.map(\.ruleID))")
    }

    func testDeviceClockIsOnlyReferencedFromApp() throws {
        let models = try violations(at: "Models/Policy.swift", "let today = AppClock.device.now()")
        let app = try violations(at: "App/RootView.swift", "let clock = AppClock.device")
        XCTAssertEqual(count("CLOCK_DEVICE_ONLY_IN_APP", in: models), 1)
        XCTAssertEqual(count("CLOCK_DEVICE_ONLY_IN_APP", in: app), 0)
    }

    // 531a63e8 Views/Main/TodoCompletionDateSheet.swift builds its own Gregorian calendar.
    func testGregorianCalendarComesFromOneFactory() throws {
        let view = try violations(at: "Views/Main/TodoCompletionDateSheet.swift", """
        struct TodoCompletionDateSheet: View {
            private let calendar = Calendar(identifier: .gregorian)
            var body: some View { EmptyView() }
        }
        """)
        let factory = try violations(at: "Models/Calendar+Gregorian.swift", """
        extension Calendar {
            static func gregorian(matching device: Calendar) -> Calendar { Calendar(identifier: .gregorian) }
        }
        """)
        XCTAssertEqual(count("ONE_GREGORIAN_FACTORY", in: view), 1)
        XCTAssertEqual(count("ONE_GREGORIAN_FACTORY", in: factory), 0)
    }
}
