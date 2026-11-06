import Foundation
import Testing
@testable import Parentodo

extension GuideShiftNotificationTests {
        /// Full us_ca_grade_8 guide — all 12 items, matching the bundled JSON exactly.
    static func makeFullUSCA8thGuide() -> Guide {
            let items: [GuideItem] = [
                GuideItem(
                    id: "us_ca_g8_01", title: "First day of school",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8, month: -1),
                        windowDuration: .portion(.mid)
                    ),
                    sortOrder: 1, taskType: .annualCalendarEvent
                ),
                GuideItem(
                    id: "us_ca_g8_02", title: "Back-to-School Night",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8),
                        target: DateComponents(day: 10),
                        windowDuration: .components(DateComponents(day: 14))
                    ),
                    sortOrder: 2, taskType: .annualCalendarEvent
                ),
                GuideItem(
                    id: "us_ca_g8_03", title: "Fall parent-teacher conferences",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8, month: 1),
                        windowDuration: .portion(.mid)
                    ),
                    sortOrder: 3, taskType: .annualCalendarEvent
                ),
                GuideItem(
                    id: "us_ca_g8_04", title: "Thanksgiving break",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8, month: 2),
                        target: DateComponents(day: 25),
                        windowDuration: .components(DateComponents(day: 5))
                    ),
                    sortOrder: 4, taskType: .annualCalendarEvent
                ),
                GuideItem(
                    id: "us_ca_g8_05", title: "Winter break",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8, month: 3),
                        target: DateComponents(day: 20),
                        windowDuration: .components(DateComponents(day: 14))
                    ),
                    sortOrder: 5, taskType: .annualCalendarEvent
                ),
                GuideItem(
                    id: "us_ca_g8_06", title: "Second semester starts",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8, month: 4),
                        target: DateComponents(day: 6),
                        windowDuration: .components(DateComponents(day: 5))
                    ),
                    sortOrder: 6, taskType: .annualCalendarEvent
                ),
                GuideItem(
                    id: "us_ca_g8_07", title: "High school application deadline",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8, month: 5),
                        target: DateComponents(day: 1),
                        windowDuration: .components(DateComponents(day: 14))
                    ),
                    sortOrder: 7, taskType: .annualCalendarEvent
                ),
                GuideItem(
                    id: "us_ca_g8_08", title: "CAASPP/SBAC state testing",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8, month: 7),
                        windowDuration: .components(DateComponents(month: 1))
                    ),
                    sortOrder: 8, taskType: .annualCalendarEvent
                ),
                GuideItem(
                    id: "us_ca_g8_09", title: "Spring break",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8, month: 6),
                        target: DateComponents(day: 25),
                        windowDuration: .components(DateComponents(day: 10))
                    ),
                    sortOrder: 9, taskType: .annualCalendarEvent
                ),
                GuideItem(
                    id: "us_ca_g8_10", title: "Field Day / Spring event",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8, month: 8),
                        target: DateComponents(weekOfMonth: 2),
                        windowDuration: .components(DateComponents(day: 7))
                    ),
                    sortOrder: 10, taskType: .annualCalendarEvent
                ),
                GuideItem(
                    id: "us_ca_g8_11", title: "8th grade promotion / graduation",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8, month: 9),
                        target: DateComponents(day: 5),
                        windowDuration: .components(DateComponents(day: 10))
                    ),
                    sortOrder: 11, taskType: .annualCalendarEvent
                ),
                GuideItem(
                    id: "us_ca_g8_12", title: "Last day of school",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(year: 8, month: 9),
                        target: DateComponents(day: 12),
                        windowDuration: .components(DateComponents(day: 5))
                    ),
                    sortOrder: 12, taskType: .annualCalendarEvent
                )
            ]

            return Guide(
                id: "us_ca_grade_8",
                anchorType: .schoolEntryDate,
                schoolSystem: SchoolSystem(entryMonth: 9, entryDay: 1, birthYearOffset: 6),
                title: "8th Grade (California)",
                subtitle: "Major events for 8th grade in California",
                icon: "🇺🇸",
                items: items
            )
        }
}
