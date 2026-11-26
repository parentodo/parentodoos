import Foundation
import Testing
@testable import Parentodo

/// F-1: the three app sites that add years and months must give the server's date for every row in
/// Fixtures/CivilMonth/vectors.json (scripts/tools/generate-civil-month-vectors.js runs the server code).
/// Foundation clamps Feb 29 after the year and again after the month, so Feb 29 + 1 year 1 month lands a day early.
@Suite("Civil month math: the app sites give the server's dates")
struct CivilMonthVectorTests {
    private static let utc = TimeZone(identifier: "UTC") ?? .gmt

    @Test("a stored offset applied to a date (applyingAsSingleTodoOffset) gives the server's date")
    func offsetRows() throws {
        let file = try CivilMonthVectorFile.load()
        #expect(!file.offset.isEmpty)
        var differing: [String] = []
        for row in file.offset {
            let date = try #require(CivilDatePolicy.parse(row.date))
            let offset = DateComponents(year: row.year, month: row.month, day: row.day)
            let swift = offset.applyingAsSingleTodoOffset(to: date).map(CivilDatePolicy.format) ?? "nil"
            if swift != row.expect {
                differing.append("\(row.date) +\(row.year)y\(row.month)m\(row.day)d server \(row.expect) swift \(swift)")
            }
        }
        #expect(differing.isEmpty, "\(differing.count) of \(file.offset.count) rows differ:\n\(differing.joined(separator: "\n"))")
    }

    @Test("a Guide distance (ScheduleResolver.resolve) gives the server's window start")
    func distanceRows() throws {
        let file = try CivilMonthVectorFile.load()
        #expect(!file.distance.isEmpty)
        var differing: [String] = []
        for row in file.distance {
            let anchor = try #require(CivilDatePolicy.parse(row.anchor))
            let rule = ScheduleRule(distance: DateComponents(year: row.year, month: row.month))
            let swift = ScheduleResolver.resolve(anchor: anchor, rule: rule, timeZone: Self.utc).windowStart
            if swift != row.expect {
                differing.append("\(row.anchor) +\(row.year)y\(row.month)m server \(row.expect) swift \(swift)")
            }
        }
        #expect(differing.isEmpty, "\(differing.count) of \(file.distance.count) rows differ:\n\(differing.joined(separator: "\n"))")
    }

    @Test("the shift path's baseline (ScheduleShiftReplay.baselineWindow) gives the server's distance and duration windows")
    func baselineRows() throws {
        let file = try CivilMonthVectorFile.load()
        var differing: [String] = []
        for row in file.distance {
            let anchor = try #require(CivilDatePolicy.parse(row.anchor))
            let rule = ScheduleRule(distance: DateComponents(year: row.year, month: row.month))
            let swift = ScheduleShiftReplay.baselineWindow(anchor: anchor, rule: rule).windowStart
            if swift != row.expect {
                differing.append("distance \(row.anchor) +\(row.year)y\(row.month)m server \(row.expect) swift \(swift)")
            }
        }
        for row in file.duration {
            let anchor = try #require(CivilDatePolicy.parse(row.anchor))
            let rule = ScheduleRule(
                distance: DateComponents(),
                windowDuration: .components(DateComponents(year: row.year, month: row.month))
            )
            let window = ScheduleShiftReplay.baselineWindow(anchor: anchor, rule: rule)
            let swift = "\(window.windowStart)..\(window.windowEnd)"
            let server = "\(row.expectStart)..\(row.expectEnd)"
            if swift != server {
                differing.append("duration \(row.anchor) for \(row.year)y\(row.month)m server \(server) swift \(swift)")
            }
        }
        #expect(differing.isEmpty, "\(differing.count) rows differ:\n\(differing.joined(separator: "\n"))")
    }

    @Test("a window duration (ScheduleResolver.resolve with a components duration) gives the server's window")
    func durationRows() throws {
        let file = try CivilMonthVectorFile.load()
        #expect(!file.duration.isEmpty)
        var differing: [String] = []
        for row in file.duration {
            let anchor = try #require(CivilDatePolicy.parse(row.anchor))
            let rule = ScheduleRule(
                distance: DateComponents(),
                windowDuration: .components(DateComponents(year: row.year, month: row.month))
            )
            let window = ScheduleResolver.resolve(anchor: anchor, rule: rule, timeZone: Self.utc)
            let swift = "\(window.windowStart)..\(window.windowEnd)"
            let server = "\(row.expectStart)..\(row.expectEnd)"
            if swift != server {
                differing.append("\(row.anchor) for \(row.year)y\(row.month)m server \(server) swift \(swift)")
            }
        }
        #expect(differing.isEmpty, "\(differing.count) of \(file.duration.count) rows differ:\n\(differing.joined(separator: "\n"))")
    }

    /// F-6 (no-duration part): with no window duration the server writes start..start after an anchored move, so a
    /// one-day Guide Todo stays one day (G36). Rules with a duration pin today's shared server and iOS end.
    @Test("an anchored replay with a stored offset (ScheduleShiftReplay.window) gives the server's window")
    func anchoredRows() throws {
        let file = try CivilMonthVectorFile.load()
        #expect(!file.anchored.isEmpty)
        var differing: [String] = []
        for row in file.anchored {
            let anchor = try #require(CivilDatePolicy.parse(row.anchor))
            let rule = ScheduleRule(
                distance: DateComponents(),
                windowDuration: row.duration.map { .components(Self.components($0)) }
            )
            let window = ScheduleShiftReplay.window(anchor: anchor, rule: rule, offset: Self.components(row.offset))
            let swift = window.map { "\($0.windowStart)..\($0.windowEnd)" } ?? "nil"
            let server = "\(row.expectStart)..\(row.expectEnd)"
            if swift != server {
                differing.append("\(row.anchor) duration \(row.duration ?? [:]) offset \(row.offset) server \(server) swift \(swift)")
            }
        }
        #expect(differing.isEmpty, "\(differing.count) of \(file.anchored.count) rows differ:\n\(differing.joined(separator: "\n"))")
    }

    private static func components(_ fields: [String: Int]) -> DateComponents {
        DateComponents(year: fields["year"], month: fields["month"], day: fields["day"])
    }
}

private final class CivilMonthBundleToken {}

private struct CivilMonthVectorFile: Decodable {
    struct OffsetRow: Decodable {
        let date: String
        let year: Int
        let month: Int
        let day: Int
        let expect: String
    }

    struct DistanceRow: Decodable {
        let anchor: String
        let year: Int
        let month: Int
        let expect: String
    }

    struct DurationRow: Decodable {
        let anchor: String
        let year: Int
        let month: Int
        let expectStart: String
        let expectEnd: String
    }

    struct AnchoredRow: Decodable {
        let anchor: String
        let duration: [String: Int]?
        let offset: [String: Int]
        let expectStart: String
        let expectEnd: String
    }

    let version: Int
    let offset: [OffsetRow]
    let distance: [DistanceRow]
    let duration: [DurationRow]
    let anchored: [AnchoredRow]

    static func load() throws -> CivilMonthVectorFile {
        let url = try #require(
            Bundle(for: CivilMonthBundleToken.self)
                .url(forResource: "Fixtures", withExtension: nil)?
                .appendingPathComponent("CivilMonth/vectors.json"),
            "no Fixtures/CivilMonth/vectors.json in the test bundle"
        )
        return try JSONDecoder().decode(CivilMonthVectorFile.self, from: Data(contentsOf: url))
    }
}
