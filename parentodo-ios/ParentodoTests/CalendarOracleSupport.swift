// replay-pin: 01ef0b2162a9
import CryptoKit
import Foundation
@testable import Parentodo

// Calendar oracle, iOS side (design-calendar-v2 sections 5, 8, 9, 11). The expected values are the Python oracle's
// (scripts/tools/calendar-oracle), committed under Fixtures/CalendarOracle. This file only loads the fixtures,
// enumerates the oracle's inputs, hashes rows the way ops.py does and compares results with the ledger. A row is
// "<input>><output>"; a refusal is "!<code>". A chunk digest is the first 16 hex of SHA-256 over its rows, each
// followed by "\n". The iOS paths that produce the rows are in CalendarOracleRows.swift.

enum CalendarOracle {
    static let first = "1900-01-01"
    static let last = "2100-12-31"

    enum Failure: Error, CustomStringConvertible {
        case fixture(String)
        case ledger(String)

        var description: String {
            switch self {
            case .fixture(let message), .ledger(let message): message
            }
        }
    }

    // MARK: - Environment (TEST_RUNNER_<NAME> on the xcodebuild command line reaches the test as <NAME>)

    static var environment: [String: String] { ProcessInfo.processInfo.environment }
    /// Tier B (design section 11.2) runs only with CALENDAR_ORACLE_TIER=B.
    static var tierB: Bool { environment["CALENDAR_ORACLE_TIER"] == "B" }
    /// CALENDAR_ORACLE_DUMP=<dir>: every result that differs from the oracle is written there with its rows.
    static var dumpDirectory: URL? {
        guard let path = environment["CALENDAR_ORACLE_DUMP"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    // MARK: - Fixtures

    // replay-path: parentodo-ios/ParentodoTests/Fixtures/CalendarOracle
    static func fixtureURL(_ name: String, testFile: String = #filePath) -> URL {
        URL(fileURLWithPath: testFile).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/CalendarOracle").appendingPathComponent(name)
    }

    static func json(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: fixtureURL(name))
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.fixture("\(name) is not a JSON object")
        }
        return object
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: Data(contentsOf: fixtureURL(name)))
    }

    struct Header: Decodable, Sendable {
        let scheduleShiftRulesSha256: String
    }

    struct Digests: Decodable, Sendable {
        struct Deltas: Decodable, Sendable { let all: [String]; let window: [String] }
        struct Tick: Decodable, Sendable { let days: String; let lengths: [Int] }
        let header: Header
        let chunks: [String: String]
        let deltas: Deltas
        let lengths: [Int]
        let tick: Tick
    }

    struct Small: Decodable, Sendable {
        let O4: [String]
        let O5: [String]
        let O7: [String]
        let O10: [String]

        enum CodingKeys: String, CodingKey { case O4 = "O4", O5 = "O5", O7 = "O7", O10 = "O10" }
    }

    struct Anchored: Decodable, Sendable {
        let chunks: [String: String]
        let offsets: [String]
        let rules: [ScheduleRule]
    }

    struct Sequences: Decodable, Sendable {
        let chunks: [String: String]
        let pairs: [String]
        let rules: [ScheduleRule]
    }

    /// The fixtures name the schedule-shift-rules.md they were generated from (design section 12).
    static func docDigestProblem(_ header: Header, testFile: String = #filePath) throws -> String? {
        let doc = URL(fileURLWithPath: testFile).deletingLastPathComponent()
            .appendingPathComponent("../../docs/policies/domain/schedule-shift-rules.md").standardizedFileURL
        let actual = SHA256.hash(data: try Data(contentsOf: doc)).map { String(format: "%02x", $0) }.joined()
        guard actual != header.scheduleShiftRulesSha256 else { return nil }
        return "CALENDAR_ORACLE:STALE_FIXTURES: schedule-shift-rules.md has SHA-256 \(actual), fixtures were made from "
            + "\(header.scheduleShiftRulesSha256). Fix: python3 -I scripts/tools/calendar-oracle/calendar-oracle.py"
    }

    // MARK: - Day sets (ops.py FULL, CORE cycle, TICK)

    /// Every civil day 1900-01-01...2100-12-31 as the production formatter writes it (73,414 days).
    static let full: [String] = {
        guard let start = CivilDatePolicy.parse(first) else { return [] }
        var out: [String] = []
        out.reserveCapacity(73_414)
        for offset in 0..<80_000 {
            guard let date = CivilDatePolicy.calendar.date(byAdding: .day, value: offset, to: start) else { break }
            let day = CivilDatePolicy.format(date)
            if day > last { break }
            out.append(day)
        }
        return out
    }()
    static let dayIndex: [String: Int] = Dictionary(uniqueKeysWithValues: full.enumerated().map { ($1, $0) })
    static let coreCycle = full.filter { $0 >= "2020-01-01" && $0 <= "2047-12-31" }
    static let o9Anchors = coreCycle.filter { (Int($0.suffix(2)) ?? 0) >= 28 || $0.hasSuffix("-02-29") }
    static let tick = full.filter {
        ($0 >= "2027-01-01" && $0 <= "2028-12-31") || (["1900", "2000", "2100"].contains(String($0.prefix(4)))
            && $0.dropFirst(5).prefix(2) <= "03")
    }

    static func decade(_ day: String) -> String { day.prefix(3) + "0s" }

    /// "y1m-1w1d-3" -> DateComponents (ops.label read back). Zero parts stay nil, as the app's offsets do.
    static func offset(_ label: String) -> DateComponents {
        var parts: [Character: Int] = [:]
        var unit: Character?
        var digits = ""
        for character in label + "y" {  // the trailing "y" flushes the last part
            if "ymwd".contains(character) {
                if let unit, let value = Int(digits), value != 0 { parts[unit] = value }
                unit = character
                digits = ""
            } else {
                digits.append(character)
            }
        }
        return DateComponents(year: parts["y"], month: parts["m"], day: parts["d"], weekOfYear: parts["w"])
    }

    /// A goldens.json offset object -> DateComponents.
    static func offset(_ json: Any?) -> DateComponents {
        let values = json as? [String: Int] ?? [:]
        func part(_ key: String) -> Int? { values[key].flatMap { $0 == 0 ? nil : $0 } }
        return DateComponents(year: part("year"), month: part("month"), day: part("day"), weekOfYear: part("week_of_year"))
    }

    /// P3 (design section 6): an accepted output is a strict civil date inside 1900-01-01...2100-12-31.
    static func inRange(_ day: String) -> Bool {
        CivilDatePolicy.isCanonical(day) && day >= first && day <= last
    }

    /// A row whose output leaves the range goes to the O10 chunk of the same key (ops.py); TICK keys keep TICK first.
    static func o10(_ key: String) -> String {
        key.hasPrefix("TICK|") ? "TICK|O10|" + key.dropFirst(5) : "O10|" + key
    }

    // MARK: - Chunk digests

    struct Chunks: Sendable {
        var digests: [String: String] = [:]
        var rows: [String: [String]] = [:]

        mutating func merge(_ other: Chunks) {
            digests.merge(other.digests) { first, _ in first }
            rows.merge(other.rows) { first, _ in first }
        }
    }

    struct Sink {
        private var hashers: [String: SHA256] = [:]
        private var rows: [String: [String]] = [:]
        let keepRows: Bool

        init(keepRows: Bool = CalendarOracle.dumpDirectory != nil) { self.keepRows = keepRows }

        mutating func add(_ key: String, _ row: String) {
            hashers[key, default: SHA256()].update(data: Data((row + "\n").utf8))
            if keepRows { rows[key, default: []].append(row) }
        }

        func finish() -> Chunks {
            Chunks(digests: hashers.mapValues(CalendarOracle.hex16), rows: rows)
        }
    }

    static func hex16(_ hasher: SHA256) -> String {
        hasher.finalize().map { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    static func digest(_ rows: [String]) -> String {
        var hasher = SHA256()
        for row in rows { hasher.update(data: Data((row + "\n").utf8)) }
        return hex16(hasher)
    }

    // MARK: - Ledger comparison (functions/test/calendar-oracle/oracle.js compareWithLedger)

    /// A key is fine when it equals the oracle and is not ledgered, or when it is ledgered and equals the pinned
    /// value while still differing from the oracle. A ledgered key fails when it is fixed and when it changes.
    static func problems(
        family: String,
        results: [String: String],
        oracle: [String: String],
        ledger: [String: CalendarOracleKnownDifferences.Pin]
    ) -> [String] {
        var out: [String] = []
        for key in Set(results.keys).union(oracle.keys).sorted() {
            let got = results[key] ?? "(none)"
            let want = oracle[key] ?? "(none)"
            if let pin = ledger[key] {
                if got == want {
                    out.append("\(family) \(key): now equals the oracle (\(pin.cr), \(pin.fix)); remove its ledger entry")
                } else if got != pin.today {
                    out.append("\(family) \(key): iOS \(got), ledger pins \(pin.today) (\(pin.cr)): a new difference")
                }
            } else if got != want {
                out.append("\(family) \(key): oracle \(want), iOS \(got) (not in the ledger)")
            }
        }
        return out
    }

    /// With CALENDAR_ORACLE_DUMP set, writes every key that differs from the oracle (ledgered or not) with iOS's
    /// value and, for chunks, iOS's rows, so a difference can be classified before it is pinned.
    static func dump(_ name: String, results: [String: String], oracle: [String: String], rows: [String: [String]] = [:]) {
        guard let directory = dumpDirectory else { return }
        var entries: [[String: Any]] = []
        for key in Set(results.keys).union(oracle.keys).sorted() where results[key] != oracle[key] {
            var entry: [String: Any] = ["key": key, "ios": results[key] ?? "(none)", "oracle": oracle[key] ?? "(none)"]
            if let keyRows = rows[key] { entry["rows"] = keyRows }
            entries.append(entry)
        }
        let safe = name.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: ["name": name, "differences": entries], options: [.sortedKeys])
            try data.write(to: directory.appendingPathComponent(String(safe) + ".json"))
        } catch {
            print("CALENDAR_ORACLE_DUMP failed for \(name): \(error)")
        }
    }

    /// timed for a synchronous block (a main-actor test cannot send its closure to the async form).
    static func timedSync<T>(_ name: String, rows: Int? = nil, _ body: () throws -> T) rethrows -> T {
        let clock = ContinuousClock()
        let start = clock.now
        let value = try body()
        let elapsed = start.duration(to: clock.now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        print("CALENDAR_ORACLE_TIME \(name) \(String(format: "%.2f", seconds)) s" + (rows.map { " rows \($0)" } ?? ""))
        return value
    }

    /// Wall time of a block in seconds, printed as CALENDAR_ORACLE_TIME for the lane report (design section 11).
    static func timed<T>(_ name: String, rows: Int? = nil, _ body: () async throws -> T) async rethrows -> T {
        let clock = ContinuousClock()
        let start = clock.now
        let value = try await body()
        let elapsed = start.duration(to: clock.now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        print("CALENDAR_ORACLE_TIME \(name) \(String(format: "%.2f", seconds)) s" + (rows.map { " rows \($0)" } ?? ""))
        return value
    }
}
