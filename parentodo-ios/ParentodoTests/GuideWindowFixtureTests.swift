// replay-pin: 02c0cc47db0f
import Foundation
import Testing
@testable import Parentodo

@Suite("Shared Guide window fixture")
struct GuideWindowFixtureTests {
    struct Row: Decodable, CustomTestStringConvertible {
        let source: String
        let anchor: String
        let rule: ScheduleRule
        let windowStart: String
        let windowEnd: String
        let precision: Precision

        var testDescription: String { "\(source) from \(anchor)" }

        enum CodingKeys: String, CodingKey {
            case source, anchor, rule, precision
            case windowStart = "window_start"
            case windowEnd = "window_end"
        }
    }

    private struct Fixture: Decodable {
        let cases: [Row]
    }

    static let rows: [Row] = (try? loadRows()) ?? []

    // replay-path: functions/test/fixtures/guide-window-fixture.json
    static func fixtureURL(from testFile: String = #filePath) throws -> URL {
        var dir = URL(fileURLWithPath: testFile).deletingLastPathComponent()
        for _ in 0..<6 {
            let candidate = dir.appendingPathComponent("functions/test/fixtures/guide-window-fixture.json")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            dir.deleteLastPathComponent()
        }
        throw CocoaError(.fileNoSuchFile)
    }

    private static func loadRows() throws -> [Row] {
        try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: fixtureURL())).cases
    }

    @Test("the fixture is readable from the repository")
    func fixtureLoads() {
        #expect(Self.rows.count > 200)
    }

    @Test("the creation path in the device time zone reproduces the fixture", arguments: rows)
    func creationPath(row: Row) throws {
        let anchor = try #require(Date.fromISODateString(row.anchor))
        let window = ScheduleResolver.resolve(anchor: anchor, rule: row.rule)
        #expect(window.windowStart == row.windowStart)
        #expect(window.windowEnd == row.windowEnd)
        #expect(window.precision == row.precision)
    }

    @Test("the shift replay baseline from the civil anchor reproduces the fixture", arguments: rows)
    func shiftReplay(row: Row) throws {
        let anchor = try #require(CivilDatePolicy.parse(row.anchor))
        let window = ScheduleShiftReplay.baselineWindow(anchor: anchor, rule: row.rule)
        #expect(window.windowStart == row.windowStart)
        #expect(window.windowEnd == row.windowEnd)
        #expect(window.precision == row.precision)
    }

    @Test("a targeted shift replay baseline is due at the civil day's UTC noon")
    func targetedReplayDueAtCivilNoon() throws {
        let anchor = try #require(CivilDatePolicy.parse("2027-03-10"))
        for target in [DateComponents(day: 20), DateComponents(weekOfMonth: 2), DateComponents(month: 9, day: 1)] {
            let rule = ScheduleRule(distance: DateComponents(month: 1), target: target)
            let window = ScheduleShiftReplay.baselineWindow(anchor: anchor, rule: rule)
            #expect(window.dueAt == CivilDatePolicy.parse(window.windowStart))
        }
    }
}
