import Foundation
import Testing
@testable import Parentodo

// Calendar oracle P1 and P2 on iOS (design-calendar-v2 section 6): every Custom wire-table row of wire-expect.json
// is driven through the real schedule sheet. A ScheduleEditViewModel over a FamilyDataStore with a
// MockTodoRepository takes the gesture (stepper steps, or a picked day), executeCustomShift plans and applies the
// optimistic row, and the mock captures the request the app sends. Asserted per device zone:
// - P1: the optimistic row equals the oracle's window, or its ledger pin (family "wire");
// - P2: on stepper rows the sheet's preview equals the optimistic row (family "preview");
// - the recorded requests equal Fixtures/CalendarOracle/wire-requests.json, which the Node wire test replays.
// CALENDAR_ORACLE_WIRE_OUTPUT=<dir> writes wire-requests-<zone>.json there instead of comparing.
// The fixed "now" is 1898-01-01, before every window this table can write, so the client past check refuses no row.

@Suite("Calendar oracle wire path on iOS (P1, P2)", .serialized)
@MainActor
struct CalendarOracleWireTests {
    nonisolated static let zones = ["UTC", "Asia/Seoul", "America/Los_Angeles", "Pacific/Kiritimati", "Etc/GMT+12", "America/Santiago"]
    static let now = "1898-01-01"

    struct Outcome {
        let written: String
        let preview: String?
        let record: [String: Any]
    }

    @Test("Custom wire rows: the optimistic write equals the oracle, the preview equals the write, the request is recorded",
          ProcessWideStateSerialized(), arguments: zones)
    func customWireRows(_ zoneName: String) async throws {
        let zone = try #require(TimeZone(identifier: zoneName))
        let restore = Self.simulateDeviceZone(zone)
        defer { restore() }
        // Both device-zone readers the sheet uses must see the simulated zone, or a row moves by a day for the
        // harness's sake (NSTimeZone.default alone moves Calendar(identifier:) but not the system zone that
        // isoDateString reads). Probe: 00:30 and 23:30 on 2027-06-15 in the zone both read as 2027-06-15, which
        // fails for any process zone 30 minutes or more away from it.
        var explicit = Calendar(identifier: .gregorian)
        explicit.timeZone = zone
        for (hour, minute) in [(0, 30), (23, 30)] {
            let probe = try #require(explicit.date(from: DateComponents(year: 2027, month: 6, day: 15, hour: hour, minute: minute)))
            #expect(probe.isoDateString == "2027-06-15", "the simulated device zone \(zoneName) did not reach isoDateString")
        }
        #expect(ScheduleResolver.gregorianCalendar.timeZone.identifier == zone.identifier)
        let rows = try CalendarOracle.json("wire-expect.json")["custom"] as? [[String: String]] ?? []
        #expect(rows.count == 1_026)
        var results: [String: String] = [:]
        var oracle: [String: String] = [:]
        var previews: [String: String] = [:]
        var written: [String: String] = [:]
        var records: [[String: Any]] = []
        let clock = ContinuousClock()
        let start = clock.now
        for row in rows {
            let window = row["window"] ?? ""
            let gesture = row["gesture"] ?? ""
            let outcome = await Self.drive(window: window, gesture: gesture)
            let key = window + "|" + gesture
            results[key] = outcome.written
            oracle[key] = row["expected"] ?? ""
            if let preview = outcome.preview {
                previews[key] = preview
                written[key] = outcome.written
            }
            records.append(outcome.record)
        }
        print("CALENDAR_ORACLE_TIME wire.\(zoneName) \(start.duration(to: clock.now)) rows \(rows.count)")
        CalendarOracle.dump("wire-" + zoneName, results: results, oracle: oracle)
        CalendarOracle.dump("preview-" + zoneName, results: previews, oracle: written)
        try Self.checkRequests(records, zoneName: zoneName)
        try CalendarOracleTests.check("wire", results, oracle)
        try CalendarOracleTests.check("preview", previews, written)
    }

    /// A device in `zone`: the TZ the system zone is read from, and the app's default zone. Returns the undo.
    static func simulateDeviceZone(_ zone: TimeZone) -> () -> Void {
        let originalDefault = NSTimeZone.default
        let originalTZ = ProcessInfo.processInfo.environment["TZ"]
        setenv("TZ", zone.identifier, 1)
        NSTimeZone.resetSystemTimeZone()
        NSTimeZone.default = zone
        return {
            if let originalTZ { setenv("TZ", originalTZ, 1) } else { unsetenv("TZ") }
            NSTimeZone.resetSystemTimeZone()
            NSTimeZone.default = originalDefault
        }
    }

