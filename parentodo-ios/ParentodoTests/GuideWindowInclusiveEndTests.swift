import Foundation
import Testing
@testable import Parentodo

@Suite("Guide window ends are inclusive")
struct GuideWindowInclusiveEndTests {
    private static let anchor = Date.fromISODateString("2027-03-01")!

    @Test("a component duration covers exactly that many days, last day included",
          arguments: [
              (DateComponents(day: 7), "2027-03-07"),
              (DateComponents(day: 14), "2027-03-14"),
              (DateComponents(month: 1), "2027-03-31"),
          ])
    func resolverEndsOnLastCoveredDay(duration: DateComponents, expectedEnd: String) {
        let rule = ScheduleRule(distance: DateComponents(), windowDuration: .components(duration))
        let window = ScheduleResolver.resolve(anchor: Self.anchor, rule: rule)
        #expect(window.windowStart == "2027-03-01")
        #expect(window.windowEnd == expectedEnd)
    }

    @Test("the shift replay baseline matches the resolver",
          arguments: [DateComponents(day: 7), DateComponents(day: 14), DateComponents(month: 1)])
    func replayMatchesResolver(duration: DateComponents) {
        let rule = ScheduleRule(distance: DateComponents(), windowDuration: .components(duration))
        let replay = ScheduleShiftReplay.baselineWindow(anchor: Self.anchor, rule: rule)
        let resolved = ScheduleResolver.resolve(anchor: Self.anchor, rule: rule)
        #expect(replay.windowStart == resolved.windowStart)
        #expect(replay.windowEnd == resolved.windowEnd)
    }

    @Test("inclusive windows keep their period and month labels",
          arguments: [
              ("2027-03-14", Precision.period, "Mar 1, ~2 weeks"),
              ("2027-03-21", Precision.period, "Mar 1, ~3 weeks"),
              ("2027-03-05", Precision.period, "Mar 1, ~5 days"),
              ("2027-03-31", Precision.month, "March"),
          ])
    func formatterLabels(windowEnd: String, precision: Precision, label: String) {
        let text = WindowDisplayFormatter.format(
            windowStart: "2027-03-01", windowEnd: windowEnd, precision: precision,
            currentYear: 2027, locale: Locale(identifier: "en_US")
        )
        #expect(text == label)
    }
}
