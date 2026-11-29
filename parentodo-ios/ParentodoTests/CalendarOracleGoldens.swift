// replay-pin: dd4153f8bacc
import Foundation
@testable import Parentodo

// The goldens of goldens.json that iOS can run, each through the app's real path, formatted as goldens.py
// evaluates them ("S..E", "refused:<code>", joined with " / " or " ; "). Zone, device calendar and
// minimumDaysInFirstWeek inputs are applied here; the server runs the same goldens without them.

@MainActor
enum OracleSelection {
    static func calendar(
        zone: TimeZone, firstWeekday: Int? = nil, minimumDays: Int? = nil,
        identifier: Calendar.Identifier = .gregorian, locale: String? = nil
    ) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = zone
        if let locale { calendar.locale = Locale(identifier: locale) }
        if let firstWeekday { calendar.firstWeekday = firstWeekday }
        if let minimumDays { calendar.minimumDaysInFirstWeek = minimumDays }
        return calendar
    }

    /// The New Todo sheet's view model for a device calendar (it makes its own Gregorian copy of it).
    static func viewModel(_ calendar: Calendar, today: Date) -> NewEditViewModel {
        NewEditViewModel(store: FamilyDataStore(), today: today, calendar: calendar)
    }

    static func window(_ model: NewEditViewModel, _ chip: DateChipCategory, _ portion: MonthPortionSelection? = nil) -> String {
        model.selectedChip = chip
        model.selectedPortion = portion
        model.selectedDate = nil
        let resolved = model.resolvedWindow
        return resolved.windowStart + "," + resolved.windowEnd
    }

    /// Noon of a civil day in a zone: the instant a device in that zone reads as that day.
    static func noon(_ day: String, in zone: TimeZone) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    static func portion(_ part: String) -> MonthPortionSelection {
        switch part {
        case "early": .early
        case "mid": .mid
        case "late": .late
        default: .whole
        }
    }

    static func chip(_ selection: [String: Any]) -> DateChipCategory {
        switch selection["kind"] as? String {
        case "today": .today
        case "tomorrow": .tomorrow
        case "thisWeek": .thisWeek
        case "nextWeek": .nextWeek
        default: .month(year: selection["year"] as? Int ?? 0, month: selection["month"] as? Int ?? 0)
        }
    }
}

@MainActor
enum OracleGoldens {
    /// [golden id: iOS value] and [golden id: the part of the expected value iOS is compared with].
    static func run(_ goldens: [[String: Any]]) -> (results: [String: String], oracle: [String: String]) {
        var results: [String: String] = [:]
        var oracle: [String: String] = [:]
        for golden in goldens {
            guard let id = golden["id"] as? String, let kind = golden["kind"] as? String,
                  let input = golden["input"] as? [String: Any], let expected = golden["expected"] as? String else { continue }
            let value: String?
            var want = expected
            switch kind {
            case "add": value = OracleRows.add(input["date"] as? String ?? "", CalendarOracle.offset(input["offset"]))
            case "guide_stored": value = guideStored(input)
            case "custom": value = custom(input)
            case "select": value = select(input)
            case "weeks": value = weeks(input)
            case "guide_sequence": value = guideSequence(input)
            case "bridge": value = bridge(input)
            case "strict", "supported": value = strings(input, supported: kind == "supported")
            case "past_check": value = pastCheck(input)
            case "zone_facts":
                value = zoneFacts(input)
                want = expected.components(separatedBy: ", ").prefix(3).joined(separator: ", ")
            case "solo_shift": value = soloShift(input)
            default: value = nil
            }
            if let value {
                results[id] = value
                oracle[id] = want
            }
        }
        return (results, oracle)
    }

    // replay-path: none (a window text such as 2027-03-01..2027-03-31, not a path)
    private static func win(_ row: String) -> String {
        row.hasPrefix("!") ? "refused:" + row.dropFirst() : row.replacingOccurrences(of: ",", with: "..")
    }

    private static func bounds(_ json: Any?) -> (String, String) {
        let window = json as? [String: Any] ?? [:]
        return (window["start"] as? String ?? "", window["end"] as? String ?? "")
    }

