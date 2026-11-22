import Foundation
import Testing
@testable import Parentodo

/// Step 4, Swift side: the Node outputs in Fixtures/ShiftParity must come out of the Swift code too.
/// Selections run in every listed zone and device calendar: NewEditViewModel takes the device calendar, and the
/// zone travels on it. The shift planner takes neither and always uses CivilDatePolicy's UTC Gregorian calendar,
/// so shift vectors run once. The process zone is never moved: that flips ungated tests running alongside.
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

    @Test("both vector files load and list every required zone and calendar")
    func vectorsLoad() throws {
        let file = try #require(try ShiftParityCatalog.load(), "no seed-swift-vectors.json in Fixtures/ShiftParity")
        print("SHIFT-PARITY seed shift=\(file.shift.count) selection=\(file.selection.count)")
        #expect(file.version == 1)
        #expect(!file.shift.isEmpty)
        #expect(!file.selection.isEmpty)
        #expect(Set(Self.requiredZones).isSubset(of: file.timeZones), "\(file.timeZones)")
        #expect(Set(Self.requiredCalendars).isSubset(of: file.deviceCalendars), "\(file.deviceCalendars)")
        let server = try #require(try ShiftParityCatalog.loadServer(), "no vectors.json in Fixtures/ShiftParity")
        print("SHIFT-PARITY server vectors=\(server.vectors.count) seed=\(server.seed)")
        #expect(server.version == 1)
        #expect(server.vectors.count == server.count)
        #expect(!server.vectors.isEmpty)
        #expect(Set(Self.requiredZones).isSubset(of: server.zones), "\(server.zones)")
    }

    @Test("server vectors: Swift gives the Node outcome, except the listed known differences")
    func serverVectors() throws {
        let file = try #require(try ShiftParityCatalog.loadServer())
        let known = ShiftParityKnownDifferences.self
        let ids = Set(file.vectors.map(\.id))
        for id in known.vectors.keys where !ids.contains(id) {
            Issue.record("known difference \(id) names no vector in vectors.json")
        }
        var differing = 0
        for vector in file.vectors {
            let node = vector.node
            let swift = ServerParitySwiftRunner.run(vector)
            let listed = known.vectors[vector.id]
            if node.agrees(with: swift) {
                if let listed {
                    Issue.record("\(vector.id) is a known difference (\(listed)) but now agrees. Remove the entry.")
                }
                continue
            }
            differing += 1
            let found = known.classify(vector, node: node, swift: swift)
            print("PARITY-DIFF \(vector.id) \(found) | \(vector.input) | node \(node) | swift \(swift)")
            if let listed {
                #expect(found == listed, "\(vector.id) is listed as \(listed) but differs as \(found)")
            } else {
                Issue.record("\(vector.id) \(found)\n  input \(vector.input)\n  node  \(node)\n  swift \(swift)")
            }
        }
        print("SHIFT-PARITY server differing=\(differing) listed=\(known.vectors.count)")
    }

    @Test("hand-written shift vectors give the expected windows and intents")
    func shiftVectors() throws {
        let file = try #require(try ShiftParityCatalog.load())
        for vector in file.shift {
            let actual = try? Self.plan(vector)
            guard vector.expect.ok else {
                let refused = actual == nil || actual?.isEmpty == true
                #expect(refused, "\(vector.id): Node refuses, Swift planned \(actual ?? [])")
                continue
            }
            let expected = (vector.expect.changed ?? []).map(Self.normalized).sorted { $0.id < $1.id }
            let swift = actual.map { "\($0)" } ?? "refused"
            #expect(actual == expected, "\(vector.id)\n  node  \(expected)\n  swift \(swift)")
        }
    }

    @Test("selection vectors give the Node window in every device zone and calendar")
    func selectionVectors() throws {
        let file = try #require(try ShiftParityCatalog.load())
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
                    let actual = try Self.resolve(vector, device: device)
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
        return changed.map(ShiftParityRow.init(todo:)).sorted { $0.id < $1.id }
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
