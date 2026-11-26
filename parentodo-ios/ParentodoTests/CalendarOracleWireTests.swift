import Foundation
import Testing
@testable import Parentodo

// Calendar oracle P1 and P2 on iOS (design-calendar-v2 section 6): every wire-table row of wire-expect.json is driven
// through the real schedule sheet. A ScheduleEditViewModel over a FamilyDataStore with a MockTodoRepository takes the
// gesture (stepper steps, or a picked day); executeCustomShift (Custom rows) or executeShift(mode:) (Guide rows) plans
// and applies the optimistic rows, and the mock captures the request the app sends. Asserted per device zone:
// - P1: the optimistic rows equal the oracle's, or their ledger pin (family "wire");
// - P2: on stepper rows the sheet's preview equals the optimistic row (family "preview"); for a Guide Todo the
//   preview is compared with the soloRelative write, the move the stepper's Confirm checks (LC-C4);
// - the recorded requests equal Fixtures/CalendarOracle/wire-requests.json, which functions/test/calendar-oracle-wire
//   .test.js replays through the server's commitChainShift. Each record holds the operation payload ("request") and
//   the commitChainShift callable data the app builds from it ("callable", TodoLifecycleAPIClientRepository).
// CALENDAR_ORACLE_WIRE_OUTPUT=<dir> writes wire-requests-<section>-<zone>.json there instead of comparing.
// The fixed "now" is 1898-01-01, before every window this table can write, so the client past check refuses no row.
// The store's own planner calls take the wall clock's today, which they pass on but do not refuse with.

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
        try Self.checkRequests(records, section: "custom", zoneName: zoneName)
        try CalendarOracleTests.check("wire", results, oracle)
        try CalendarOracleTests.check("preview", previews, written)
    }

    @Test("Guide wire rows: each mode's optimistic writes equal the oracle, the stepper preview equals the soloRelative write, the request is recorded",
          ProcessWideStateSerialized(), arguments: zones)
    func guideWireRows(_ zoneName: String) async throws {
        let zone = try #require(TimeZone(identifier: zoneName))
        let restore = Self.simulateDeviceZone(zone)
        defer { restore() }
        #expect(ScheduleResolver.gregorianCalendar.timeZone.identifier == zone.identifier)
        let table = try #require(CalendarOracle.json("wire-expect.json")["guide"] as? [String: Any])
        let cases = try #require(table["cases"] as? [String: [String: Any]])
        let rules = try #require(table["rules"] as? [String: Any])
        let rows = table["rows"] as? [[String: String]] ?? []
        #expect(cases.count == 34)
        #expect(rows.count == 1_836)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase  // as CalendarOracle.decode reads anchored.json's rules
        let decodedRules = try rules.mapValues { try decoder.decode(ScheduleRule.self, from: JSONSerialization.data(withJSONObject: $0)) }
        var results: [String: String] = [:]
        var oracle: [String: String] = [:]
        var previews: [String: String] = [:]
        var soloRelative: [String: String] = [:]
        var records: [[String: Any]] = []
        let clock = ContinuousClock()
        let start = clock.now
        for row in rows {
            let name = row["case"] ?? ""
            let mode = row["mode"] ?? ""
            let gesture = row["gesture"] ?? ""
            let guideCase = try #require(cases[name])
            let outcome = await Self.driveGuide(guideCase, rules: decodedRules, mode: mode, gesture: gesture)
            let key = name + "|" + mode + "|" + gesture
            results[key] = outcome.written
            oracle[key] = row["expected"] ?? ""
            if mode == "soloRelative", let preview = outcome.preview {
                previews[name + "|" + gesture] = "todo-2=" + preview
                soloRelative[name + "|" + gesture] = outcome.written
            }
            var record = outcome.record
            record["case"] = name
            record["mode"] = mode
            records.append(record)
        }
        print("CALENDAR_ORACLE_TIME wire-guide.\(zoneName) \(start.duration(to: clock.now)) rows \(rows.count)")
        CalendarOracle.dump("wire-guide-" + zoneName, results: results, oracle: oracle)
        CalendarOracle.dump("preview-guide-" + zoneName, results: previews, oracle: soloRelative)
        try Self.checkRequests(records, section: "guide", zoneName: zoneName)
        try CalendarOracleTests.check("wire", results, oracle)
        try CalendarOracleTests.check("preview", previews, soloRelative)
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

    /// Compares one section ("custom" or "guide") of wire-requests.json with the requests recorded in this zone.
    static func checkRequests(_ records: [[String: Any]], section: String, zoneName: String) throws {
        let recorded = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys, .prettyPrinted])
        if let directory = CalendarOracle.environment["CALENDAR_ORACLE_WIRE_OUTPUT"], !directory.isEmpty {
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let name = "wire-requests-" + section + "-" + zoneName.replacingOccurrences(of: "/", with: "_") + ".json"
            try recorded.write(to: url.appendingPathComponent(name))
            return
        }
        let committed = try Data(contentsOf: CalendarOracle.fixtureURL("wire-requests.json"))
        let object = try #require(JSONSerialization.jsonObject(with: committed) as? [String: Any])
        let normalized = try JSONSerialization.data(withJSONObject: object[section] ?? [], options: [.sortedKeys, .prettyPrinted])
        #expect(normalized == recorded, "the \(section) requests the app sends in \(zoneName) changed; re-record wire-requests.json with CALENDAR_ORACLE_WIRE_OUTPUT and rerun the Node wire test")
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
        var record: [String: Any] = ["window": window, "gesture": gesture, "request": request(repo) ?? NSNull(),
                                     "callable": callable(repo) ?? NSNull()]
        if let picked { record["picked"] = picked }
        return Outcome(written: written, preview: preview, record: record)
    }

    /// The request in the operation payload's own encoding (TodoMutationOperationPayloadEncoder), without the timestamps.
    static func request(_ repo: MockTodoRepository) -> [String: Any]? {
        guard let payload = capturedPayload(repo) else { return nil }
        let data = TodoMutationOperationPayloadEncoder.data(from: .scheduleShift(payload))
        return data.filter { ["target_todo_id", "affected_todo_ids", "offset", "mode", "actor_member_id"].contains($0.key) }
    }

    /// The commitChainShift callable data the app builds from the payload (TodoLifecycleAPIRequests
    /// shiftChainCommitted), without operationId and expectedUpdatedAtByTodoId, which carry no date of the move.
    static func callable(_ repo: MockTodoRepository) -> [String: Any]? {
        guard let payload = capturedPayload(repo) else { return nil }
        let client = TodoLifecycleAPIClientRepository(
            session: .shared, bearerTokenProvider: { "" }, baseURL: URL(fileURLWithPath: "/"), databaseID: "parentodo-dev",
            clock: lifecycleTestClock
        )
        let request = TodoLifecycleChainShiftRequest(payload: payload)
        return ["targetTodoId": request.targetTodoID, "chainIntent": client.shiftIntent(for: request.offset),
                "mode": request.mode.rawValue]
    }

    static func capturedPayload(_ repo: MockTodoRepository) -> TodoScheduleShiftPayload? {
        guard repo.chainShiftTransactionCalled, let offset = repo.capturedChainShiftOffset,
              let mode = repo.capturedChainShiftMode else { return nil }
        return TodoScheduleShiftPayload(
            targetTodoId: repo.capturedChainShiftTargetTodoId ?? "", offset: offset,
            affectedTodoIds: repo.capturedChainShiftAffectedTodoIds, actorMemberId: repo.capturedActorMemberId ?? "",
            expectedUpdatedAtByTodoId: [:], mode: mode
        )
    }

    // MARK: - Guide rows

    /// One Guide row: the case's three Todos (and the subject Member with its birth date when the target is
    /// anchored), one gesture, Apply in `mode`. Returns the optimistic rows the store wrote, "id=S,E" joined by ";"
    /// in id order (read while the repository holds the write), the stepper preview, and the request.
    static func driveGuide(_ guideCase: [String: Any], rules: [String: ScheduleRule], mode: String, gesture: String) async -> Outcome {
        let todos = (guideCase["todos"] as? [[String: Any]] ?? []).map { guideTodo($0, rules: rules) }
        let target = todos[1]
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        seedActor(in: store)
        if let birth = guideCase["birth"] as? String {
            store.members.append(FamilyMemberInfo(
                id: "child-1", name: "Child", role: "child", gender: "female", isBorn: true, birthDate: nil,
                birthCivilDate: birth
            ))
        }
        store.todos = todos
        var optimistic: String?
        repo.chainShiftHandler = { @MainActor in
            let affected = Set(repo.capturedChainShiftAffectedTodoIds)
            let rows = store.todos.filter { affected.contains($0.id) }.sorted { $0.id < $1.id }
            optimistic = rows.map { $0.id + "=" + $0.windowStart + "," + $0.windowEnd }.joined(separator: ";")
            return rows
        }
        let model = ScheduleEditViewModel(todo: target, store: store, now: fixedNow(now))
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
            picked = pickedDay(target.windowStart, parts[1])
            if let date = picked.flatMap(Date.fromISODateString) { model.normalizeDatePickerSelection(date) }
        }
        let shiftMode: ScheduleEditViewModel.ShiftMode = switch mode {
        case "soloPinned": .soloPinned
        case "chain": .withChain
        default: .soloRelative
        }
        await model.executeShift(mode: shiftMode)
        let written = optimistic ?? "!" + (model.errorMessage ?? "not_sent")
        var record: [String: Any] = ["gesture": gesture, "request": request(repo) ?? NSNull(), "callable": callable(repo) ?? NSNull()]
        if let picked { record["picked"] = picked }
        return Outcome(written: written, preview: preview, record: record)
    }

    /// A wire-expect.json Guide Todo: guide-1 / sub-1 for child-1; an anchored one has a birth-date anchor and its rule.
    static func guideTodo(_ row: [String: Any], rules: [String: ScheduleRule]) -> Todo {
        let rule = (row["rule"] as? String).flatMap { rules[$0] }
        let anchored = row["anchored"] as? Bool ?? false
        let precision = Precision(rawValue: row["precision"] as? String ?? "day") ?? .day
        let intent: ShiftIntent? = (row["intent"] as? [String: String]).map {
            .pinned(start: $0["start"] ?? "", end: $0["end"] ?? "", precision: precision)
        }
        return Todo(
            id: row["id"] as? String ?? "", guideId: "guide-1", subscriptionId: "sub-1", title: "Oracle",
            subjectKindOverride: .member, subjectMemberIdOverride: "child-1",
            anchorRef: anchored ? AnchorRef(ownerMemberId: "child-1", kind: .birthDate) : nil, anchorOffset: nil,
            scheduleRule: rule, shiftIntent: intent, sortOrder: row["sort_order"] as? Int ?? 0,
            windowStart: row["start"] as? String ?? "", windowEnd: row["end"] as? String ?? "",
            precision: precision, dueAt: nil, memo: nil, status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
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
