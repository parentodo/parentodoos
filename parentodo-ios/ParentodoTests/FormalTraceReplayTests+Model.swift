import Foundation
@testable import Parentodo

// The shared formal trace contract (one trace per JSON file) as the Swift replay reads it.
// Files live in Fixtures/FormalTraces/tlc (TLC export) and Fixtures/FormalTraces/seed (hand-written).

struct FormalTrace: Decodable {
    let version: Int
    let model: String
    let source: String
    let epoch: String
    let today: Int
    let todos: [FormalTraceTodo]
    let steps: [FormalTraceStep]
}

struct FormalTraceWindow: Codable, Equatable {
    let start: Int
    let end: Int
}

enum FormalTraceIntent: Codable, Equatable, CustomStringConvertible {
    case relativeOffset(days: Int)
    case pinned(start: Int, end: Int)
    /// A Swift intent the contract cannot express (a month or year offset). Never decoded from a trace.
    case unrepresentable(String)

    private enum CodingKeys: String, CodingKey { case kind, days, start, end }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .kind)
        switch kind {
        case "relativeOffset":
            self = .relativeOffset(days: try container.decode(Int.self, forKey: .days))
        case "pinned":
            self = .pinned(
                start: try container.decode(Int.self, forKey: .start),
                end: try container.decode(Int.self, forKey: .end)
            )
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: container, debugDescription: "Unknown intent kind \(kind)"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .relativeOffset(let days):
            try container.encode("relativeOffset", forKey: .kind)
            try container.encode(days, forKey: .days)
        case .pinned(let start, let end):
            try container.encode("pinned", forKey: .kind)
            try container.encode(start, forKey: .start)
            try container.encode(end, forKey: .end)
        case .unrepresentable(let text):
            try container.encode(text, forKey: .kind)
        }
    }

    var description: String {
        switch self {
        case .relativeOffset(let days): return "relativeOffset(\(days))"
        case .pinned(let start, let end): return "pinned(\(start),\(end))"
        case .unrepresentable(let text): return "unrepresentable(\(text))"
        }
    }
}

struct FormalTraceTodo: Codable, Equatable, CustomStringConvertible {
    let id: String
    let sortOrder: Int
    let kind: String
    let window: FormalTraceWindow
    let status: String
    let occurredOn: Int?
    let intent: FormalTraceIntent?

    var description: String {
        "\(id){so=\(sortOrder) \(kind) [\(window.start),\(window.end)] \(status) "
            + "occ=\(occurredOn.map(String.init) ?? "nil") intent=\(intent?.description ?? "nil")}"
    }
}

struct FormalTraceStep: Decodable {
    struct Expect: Decodable {
        let ok: Bool
        let todos: [FormalTraceTodo]?
        let error: String?
    }

    let action: String
    let target: String
    let occurredOn: Int?
    let delta: Int?
    let mode: String?
    let expect: Expect
}

/// Day N of a trace is the civil date epoch + N days (Gregorian, UTC civil calendar).
struct FormalTraceDays {
    let epoch: String

    func civil(_ day: Int) throws -> String {
        try ScheduleShiftService.addDays(day, to: epoch)
    }

    func day(_ civil: String) throws -> Int {
        try ScheduleShiftService.daysBetween(epoch, civil)
    }
}

private final class FormalTraceBundleToken {}

enum FormalTraceCatalogError: Error, CustomStringConvertible {
    case missingFixtures
    case unreadable(String, Error)

    var description: String {
        switch self {
        case .missingFixtures:
            return "Fixtures folder is not in the ParentodoTests bundle; check project.yml (type: folder)."
        case .unreadable(let id, let error):
            return "\(id) is not a valid formal trace: \(error)"
        }
    }
}

/// Every JSON under Fixtures/FormalTraces/tlc and Fixtures/FormalTraces/seed. A trace id is "<folder>/<file>".
enum FormalTraceCatalog {
    static let folders = ["tlc", "seed"]

    static var fixtures: URL? {
        Bundle(for: FormalTraceBundleToken.self).url(forResource: "Fixtures", withExtension: nil)
    }

    static var root: URL? {
        fixtures?.appendingPathComponent("FormalTraces", isDirectory: true)
    }

    static func traceIDs(in folder: String) -> [String] {
        guard let directory = root?.appendingPathComponent(folder, isDirectory: true),
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names.filter { $0.hasSuffix(".json") }.sorted().map { "\(folder)/\($0)" }
    }

    static func traceIDs() -> [String] {
        folders.flatMap(traceIDs(in:))
    }

    static func load(_ id: String) throws -> FormalTrace {
        guard let url = root?.appendingPathComponent(id) else { throw FormalTraceCatalogError.missingFixtures }
        do {
            return try JSONDecoder().decode(FormalTrace.self, from: Data(contentsOf: url))
        } catch {
            throw FormalTraceCatalogError.unreadable(id, error)
        }
    }
}
