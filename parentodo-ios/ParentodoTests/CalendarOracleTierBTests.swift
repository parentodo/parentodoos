import Foundation
import Testing
@testable import Parentodo

// Calendar oracle on iOS, tier B (design-calendar-v2 section 11.2): every chunk of O1, O2 (soloRelative) and O3
// over every day 1900-2100 (FULL), O6 under minimumDaysInFirstWeek 1-7, and O8/O9 over the CORE 28-year cycle,
// against digests.json, anchored.json and sequences.json. Off by default; run with
// TEST_RUNNER_CALENDAR_ORACLE_TIER=B on the xcodebuild command line. Each case fans its columns out over the cores
// and must stay under the test plan's 60 s allowance per test on an Intel Mac too. One O3 case per delta (every length)
// took 54-59 s there and m11 ran out, so O2 and O3 take one case per (delta, length).

@Suite("Calendar oracle on iOS, tier B", .serialized, .enabled(if: CalendarOracle.tierB))
struct CalendarOracleTierBTests {
    static let digests = try? CalendarOracle.decode(CalendarOracle.Digests.self, "digests.json")
    static let allLabels = digests?.deltas.all ?? []
    static let windowLabels = digests?.deltas.window ?? []
    static let lengths = digests?.lengths ?? []
    static let anchored = try? CalendarOracle.decode(CalendarOracle.Anchored.self, "anchored.json")
    static let sequences = try? CalendarOracle.decode(CalendarOracle.Sequences.self, "sequences.json")
    /// FULL split by decade: a chunk never spans two decades, so the jobs' chunks merge without overlap.
    static let decades: [[String]] = Dictionary(grouping: CalendarOracle.full, by: CalendarOracle.decade)
        .sorted { $0.key < $1.key }.map(\.value)

    static func check(_ name: String, _ chunks: CalendarOracle.Chunks, oracle: [String: String]) throws {
        CalendarOracle.dump(name, results: chunks.digests, oracle: oracle, rows: chunks.rows)
        try CalendarOracleTests.check("chunks", chunks.digests, oracle)
    }

    static func gather(_ name: String, rows: Int, _ jobs: [@Sendable () -> CalendarOracle.Chunks]) async -> CalendarOracle.Chunks {
        await CalendarOracle.timed(name, rows: rows) {
            await withTaskGroup(of: CalendarOracle.Chunks.self) { group in
                for job in jobs { group.addTask(operation: job) }
                var all = CalendarOracle.Chunks()
                for await part in group { all.merge(part) }
                return all
            }
        }
    }

    @Test("O1 FULL: one delta over every day 1900-2100", arguments: allLabels)
    func o1(_ label: String) async throws {
        let digests = try #require(Self.digests)
        let jobs: [@Sendable () -> CalendarOracle.Chunks] = Self.decades.map { days in
            { OracleRows.o1Column(label: label, days: days) { "O1|\(label)|\(CalendarOracle.decade($0))" } }
        }
        let chunks = await Self.gather("tierB.O1.\(label)", rows: CalendarOracle.full.count, jobs)
        try Self.check("B-O1-" + label, chunks, oracle: digests.chunks.filter {
            $0.key.hasPrefix("O1|\(label)|") || $0.key.hasPrefix("O10|O1|\(label)|")
        })
    }

    /// One (form, delta, length) over every day.
    static func windows(_ form: OracleRows.Form, _ label: String, _ length: Int) async throws {
        let digests = try #require(Self.digests)
        let jobs: [@Sendable () -> CalendarOracle.Chunks] = Self.decades.map { days in
            {
                OracleRows.windowColumn(form, label: label, length: length, days: days) { op, start in
                    "\(op)|\(label)|\(length)|\(CalendarOracle.decade(start))"
                }
            }
        }
        let chunks = await Self.gather("tierB.\(form.rawValue).\(label).\(length)", rows: CalendarOracle.full.count, jobs)
        let prefix = "\(form.op)|\(label)|\(length)|"
        let oracle = digests.chunks.filter { key, _ in key.hasPrefix(prefix) || key.hasPrefix("O10|" + prefix) }
        try Self.check("B-\(form.op)-\(label)-\(length)", chunks, oracle: oracle)
    }

    @Test("O2 soloRelative FULL: one window delta and length over every day", arguments: windowLabels, lengths)
    func guideWindows(_ label: String, _ length: Int) async throws {
        try await Self.windows(.guideSolo, label, length)
    }

    /// The Custom new start reads the device zone, so these cases hold the process-wide gate.
    @Test("O3 FULL: one Custom stepper delta and length over every day", ProcessWideStateSerialized(), arguments: windowLabels, lengths)
    func customWindows(_ label: String, _ length: Int) async throws {
        try await Self.windows(.custom, label, length)
    }

    @Test("O8 CORE: anchored moves of one bundle rule over the 28-year cycle", arguments: 0..<89)
    func anchoredMoves(_ ruleIndex: Int) async throws {
        let anchored = try #require(Self.anchored)
        let rule = anchored.rules[ruleIndex]
        let jobs: [@Sendable () -> CalendarOracle.Chunks] = anchored.offsets.map { label in
            { OracleRows.o8Column(ruleIndex: ruleIndex, rule: rule, label: label) }
        }
        let chunks = await Self.gather(String(format: "tierB.O8.r%02d", ruleIndex), rows: 6 * CalendarOracle.coreCycle.count, jobs)
        let name = String(format: "r%02d|", ruleIndex)
        try Self.check(String(format: "B-O8-r%02d", ruleIndex), chunks, oracle: anchored.chunks.filter {
            $0.key.hasPrefix("O8|" + name) || $0.key.hasPrefix("O10|O8|" + name)
        })
    }

    @Test("O9 CORE: two moves in a row of one bundle rule, anchored and stored", arguments: 0..<89)
    func sequencesOfMoves(_ ruleIndex: Int) async throws {
        let sequences = try #require(Self.sequences)
        let rule = sequences.rules[ruleIndex]
        let jobs: [@Sendable () -> CalendarOracle.Chunks] = sequences.pairs.map { pair in
            { OracleRows.o9Column(ruleIndex: ruleIndex, rule: rule, pair: pair) }
        }
        let chunks = await Self.gather(String(format: "tierB.O9.r%02d", ruleIndex), rows: 3 * CalendarOracle.o9Anchors.count, jobs)
        let prefix = String(format: "O9|r%02d|", ruleIndex)
        try Self.check(String(format: "B-O9-r%02d", ruleIndex), chunks, oracle: sequences.chunks.filter { $0.key.hasPrefix(prefix) })
    }

    /// One case per (minimumDays, firstWeekday): one minimumDays over all seven first weekdays took 66 s on an Intel Mac.
    @Test("O6 FULL under minimumDaysInFirstWeek 1-7: the week does not depend on it", arguments: 1...7, 1...7)
    @MainActor
    func weeksByMinimumDays(_ minimumDays: Int, _ firstWeekday: Int) throws {
        let digests = try #require(Self.digests)
        let suffix = "@min\(minimumDays)"
        let chunks = CalendarOracle.timedSync("tierB.O6.min\(minimumDays).fw\(firstWeekday)", rows: 2 * CalendarOracle.full.count) {
            OracleWeeks.column(firstWeekday: firstWeekday, minimumDays: minimumDays, suffix: suffix)
        }
        var oracle: [String: String] = [:]
        for (key, value) in digests.chunks where key.hasPrefix("O6|fw\(firstWeekday)|") { oracle[key + suffix] = value }
        try Self.check("B-O6-min\(minimumDays)-fw\(firstWeekday)", chunks, oracle: oracle)
    }
}