    private static func guideStored(_ input: [String: Any]) -> String {
        let (start, end) = bounds(input["window"])
        return win(OracleRows.move(.guideSolo, start, end, CalendarOracle.offset(input["offset"])))
    }

    /// A Custom move is the sheet's new start (stepper add, or the picked day) through shiftCustomTodo.
    private static func custom(_ input: [String: Any]) -> String {
        let (start, end) = bounds(input["window"])
        let todo = OracleRows.customTodo(start, end)
        guard let picked = input["picked"] as? String else {
            return win(OracleRows.customMove(todo, offset: CalendarOracle.offset(input["offset"])))
        }
        return win(OracleRows.window { try ScheduleShiftService.shiftCustomTodo(target: todo, newStartDate: picked) })
    }

    private static func deviceCalendar(_ input: [String: Any], firstWeekday: Int? = nil, minimumDays: Int? = nil) -> Calendar {
        let zone = (input["zone"] as? String).flatMap(TimeZone.init(identifier:)) ?? .gmt
        let identifier: Calendar.Identifier = switch input["device_calendar"] as? String {
        case "buddhist": .buddhist
        case "islamicUmmAlQura": .islamicUmmAlQura
        default: .gregorian
        }
        return OracleSelection.calendar(
            zone: zone, firstWeekday: firstWeekday, minimumDays: minimumDays,
            identifier: identifier, locale: input["locale"] as? String
        )
    }

    private static func select(_ input: [String: Any]) -> String? {
        let calendar = deviceCalendar(input)
        guard let today = OracleSelection.noon(input["today"] as? String ?? "", in: calendar.timeZone) else { return nil }
        let model = OracleSelection.viewModel(calendar, today: today)
        let selections = input["selections"] as? [[String: Any]] ?? []
        return selections.map { selection in
            win(OracleSelection.window(model, OracleSelection.chip(selection),
                                       (selection["part"] as? String).map(OracleSelection.portion)))
        }.joined(separator: " / ")
    }

    private static func weeks(_ input: [String: Any]) -> String? {
        let cases = input["cases"] as? [[String: Any]] ?? []
        let minimums = input["minimum_days_in_first_week"] as? [Int]
        var out: [String] = []
        for (index, weekCase) in cases.enumerated() {
            let calendar = deviceCalendar(
                input, firstWeekday: weekCase["first_weekday"] as? Int, minimumDays: minimums?[index]
            )
            guard let today = OracleSelection.noon(weekCase["today"] as? String ?? "", in: calendar.timeZone) else { return nil }
            let model = OracleSelection.viewModel(calendar, today: today)
            let kinds = weekCase["kinds"] as? [String] ?? []
            out.append(kinds.map { win(OracleSelection.window(model, OracleSelection.chip(["kind": $0]))) }
                .joined(separator: " ; "))
        }
        return out.joined(separator: " / ")
    }

    /// goldens.py ruleFromBaseline: distance zero, no target, the baseline's duration.
    private static func rule(_ baseline: [String: Any]) -> ScheduleRule {
        let duration = (baseline["duration"] as? [String: Int]).map {
            WindowDuration.components(DateComponents(month: $0["month"], day: $0["day"]))
        }
        return ScheduleRule(distance: DateComponents(), windowDuration: duration)
    }

    private static func guideSequence(_ input: [String: Any]) -> String {
        let (start, end) = bounds(input["window"])
        let baseline = input["baseline"] as? [String: Any]
        var todo = OracleRows.guideTodo(start, end, rule: baseline.map(rule))
        let anchor = (baseline?["start"] as? String).flatMap(CivilDatePolicy.parse)
        let deltas = input["deltas"] as? [[String: Int]] ?? []
        return deltas.map { delta in
            do {
                guard let moved = try ScheduleShiftService.shiftSolo(
                    target: todo, allTodos: [todo], offset: CalendarOracle.offset(delta), intent: .relative,
                    anchorDates: anchor.map { [todo.id: $0] } ?? [:], today: OracleRows.plannerToday
                ).first else { return "refused:no_rows" }
                todo = moved
                // replay-path: none (a window text such as 2027-03-01..2027-03-31, not a path)
                return moved.windowStart + ".." + moved.windowEnd
            } catch {
                return "refused:" + OracleRows.code(error)
            }
        }.joined(separator: " ; ")
    }

