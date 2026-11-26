import Foundation
import Testing
@testable import Parentodo

// Calendar oracle, iOS side, tier A (design-calendar-v2 sections 8, 9, 11.2): the goldens, O4 strict/supported,
// O5 month selections, O7 zone facts, O10 range extras, O1-O3 on the TICK days and O6 over every day, each against
// the Python oracle's committed fixtures, through the app's real code. Every known difference is pinned in
// ios-known.json with today's exact value. Tier B is CalendarOracleTierBTests (CALENDAR_ORACLE_TIER=B).

@Suite("Calendar oracle on iOS, tier A")
struct CalendarOracleTests {
    static func check(_ family: String, _ results: [String: String], _ oracle: [String: String], detail: [String: String] = [:]) throws {
        let ledger = try CalendarOracleKnownDifferences.load()[family] ?? [:]
        let problems = CalendarOracle.problems(family: family, results: results, oracle: oracle, ledger: ledger)
        let lines = problems.prefix(40).map { problem in
            let key = problem.split(separator: " ").dropFirst().first.map { String($0.dropLast()) } ?? ""
            return problem + (detail[key].map { "; first row: " + $0 } ?? "")
        }
        #expect(problems.isEmpty, "\(problems.count) problems:\n\(lines.joined(separator: "\n"))")
    }

    @Test("the fixtures were generated from today's schedule-shift-rules.md")
    func fixturesAreFresh() throws {
        let digests = try CalendarOracle.decode(CalendarOracle.Digests.self, "digests.json")
        #expect(try CalendarOracle.docDigestProblem(digests.header) == nil)
    }

    @Test("the ledger comparison fails a fixed case, a changed case and an unledgered difference")
    func ledgerComparisonBitesBothWays() throws {
        let pin = CalendarOracleKnownDifferences.Pin(today: "wrong", cr: "CR-X", fix: "CS-X", why: "test", group: "g")
        let check = { (got: String) in
            CalendarOracle.problems(family: "f", results: ["k": got], oracle: ["k": "right"], ledger: ["k": pin])
        }
        #expect(check("wrong").isEmpty)
        #expect(check("right").first?.contains("now equals the oracle") == true)
        #expect(check("other").first?.contains("a new difference") == true)
        let unledgered = CalendarOracle.problems(family: "f", results: ["k": "x"], oracle: ["k": "y"], ledger: [:])
        #expect(unledgered.first?.contains("not in the ledger") == true)
        let twice = CalendarOracleKnownDifferences.Ledger(groups: [
            .init(id: "a", family: "f", cr: "c", fix: "x", why: "w", today: ["k": "1"]),
            .init(id: "b", family: "f", cr: "c", fix: "x", why: "w", today: ["k": "2"])
        ])
        #expect(throws: CalendarOracle.Failure.self) { try CalendarOracleKnownDifferences.index(twice) }
        #expect(CalendarOracle.full.count == 73_414)
        #expect(CalendarOracle.offset("y1m-1w1d-3") == DateComponents(year: 1, month: -1, day: -3, weekOfYear: 1))
    }

    @Test("goldens: iOS's value for each golden it can run equals the oracle or its ledger pin", ProcessWideStateSerialized())
    @MainActor
    func goldens() throws {
        let goldens = try CalendarOracle.json("goldens.json")["goldens"] as? [[String: Any]] ?? []
        let (results, oracle) = OracleGoldens.run(goldens)
        #expect(results.count >= 46, "every golden iOS can run ran")
        CalendarOracle.dump("goldens", results: results, oracle: oracle)
        try Self.check("goldens", results, oracle)
    }

    @Test("O4, O10: every row iOS computes equals the oracle's row or its group's ledger pin", arguments: ["O4", "O10"])
    func fullRows(_ op: String) throws {
        let small = try CalendarOracle.decode(CalendarOracle.Small.self, "small.json")
        let rows = op == "O4" ? small.O4 : small.O10
        let (got, want, firstDiff, diffRows) = OracleRows.rowGroups(op, oracleRows: rows) {
            op == "O4" ? OracleRows.o4($0) : OracleRows.o10($0)
        }
        CalendarOracle.dump(op, results: got, oracle: want, rows: diffRows)
        try Self.check("rows", got, want, detail: firstDiff)
    }

