import Foundation
@testable import Parentodo

// The iOS paths the calendar oracle drives (design-calendar-v2 section 5, iOS column). Each producer runs the app's
// real code for one oracle input and formats the result as ops.py does. Inputs are the oracle's strings; no date
// arithmetic happens here except the app's own (CivilDatePolicy, ScheduleShiftService, the sheet's stepper add and
// the New Todo sheet's selection).

enum OracleRows {
    /// The planners take today only for the caller's past check; rows test the window, not that check.
    static let plannerToday = "1900-01-01"

    // MARK: - Todos

    static func guideTodo(_ start: String, _ end: String, rule: ScheduleRule? = nil, intent: ShiftIntent? = nil) -> Todo {
        Todo(
            id: "t", guideId: "g1", subscriptionId: "s1", title: "Oracle",
            subjectKindOverride: .member, subjectMemberIdOverride: "child-1",
            anchorRef: rule == nil ? nil : AnchorRef(ownerMemberId: "child-1", kind: .birthDate), anchorOffset: nil,
            scheduleRule: rule, shiftIntent: intent, sortOrder: 1, windowStart: start, windowEnd: end,
            precision: .day, dueAt: nil, memo: nil, status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
    }

    static func customTodo(_ start: String, _ end: String) -> Todo {
        Todo(
            id: "c", guideId: nil, subscriptionId: nil, title: "Oracle",
            subjectKindOverride: nil, subjectMemberIdOverride: nil, anchorRef: nil, anchorOffset: nil,
            scheduleRule: nil, shiftIntent: .pinned(start: start, end: end, precision: .day), sortOrder: 1,
            windowStart: start, windowEnd: end, precision: .day, dueAt: nil, memo: nil, status: .pending,
            completedAt: nil, taskType: nil, createdAt: nil
        )
    }

    static func code(_ error: Error) -> String {
        guard let error = error as? ScheduleShiftService.ShiftValidationError else { return String(describing: error) }
        switch error {
        case .unsupportedDateComponents: return "unsupported_date_components"
        case .invalidDatePayload: return "invalid_date_payload"
        case .invalidWindowOrder: return "invalid_window_order"
        case .missingSubscriptionScope: return "missing_subscription_scope"
        case .targetNotPending: return "target_not_pending"
        }
    }

    /// "S,E" for a written window, "!code" for a refusal.
    static func window(_ body: () throws -> Todo?) -> String {
        do {
            guard let todo = try body() else { return "!no_rows" }
            return todo.windowStart + "," + todo.windowEnd
        } catch {
            return "!" + code(error)
        }
    }

    static func accepted(_ output: String) -> Bool {
        guard !output.hasPrefix("!") else { return false }
        return output.split(separator: ",").allSatisfy { CalendarOracle.inRange(String($0)) }
    }

    // MARK: - O1 (CR-014 add) and the Custom sheet's new start

    static func add(_ day: String, _ offset: DateComponents) -> String {
        do {
            return try ScheduleShiftService.addOffset(offset, to: day)
        } catch {
            return "!" + code(error)
        }
    }

    /// The new start the schedule sheet computes for a Custom Todo (applyStepperDelta, liveTargetDate): the
    /// stored start read with Date.fromISODateString, the offset added on ScheduleResolver.gregorianCalendar, and
    /// the result written with isoDateString, all in the device zone.
    static func stepperStart(_ start: String, _ offset: DateComponents) -> String? {
        guard let base = Date.fromISODateString(start),
              let moved = offset.applyingAsSingleTodoOffset(to: base, calendar: ScheduleResolver.gregorianCalendar) else {
            return nil
        }
        return moved.isoDateString
    }

    // MARK: - Window moves (O2, O3, O10)

    enum Form: String, CaseIterable, Sendable {
        case guideSolo = "O2"
        case guideChain = "O2@chain"
        case custom = "O3"

        var op: String { String(rawValue.prefix(2)) }
        var suffix: String { rawValue.contains("@") ? "@" + rawValue.split(separator: "@")[1] : "" }
    }

    static func move(_ form: Form, _ start: String, _ end: String, _ offset: DateComponents) -> String {
        switch form {
        case .guideSolo:
            let todo = guideTodo(start, end)
            return window {
                try ScheduleShiftService.shiftSolo(
                    target: todo, allTodos: [todo], offset: offset, intent: .relative, today: plannerToday
                ).first
            }
        case .guideChain:
            let todo = guideTodo(start, end)
            return window {
                try ScheduleShiftService.shiftWithChain(target: todo, allTodos: [todo], offset: offset, today: plannerToday).first
            }
        case .custom:
            return customMove(customTodo(start, end), offset: offset)
        }
    }

    static func customMove(_ todo: Todo, offset: DateComponents) -> String {
        guard let newStart = stepperStart(todo.windowStart, offset) else { return "!no_new_start" }
        return window { try ScheduleShiftService.shiftCustomTodo(target: todo, newStartDate: newStart) }
    }

    /// One (form, delta, length) column over `days`; keyOf(op, start) gives the chunk key before the form suffix.
    static func windowColumn(
        _ form: Form, label: String, length: Int, days: [String], keyOf: (String, String) -> String
    ) -> CalendarOracle.Chunks {
        let offset = CalendarOracle.offset(label)
        let full = CalendarOracle.full
        var sink = CalendarOracle.Sink()
        for start in days {
            guard let index = CalendarOracle.dayIndex[start], index + length < full.count else { continue }
            let end = full[index + length]
            let output = move(form, start, end, offset)
            let key = keyOf(form.op, start) + form.suffix
            sink.add(accepted(output) ? key : CalendarOracle.o10(key), start + "," + end + ">" + output)
        }
        return sink.finish()
    }

    static func o1Column(label: String, days: [String], keyOf: (String) -> String) -> CalendarOracle.Chunks {
        let offset = CalendarOracle.offset(label)
        var sink = CalendarOracle.Sink()
        for day in days {
            let output = add(day, offset)
            let key = keyOf(day)
            sink.add(CalendarOracle.inRange(output) ? key : CalendarOracle.o10(key), day + ">" + output)
        }
        return sink.finish()
    }

    // MARK: - O8, O9 (anchored Guide Todos)

    /// An on-grid anchored Guide Todo at its first window: the app's UTC mirror of the server's resolveWindow.
    static func anchoredTodo(_ anchor: Date, _ rule: ScheduleRule) -> Todo {
        let first = ScheduleShiftReplay.baselineWindow(anchor: anchor, rule: rule)
        return guideTodo(first.windowStart, first.windowEnd, rule: rule)
    }

    static func o8Column(ruleIndex: Int, rule: ScheduleRule, label: String) -> CalendarOracle.Chunks {
        let offset = CalendarOracle.offset(label)
        let name = String(format: "r%02d", ruleIndex)
        var sink = CalendarOracle.Sink()
        for day in CalendarOracle.coreCycle {
            guard let anchor = CivilDatePolicy.parse(day) else { continue }
            let todo = anchoredTodo(anchor, rule)
            let output = window {
                try ScheduleShiftService.shiftSolo(
                    target: todo, allTodos: [todo], offset: offset, intent: .relative,
                    anchorDates: [todo.id: anchor], today: plannerToday
                ).first
            }
            let key = "O8|\(name)|\(CalendarOracle.decade(day))|\(label)"
            sink.add(accepted(output) ? key : CalendarOracle.o10(key), day + ">" + output)
        }
        return sink.finish()
    }

    static func sequence(_ anchor: Date, _ rule: ScheduleRule, _ offsets: [DateComponents], anchored: Bool) -> String {
        var todo = anchoredTodo(anchor, rule)
        var out: [String] = []
        for offset in offsets {
            do {
                guard let moved = try ScheduleShiftService.shiftSolo(
                    target: todo, allTodos: [todo], offset: offset, intent: .relative,
                    anchorDates: anchored ? [todo.id: anchor] : [:], today: plannerToday
                ).first else {
                    out.append("!no_rows")
                    break
                }
                out.append(moved.windowStart + "," + moved.windowEnd)
                todo = moved
            } catch {
                out.append("!" + code(error))
                break
            }
        }
        return out.joined(separator: ";")
    }

    static func o9Column(ruleIndex: Int, rule: ScheduleRule, pair: String) -> CalendarOracle.Chunks {
        let offsets = pair.split(separator: "+").map { CalendarOracle.offset(String($0)) }
        let key = String(format: "O9|r%02d|", ruleIndex) + pair
        var sink = CalendarOracle.Sink()
        for day in CalendarOracle.o9Anchors {
            guard let anchor = CivilDatePolicy.parse(day) else { continue }
            sink.add(key, day + ">" + sequence(anchor, rule, offsets, anchored: true) + "|"
                + sequence(anchor, rule, offsets, anchored: false))
        }
        return sink.finish()
    }

    // MARK: - Full-row operations (small.json)

    /// CR-001: strict = CivilDatePolicy.isCanonical. iOS has no supported-range check yet (CS2), so the supported
    /// column is the strict one; the range rows are ledgered until CS2 lands.
    static func o4(_ row: String) -> String {
        let input = String(row.split(separator: ">", omittingEmptySubsequences: false)[0])
        let strict = CivilDatePolicy.isCanonical(input) ? "1" : "0"
        return input + ">" + strict + strict
    }

    static func o10(_ row: String) -> String {
        let input = String(row.split(separator: ">", omittingEmptySubsequences: false)[0])
        let parts = input.split(separator: "|").map(String.init)
        let bounds = parts[1].split(separator: ",").map(String.init)
        let offset = CalendarOracle.offset(parts[2])
        let output: String
        switch parts[0] {
        case "custom":
            output = customMove(customTodo(bounds[0], bounds[1]), offset: offset)
        case "guide":
            output = move(.guideSolo, bounds[0], bounds[1], offset)
        default:
            let todo = guideTodo(bounds[0], bounds[1], intent: .pinned(start: bounds[0], end: bounds[1], precision: .day))
            output = window {
                try ScheduleShiftService.shiftWithChain(target: todo, allTodos: [todo], offset: offset, today: plannerToday).first
            }
        }
        let suffix = output.hasPrefix("!") || accepted(output) ? "" : " (outside 1900-01-01..2100-12-31)"
        return input + ">" + output + suffix
    }

    /// Full rows compared in groups (oracle.js rowGroups): O4/O5 by year, O7 by zone, O10 by kind and window.
    static func group(_ op: String, _ input: String) -> String {
        switch op {
        case "O7": op + "|" + input.split(separator: "|")[0]
        case "O10": op + "|" + input.split(separator: "|").prefix(2).joined(separator: "|")
        default: op + "|" + input.prefix(4)
        }
    }

    /// Returns (iOS digests, oracle digests, first differing row per group) over the rows iOS computes.
    static func rowGroups(_ op: String, oracleRows: [String], produce: (String) -> String?) -> (
        got: [String: String], want: [String: String], firstDiff: [String: String], rows: [String: [String]]
    ) {
        var got: [String: [String]] = [:]
        var want: [String: [String]] = [:]
        var firstDiff: [String: String] = [:]
        for row in oracleRows {
            guard let mine = produce(row) else { continue }
            let key = group(op, String(row.split(separator: ">", omittingEmptySubsequences: false)[0]))
            got[key, default: []].append(mine)
            want[key, default: []].append(row)
            if mine != row, firstDiff[key] == nil { firstDiff[key] = mine + " (oracle " + row + ")" }
        }
        return (got.mapValues(CalendarOracle.digest), want.mapValues(CalendarOracle.digest), firstDiff,
                got.filter { firstDiff[$0.key] != nil })
    }
}
