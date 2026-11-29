// replay-pin: e242ac1a763e
import Foundation
import Testing
@testable import Parentodo

@Suite("Shared anchored Guide shift fixture")
struct AnchoredGuideShiftFixtureTests {
    struct Window: Decodable {
        let start: String
        let end: String
        let offset: [String: Int]?
    }

    struct Vector: Decodable, CustomTestStringConvertible {
        let name: String
        let anchor: String?
        let rule: ScheduleRule
        let stored: Window
        let offset: [String: Int]
        let expected: Window

        var testDescription: String { name }
    }

    private struct Fixture: Decodable {
        let vectors: [Vector]
    }

    static let vectors: [Vector] = (try? loadVectors()) ?? []

    // replay-path: functions/test/fixtures/anchored-guide-shift.json
    private static func loadVectors() throws -> [Vector] {
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<6 {
            let candidate = dir.appendingPathComponent("functions/test/fixtures/anchored-guide-shift.json")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: candidate)).vectors
            }
            dir.deleteLastPathComponent()
        }
        throw CocoaError(.fileNoSuchFile)
    }

    private static func components(_ values: [String: Int]) -> DateComponents {
        DateComponents(year: values["year"], month: values["month"], day: values["day"])
    }

    private static func storedTodo(_ vector: Vector) -> Todo {
        Todo(
            id: "t1",
            guideId: "g1",
            subscriptionId: "g1__child-1",
            title: "t1",
            subjectKindOverride: .member,
            subjectMemberIdOverride: "child-1",
            anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .birthDate),
            anchorOffset: nil,
            scheduleRule: vector.rule,
            shiftIntent: vector.stored.offset.map { .relativeOffset(components($0)) } ?? .unchanged,
            sortOrder: 1,
            windowStart: vector.stored.start,
            windowEnd: vector.stored.end,
            precision: .period,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    private static func anchorDates(_ vector: Vector, todoId: String) throws -> [String: Date] {
        guard let anchor = vector.anchor else { return [:] }
        return [todoId: try #require(CivilDatePolicy.parse(anchor))]
    }

    @Test("the fixture is readable from the repository")
    func fixtureLoads() {
        #expect(Self.vectors.count >= 7)
    }

    @Test("a chain shift moves the Todo by exactly the requested amount", arguments: vectors)
    func chainShift(vector: Vector) throws {
        let todo = Self.storedTodo(vector)
        let anchorDates = try Self.anchorDates(vector, todoId: todo.id)
        let shifted = try #require(try ScheduleShiftService.shiftWithChain(
            target: todo,
            allTodos: [todo],
            offset: Self.components(vector.offset),
            anchorDates: anchorDates
        ).first)
        #expect([shifted.windowStart, shifted.windowEnd] == [vector.expected.start, vector.expected.end])
    }

    @Test("a solo relative shift moves the Todo by exactly the requested amount", arguments: vectors)
    func soloShift(vector: Vector) throws {
        let todo = Self.storedTodo(vector)
        let anchorDates = try Self.anchorDates(vector, todoId: todo.id)
        let shifted = try #require(try ScheduleShiftService.shiftSolo(
            target: todo,
            allTodos: [todo],
            offset: Self.components(vector.offset),
            anchorDates: anchorDates
        ).first)
        #expect([shifted.windowStart, shifted.windowEnd] == [vector.expected.start, vector.expected.end])
    }
}