    @Test("O5: New Todo month selections of every month 1900-2100 equal the oracle or the ledger")
    @MainActor
    func monthSelections() throws {
        let small = try CalendarOracle.decode(CalendarOracle.Small.self, "small.json")
        let calendar = OracleSelection.calendar(zone: .gmt, firstWeekday: 2)
        let model = OracleSelection.viewModel(calendar, today: try #require(CivilDatePolicy.parse(CalendarOracle.first)))
        let (got, want, firstDiff, diffRows) = OracleRows.rowGroups("O5", oracleRows: small.O5) { row in
            let input = String(row.split(separator: ">")[0])
            let parts = input.split(separator: ":")
            let yearMonth = parts[0].split(separator: "-").compactMap { Int($0) }
            let chip = DateChipCategory.month(year: yearMonth[0], month: yearMonth[1])
            return input + ">" + OracleSelection.window(model, chip, OracleSelection.portion(String(parts[1])))
        }
        CalendarOracle.dump("O5", results: got, oracle: want, rows: diffRows)
        try Self.check("rows", got, want, detail: firstDiff)
    }

    /// O7: today, tomorrow and this week's start (first weekday Sunday) as a device in the zone reads them at the
    /// instant. The UTC-12 and UTC+14 rows are the server's earliest/latest civil today; iOS has no such code.
    @Test("O7: zone facts at every 2026-2030 transition of the listed zones equal the oracle or the ledger")
    @MainActor
    func zoneFacts() throws {
        let small = try CalendarOracle.decode(CalendarOracle.Small.self, "small.json")
        var models: [String: NewEditViewModel] = [:]
        let (got, want, firstDiff, diffRows) = OracleRows.rowGroups("O7", oracleRows: small.O7) { row in
            let input = String(row.split(separator: ">")[0])
            let parts = input.split(separator: "|").map(String.init)
            guard let zone = TimeZone(identifier: parts[0]), !parts[0].hasPrefix("UTC-"), !parts[0].hasPrefix("UTC+"),
                  let epoch = TimeInterval(parts[1]) else { return nil }
            let instant = Date(timeIntervalSince1970: epoch)
            let model = models[parts[0]] ?? OracleSelection.viewModel(
                OracleSelection.calendar(zone: zone, firstWeekday: 1), today: instant
            )
            models[parts[0]] = model
            model.refreshToday(instant)
            let today = OracleSelection.window(model, .today).split(separator: ",")[0]
            let tomorrow = OracleSelection.window(model, .tomorrow).split(separator: ",")[0]
            let week = OracleSelection.window(model, .thisWeek).split(separator: ",")[0]
            return input + ">" + [today, tomorrow, week].joined(separator: ",")
        }
        #expect(got.count == 9, "the nine device zones ran")
        CalendarOracle.dump("O7", results: got, oracle: want, rows: diffRows)
        try Self.check("rows", got, want, detail: firstDiff)
    }

    // MARK: - O1-O3 on TICK, O6 over every day

    @Test("O1-O3 on the TICK days: every chunk equals the oracle's TICK digest or its ledger pin",
          ProcessWideStateSerialized(), arguments: ["O1", "O2", "O2@chain", "O3"])
    func tick(_ name: String) async throws {
        let digests = try CalendarOracle.decode(CalendarOracle.Digests.self, "digests.json")
        #expect(digests.tick.days.contains("(\(CalendarOracle.tick.count) days)"))
        let chunks = await CalendarOracle.timed("tierA.TICK.\(name)") {
            await withTaskGroup(of: CalendarOracle.Chunks.self) { group in
                if name == "O1" {
                    for label in digests.deltas.all {
                        group.addTask { OracleRows.o1Column(label: label, days: CalendarOracle.tick) { _ in "TICK|O1|" + label } }
                    }
                } else if let form = OracleRows.Form(rawValue: name) {
                    for label in digests.deltas.window {
                        for length in digests.tick.lengths {
                            group.addTask {
                                OracleRows.windowColumn(form, label: label, length: length, days: CalendarOracle.tick) { op, _ in
                                    "TICK|\(op)|\(label)|\(length)"
                                }
                            }
                        }
                    }
                }
                var all = CalendarOracle.Chunks()
                for await part in group { all.merge(part) }
                return all
            }
        }
        let op = String(name.prefix(2))
        let suffix = name.hasSuffix("@chain") ? "@chain" : ""
        var oracle: [String: String] = [:]
        for (key, value) in digests.chunks where key.hasPrefix("TICK|\(op)|") || key.hasPrefix("TICK|O10|\(op)|") {
            oracle[key + suffix] = value
        }
        let mine = chunks.digests
        CalendarOracle.dump("TICK-" + name, results: mine, oracle: oracle, rows: chunks.rows)
        try Self.check("chunks", mine, oracle)
    }

    @Test("O6 thisWeek and nextWeek for every day 1900-2100 equal the oracle or the ledger", arguments: 1...7)
    @MainActor
    func weeks(_ firstWeekday: Int) throws {
        let digests = try CalendarOracle.decode(CalendarOracle.Digests.self, "digests.json")
        let chunks = CalendarOracle.timedSync("tierA.O6.fw\(firstWeekday)", rows: CalendarOracle.full.count * 2) {
            OracleWeeks.column(firstWeekday: firstWeekday, minimumDays: nil, suffix: "")
        }
        let oracle = digests.chunks.filter { $0.key.hasPrefix("O6|fw\(firstWeekday)|") }
        CalendarOracle.dump("O6-fw\(firstWeekday)", results: chunks.digests, oracle: oracle, rows: chunks.rows)
        try Self.check("chunks", chunks.digests, oracle)
    }
}

@MainActor
enum OracleWeeks {
    /// CR-031 through the New Todo sheet in UTC: "today>thisWeek;nextWeek". minimumDays nil keeps the Gregorian
    /// default; tier B also runs 1...7, each must give the same rows (the suffix keeps their keys apart).
    static func column(firstWeekday: Int, minimumDays: Int?, suffix: String) -> CalendarOracle.Chunks {
        let calendar = OracleSelection.calendar(zone: .gmt, firstWeekday: firstWeekday, minimumDays: minimumDays)
        let model = OracleSelection.viewModel(calendar, today: Date(timeIntervalSince1970: 0))
        var sink = CalendarOracle.Sink()
        for day in CalendarOracle.full {
            guard let noon = CivilDatePolicy.parse(day) else { continue }
            model.refreshToday(noon)
            let row = day + ">" + OracleSelection.window(model, .thisWeek) + ";" + OracleSelection.window(model, .nextWeek)
            sink.add("O6|fw\(firstWeekday)|\(CalendarOracle.decade(day))" + suffix, row)
        }
        return sink.finish()
    }
}