    /// G35: a pinned move, then a relative move of the pinned row (the bridge), both soloRelative/soloPinned.
    private static func bridge(_ input: [String: Any]) -> String {
        let baseline = input["baseline"] as? [String: Any] ?? [:]
        let (start, end) = bounds(baseline)
        let todo = OracleRows.guideTodo(start, end, rule: rule(baseline))
        guard let anchor = CivilDatePolicy.parse(start) else { return "refused:anchor" }
        return win(OracleRows.window {
            guard let pinned = try ScheduleShiftService.shiftSolo(
                target: todo, allTodos: [todo], offset: CalendarOracle.offset(input["pinned_delta"]), intent: .pinned,
                anchorDates: [todo.id: anchor], today: OracleRows.plannerToday
            ).first else { return nil }
            return try ScheduleShiftService.shiftSolo(
                target: pinned, allTodos: [pinned], offset: CalendarOracle.offset(input["relative_delta"]),
                intent: .relative, anchorDates: [pinned.id: anchor], today: OracleRows.plannerToday
            ).first
        })
    }

    private static func strings(_ input: [String: Any], supported: Bool) -> String {
        (input["strings"] as? [String] ?? []).map { value in
            let flags = OracleRows.o4(value + ">").split(separator: ">").last.map(Array.init) ?? []
            guard supported else { return flags.first == "1" ? "valid" : "invalid" }
            return "strict=" + (flags.first == "1" ? "yes" : "no") + " supported=" + (flags.last == "1" ? "yes" : "no")
        }.joined(separator: " / ")
    }

    /// CR-080 on iOS is the sheet's client check (customWindowEndsOnOrAfterToday); a refusal there is reported with
    /// the server's code so the golden compares one meaning.
    private static func pastCheck(_ input: [String: Any]) -> String {
        let today = input["today"] as? String ?? ""
        let todo = OracleRows.customTodo("2026-11-01", "2026-11-01")
        let store = FamilyDataStore()
        store.todos = [todo]
        let model = ScheduleEditViewModel(todo: todo, store: store, now: fixedNow(today))
        return (input["ends"] as? [String] ?? []).map { end in
            guard let target = Date.fromISODateString(end) else { return "refused:invalid" }
            do {
                return try model.customWindowEndsOnOrAfterToday(live: todo, targetStart: target)
                    ? "accepted" : "refused:window_end_before_today"
            } catch {
                return "threw:\(error)"
            }
        }.joined(separator: " / ")
    }

    /// G39's device facts: the civil date a device reads at each instant in UTC-12, UTC and UTC+14.
    private static func zoneFacts(_ input: [String: Any]) -> String {
        let instants = (input["instants"] as? [Int] ?? []).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        return [("utc-12", "Etc/GMT+12"), ("utc", "UTC"), ("kiritimati", "Pacific/Kiritimati")].map { name, zone in
            let timeZone = TimeZone(identifier: zone) ?? .gmt
            return name + "=" + instants.map { $0.isoDateString(in: timeZone) }.joined(separator: "/")
        }.joined(separator: ", ")
    }

    /// G40-G43: a Custom Todo moves through the sheet's new start; a Guide Todo through shiftSolo.
    private static func soloShift(_ input: [String: Any]) -> String {
        let todoJSON = input["todo"] as? [String: Any] ?? [:]
        let (start, end) = bounds(todoJSON)
        let offset = CalendarOracle.offset(input["delta"])
        guard todoJSON["guide_id"] != nil else {
            return win(OracleRows.customMove(OracleRows.customTodo(start, end), offset: offset))
        }
        return win(OracleRows.move(.guideSolo, start, end, offset))
    }
}
