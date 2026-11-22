import Foundation
import Testing
@testable import Parentodo

/// Step 4, Swift side: the Node outputs in Fixtures/ShiftParity must come out of the Swift code too, in every
/// listed device time zone, and for selections in every device calendar (NewEditViewModel takes the device
/// calendar; the shift planner takes none and always uses CivilDatePolicy's UTC Gregorian calendar).
@Suite("Shift parity vectors: Swift matches the Node outputs")
@MainActor
struct ShiftParityVectorTests {
    static let requiredZones = ["UTC", "Asia/Seoul", "America/Los_Angeles", "America/Nuuk", "Pacific/Kiritimati"]
    static let requiredCalendars = ["gregorian", "buddhist", "japanese", "islamic"]

    private static let deviceCalendars: [String: (Calendar.Identifier, String)] = [
        "gregorian": (.gregorian, "en_US"),
        "buddhist": (.buddhist, "th_TH"),
        "japanese": (.japanese, "ja_JP"),
        "islamic": (.islamicUmmAlQura, "ar_SA")
    ]

    @Test("the vector file loads and lists every required zone and calendar")
    func vectorsLoad() throws {
        let loaded = try #require(try ShiftParityCatalog.load(), "no vectors in Fixtures/ShiftParity")
        let counts = "shift=\(loaded.file.shift.count) selection=\(loaded.file.selection.count)"
        print("SHIFT-PARITY file=\(loaded.name) \(counts)")
        #expect(loaded.file.version == 1)
        #expect(!loaded.file.shift.isEmpty)
        #expect(!loaded.file.selection.isEmpty)
        #expect(Set(Self.requiredZones).isSubset(of: loaded.file.timeZones), "\(loaded.file.timeZones)")
        #expect(Set(Self.requiredCalendars).isSubset(of: loaded.file.deviceCalendars), "\(loaded.file.deviceCalendars)")
    }

    @Test("shift vectors give the Node windows and intents in every device zone", ProcessWideStateSerialized())
    func shiftVectors() throws {
        let file = try #require(try ShiftParityCatalog.load()).file
        for zone in Self.zones(file) {
            for vector in file.shift {
                let label = "\(vector.id) [\(zone)]"
                let actual = try FormalTraceDeviceZone.with(zone) { try? Self.plan(vector) }
                guard vector.expect.ok else {
                    let refused = actual == nil || actual?.isEmpty == true
                    #expect(refused, "\(label): Node refuses, Swift planned \(actual ?? [])")
                    continue
                }
                let expected = (vector.expect.changed ?? []).map(Self.normalized).sorted { $0.id < $1.id }
                let swift = actual.map { "\($0)" } ?? "refused"
                #expect(actual == expected, "\(label)\n  node  \(expected)\n  swift \(swift)")
            }
        }
    }

    @Test("selection vectors give the Node window in every device zone and calendar", ProcessWideStateSerialized())
    func selectionVectors() throws {
        let file = try #require(try ShiftParityCatalog.load()).file
        let calendars = Set(Self.requiredCalendars).union(file.deviceCalendars).sorted()
        for zone in Self.zones(file) {
            let timeZone = try #require(TimeZone(identifier: zone))
            for name in calendars {
                let (identifier, locale) = try #require(Self.deviceCalendars[name], "unknown device calendar \(name)")
                for vector in file.selection {
                    var device = Calendar(identifier: identifier)
                    device.locale = Locale(identifier: locale)
                    device.timeZone = timeZone
                    device.firstWeekday = vector.firstWeekday
                    let actual = try FormalTraceDeviceZone.with(zone) { try Self.resolve(vector, device: device) }
                    let label = "\(vector.id) [\(zone) \(name)]"
                    #expect(actual == vector.expect, "\(label): node \(vector.expect), swift \(actual)")
                }
            }
        }
    }

    private static func zones(_ file: ShiftParityFile) -> [String] {
        var zones = requiredZones
        zones.append(contentsOf: file.timeZones.filter { !zones.contains($0) })
        return zones
    }

    private static func normalized(_ row: ShiftParityRow) -> ShiftParityRow {
        ShiftParityRow(
            id: row.id,
            windowStart: row.windowStart,
            windowEnd: row.windowEnd,
            intent: row.intent.map {
                ShiftParityIntent(kind: $0.kind, offset: $0.offset?.normalized, start: $0.start, end: $0.end)
            }
        )
    }