    static func checkRequests(_ records: [[String: Any]], zoneName: String) throws {
        let recorded = try JSONSerialization.data(withJSONObject: ["custom": records], options: [.sortedKeys, .prettyPrinted])
        if let directory = CalendarOracle.environment["CALENDAR_ORACLE_WIRE_OUTPUT"], !directory.isEmpty {
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let name = "wire-requests-" + zoneName.replacingOccurrences(of: "/", with: "_") + ".json"
            try recorded.write(to: url.appendingPathComponent(name))
            return
        }
        let committed = try Data(contentsOf: CalendarOracle.fixtureURL("wire-requests.json"))
        let object = try JSONSerialization.jsonObject(with: committed)
        let normalized = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])
        #expect(normalized == recorded, "the requests the app sends in \(zoneName) changed; re-record wire-requests.json with CALENDAR_ORACLE_WIRE_OUTPUT and rerun the Node wire test")
    }

    /// One row: a Custom Todo on `window`, one gesture, Apply. Returns the optimistic window (read while the
    /// repository holds the write), the sheet's preview for stepper gestures, and the request the app sent.
    static func drive(window: String, gesture: String) async -> Outcome {
        let bounds = window.split(separator: ",").map(String.init)
        let todo = makeScheduleEditTodo(guideId: nil, windowStart: bounds[0], windowEnd: bounds[1])
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        seedActor(in: store)
        store.todos = [todo]
        var optimistic: String?
        repo.chainShiftHandler = { @MainActor in
            optimistic = store.todos.first.map { $0.windowStart + "," + $0.windowEnd }
            return store.todos
        }
        let model = ScheduleEditViewModel(todo: todo, store: store, now: fixedNow(now))
        let parts = gesture.split(separator: ":").map(String.init)
        var preview: String?
        var picked: String?
        if parts[0] == "stepper" {
            let offset = CalendarOracle.offset(parts[1])
            if let months = offset.month { model.step(.month, by: months) }
            if let weeks = offset.weekOfYear { model.step(.week, by: weeks) }
            if let days = offset.day { model.step(.day, by: days) }
            preview = (model.shiftedStartDate?.isoDateString ?? "nil") + "," + (model.shiftedEndDate?.isoDateString ?? "nil")
        } else {
            picked = pickedDay(bounds[0], parts[1])
            if let date = picked.flatMap(Date.fromISODateString) { model.normalizeDatePickerSelection(date) }
        }
        await model.executeCustomShift()
        let written = optimistic ?? "!" + (model.errorMessage ?? "not_sent")
        var record: [String: Any] = ["window": window, "gesture": gesture, "request": request(repo) ?? NSNull()]
        if let picked { record["picked"] = picked }
        return Outcome(written: written, preview: preview, record: record)
    }

    /// The request in the callable's own encoding (TodoMutationOperationPayloadEncoder), without the timestamps.
    static func request(_ repo: MockTodoRepository) -> [String: Any]? {
        guard repo.chainShiftTransactionCalled, let offset = repo.capturedChainShiftOffset,
              let mode = repo.capturedChainShiftMode else { return nil }
        let payload = TodoScheduleShiftPayload(
            targetTodoId: repo.capturedChainShiftTargetTodoId ?? "", offset: offset,
            affectedTodoIds: repo.capturedChainShiftAffectedTodoIds, actorMemberId: repo.capturedActorMemberId ?? "",
            expectedUpdatedAtByTodoId: [:], mode: mode
        )
        let data = TodoMutationOperationPayloadEncoder.data(from: .scheduleShift(payload))
        return data.filter { ["target_todo_id", "affected_todo_ids", "offset", "mode", "actor_member_id"].contains($0.key) }
    }

    /// The day a picker gesture of ops.wire_custom_rows picks, from the window's start.
    static func pickedDay(_ start: String, _ name: String) -> String? {
        let parts = start.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let (year, month, day) = (parts[0], parts[1], parts[2])
        let next = month == 12 ? (year + 1, 1) : (year, month + 1)
        let previous = month == 1 ? (year - 1, 12) : (year, month - 1)
        switch name {
        case "next1st": return String(format: "%04d-%02d-01", next.0, next.1)
        case "prev1st": return day != 1 ? String(format: "%04d-%02d-01", year, month)
            : String(format: "%04d-%02d-01", previous.0, previous.1)
        case "nextYearSameDay": return try? ScheduleShiftService.addOffset(DateComponents(year: 1), to: start)
        case "the15th": return String(format: "%04d-%02d-15", year, month)
        default: return nil
        }
    }
}
