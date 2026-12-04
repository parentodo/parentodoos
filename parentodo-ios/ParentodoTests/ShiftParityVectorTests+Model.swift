import Foundation
@testable import Parentodo

// Step 4 parity vectors, read from Fixtures/ShiftParity. vectors.json is lane NR's file generated from
// functions/src (decoded in ShiftParityVectorTests+Server.swift); seed-swift-vectors.json holds the
// hand-written shift cases and the selection vectors, whose outputs came from one run of the Node code.

struct ShiftParityFile: Decodable {
    let version: Int
    let timeZones: [String]
    let deviceCalendars: [String]
    let shift: [ShiftParityShiftVector]
    let selection: [ShiftParitySelectionVector]
}

/// Offset components as the Node planner takes them: { year, month, week, day }, absent = 0.
struct ShiftParityOffset: Codable, Equatable, CustomStringConvertible {
    let year: Int?
    let month: Int?
    let week: Int?
    let day: Int?

    init(_ components: DateComponents) {
        func nonZero(_ value: Int?) -> Int? { value == 0 ? nil : value }
        year = nonZero(components.year)
        month = nonZero(components.month)
        week = nonZero(components.weekOfYear)
        day = nonZero(components.day)
    }

    var components: DateComponents {
        DateComponents(year: year, month: month, day: day, weekOfYear: week)
    }

    var normalized: Self { Self(components) }

    var description: String {
        "{y:\(year ?? 0) m:\(month ?? 0) w:\(week ?? 0) d:\(day ?? 0)}"
    }
}

struct ShiftParityIntent: Codable, Equatable, CustomStringConvertible {
    let kind: String
    let offset: ShiftParityOffset?
    let start: String?
    let end: String?

    var description: String {
        kind == "pinned" ? "pinned(\(start ?? "?"),\(end ?? "?"))" : "\(kind)\(offset?.description ?? "")"
    }
}

struct ShiftParityTodo: Decodable {
    let id: String
    let sortOrder: Int
    let status: String
    let windowStart: String
    let windowEnd: String
    let intent: ShiftParityIntent?
}

struct ShiftParityRow: Codable, Equatable, CustomStringConvertible {
    let id: String
    let windowStart: String
    let windowEnd: String
    let intent: ShiftParityIntent?

    var description: String { "\(id)[\(windowStart)..\(windowEnd)] \(intent?.description ?? "nil")" }
}

struct ShiftParityShiftVector: Decodable {
    struct Expect: Decodable {
        let ok: Bool
        let changed: [ShiftParityRow]?
    }

    let id: String
    let mode: String
    let target: String
    let offset: ShiftParityOffset
    let todos: [ShiftParityTodo]
    let expect: Expect
}

struct ShiftParitySelectionVector: Decodable {
    struct Selection: Decodable {
        let kind: String
        let year: Int?
        let month: Int?
        let portion: String?
        let day: Int?
    }

    struct Expect: Decodable, Equatable {
        let windowStart: String
        let windowEnd: String
        let precision: String
    }

    let id: String
    let today: String
    let firstWeekday: Int
    let selection: Selection
    let expect: Expect
}

private final class ShiftParityBundleToken {}

enum ShiftParityCatalog {
    static let seedFile = "seed-swift-vectors.json"
    static let serverFile = "vectors.json"

    static var directory: URL? {
        Bundle(for: ShiftParityBundleToken.self)
            .url(forResource: "Fixtures", withExtension: nil)?
            .appendingPathComponent("ShiftParity", isDirectory: true)
    }

    static func load() throws -> ShiftParityFile? {
        guard let data = try data(seedFile) else { return nil }
        return try JSONDecoder().decode(ShiftParityFile.self, from: data)
    }

    static func loadServer() throws -> ServerParityFile? {
        guard let data = try data(serverFile) else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(ServerParityFile.self, from: data)
    }

    private static func data(_ name: String) throws -> Data? {
        guard let url = directory?.appendingPathComponent(name),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }
}