    private static func plan(_ vector: ShiftParityShiftVector) throws -> [ShiftParityRow] {
        let todos = try vector.todos.map(todo)
        let target = try #require(todos.first { $0.id == vector.target }, "\(vector.id): no target")
        let offset = vector.offset.components
        let changed: [Todo]
        switch vector.mode {
        case "chain":
            changed = try ScheduleShiftService.shiftWithChain(target: target, allTodos: todos, offset: offset)
        case "soloRelative", "soloPinned":
            changed = try ScheduleShiftService.shiftSolo(
                target: target, allTodos: todos, offset: offset,
                intent: vector.mode == "soloPinned" ? .pinned : .relative
            )
        default:
            Issue.record("\(vector.id): UNSUPPORTED mode \(vector.mode)")
            changed = []
        }
        return changed.map(row).sorted { $0.id < $1.id }
    }

    private static func todo(_ input: ShiftParityTodo) throws -> Todo {
        Todo(
            id: input.id,
            guideId: "parity-guide",
            subscriptionId: "parity-sub",
            title: input.id,
            subjectKindOverride: .member,
            subjectMemberIdOverride: "parity-child",
            shiftIntent: try input.intent.map(shiftIntent) ?? .unchanged,
            sortOrder: input.sortOrder,
            windowStart: input.windowStart,
            windowEnd: input.windowEnd,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: input.status == "done" ? .done : .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    private static func shiftIntent(_ intent: ShiftParityIntent) throws -> ShiftIntent {
        switch intent.kind {
        case "relativeOffset":
            return .relativeOffset(try #require(intent.offset).components)
        case "pinned":
            return .pinned(start: try #require(intent.start), end: try #require(intent.end), precision: .week)
        default:
            throw FormalTraceCatalogError.unreadable("intent", NSError(domain: intent.kind, code: 0))
        }
    }

    private static func row(_ todo: Todo) -> ShiftParityRow {
        let intent: ShiftParityIntent?
        switch todo.shiftIntent ?? .unchanged {
        case .unchanged: intent = nil
        case .relativeOffset(let offset):
            intent = ShiftParityIntent(kind: "relativeOffset", offset: ShiftParityOffset(offset), start: nil, end: nil)
        case .pinned(let start, let end, _):
            intent = ShiftParityIntent(kind: "pinned", offset: nil, start: start, end: end)
        }
        return ShiftParityRow(id: todo.id, windowStart: todo.windowStart, windowEnd: todo.windowEnd, intent: intent)
    }

    /// Drives the New Todo sheet the way a user picks the chip, with the device calendar the app would pass.
    private static func resolve(
        _ vector: ShiftParitySelectionVector,
        device: Calendar
    ) throws -> ShiftParitySelectionVector.Expect {
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = device.timeZone
        let parts = vector.today.split(separator: "-").compactMap { Int($0) }
        let todayParts = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)
        let today = try #require(civil.date(from: todayParts))
        let viewModel = NewEditViewModel(store: FamilyDataStore(), today: today, calendar: device)
        let selection = vector.selection
        switch selection.kind {
        case "today": viewModel.selectChip(.today)
        case "tomorrow": viewModel.selectChip(.tomorrow)
        case "thisWeek": viewModel.selectChip(.thisWeek)
        case "nextWeek": viewModel.selectChip(.nextWeek)
        case "month":
            let year = try #require(selection.year)
            let month = try #require(selection.month)
            viewModel.selectChip(.month(year: year, month: month))
            switch selection.portion ?? "all" {
            case "all": viewModel.selectPortion(.whole)
            case "early": viewModel.selectPortion(.early)
            case "mid": viewModel.selectPortion(.mid)
            case "late": viewModel.selectPortion(.late)
            case "date":
                viewModel.selectPortion(.specificDate)
                let day = try #require(selection.day)
                let picked = DateComponents(year: year, month: month, day: day, hour: 12)
                viewModel.selectSpecificDate(try #require(civil.date(from: picked)))
            default: Issue.record("\(vector.id): UNSUPPORTED portion \(selection.portion ?? "nil")")
            }
        default:
            Issue.record("\(vector.id): UNSUPPORTED selection \(selection.kind)")
        }
        let window = viewModel.resolvedWindow
        return .init(windowStart: window.windowStart, windowEnd: window.windowEnd, precision: window.precision.rawValue)
    }
}
