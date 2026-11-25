import Foundation
@testable import Parentodo

/// The TLC-exported replay fixtures in Fixtures/FormalReconcilerTraces
/// (.agents/skills/formal-scheduler/export-traces.sh), decoded into the driver's SeedTrace.
enum FormalReconcilerTraceCatalog {
    private final class BundleToken {}

    static var root: URL? {
        Bundle(for: BundleToken.self).url(forResource: "Fixtures", withExtension: nil)?
            .appendingPathComponent("FormalReconcilerTraces", isDirectory: true)
    }

    static func names() -> [String] {
        guard let root, let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.filter { $0.hasSuffix(".json") }.sorted()
    }

    static func load(_ name: String) throws -> SeedTrace {
        guard let url = root?.appendingPathComponent(name) else {
            throw ReplayFailure(description: "Fixtures/FormalReconcilerTraces is not in the test bundle")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        guard fixture.version == 1 else { throw ReplayFailure(description: "\(name): version \(fixture.version)") }
        return SeedTrace(
            name: name,
            world: try fixture.world.map(Self.value),
            steps: try fixture.steps.map { step in
                SeedStep(
                    try step.action.seedAction(),
                    expect: SeedProjection(
                        live: step.expect.live.map {
                            AbstractRequest(id: $0.id, body: $0.body, day: $0.day, session: $0.session)
                        },
                        claims: step.expect.claims,
                        gates: step.expect.gates,
                        debounceArmed: step.expect.debounceArmed,
                        completedPasses: step.expect.completedPasses,
                        deniedSeen: step.expect.deniedSeen,
                        links: step.expect.links
                    ),
                    passGates: Dictionary(uniqueKeysWithValues: try step.passGates.map { key, gate in
                        guard let pass = Int(key) else { throw ReplayFailure(description: "\(name): pass \(key)") }
                        return (pass, gate)
                    })
                )
            },
            background: fixture.background ?? false
        )
    }

    static func value(_ raw: String) throws -> AbstractValue {
        guard let value = AbstractValue(rawValue: raw) else { throw ReplayFailure(description: "world value \(raw)") }
        return value
    }

    private struct Fixture: Decodable {
        let version: Int
        let world: [String]
        let background: Bool?
        let steps: [Step]
    }

    private struct Step: Decodable {
        let action: Action
        let expect: Expect
        let passGates: [String: String]
    }

    private struct Request: Decodable {
        let id: String
        let body: [String]
        let day: Int
        let session: Int
    }

    private struct Expect: Decodable {
        let live: [Request]
        let claims: [String]
        let gates: [String]
        let debounceArmed: Bool
        let completedPasses: Int
        let deniedSeen: Bool
        let links: Int
    }

    struct Action: Decodable {
        let kind: String
        let generation: Int?
        let world: [String]?
        let denied: Bool?
        let foreground: Bool?
        let pass: Int?
        let ok: Bool?
        let signedOut: Bool?

        func seedAction() throws -> SeedAction {
            switch kind {
            case "activate": return .activate(generation: try need(generation))
            case "ready": return .ready(world: try need(world).map(FormalReconcilerTraceCatalog.value))
            case "change": return .change(world: try need(world).map(FormalReconcilerTraceCatalog.value))
            case "reset": return .reset(signedOut: signedOut ?? false)
            case "flipPermission": return .flipPermission(denied: try need(denied))
            case "start": return .start(foreground: try need(foreground))
            case "permissionReturns": return .permissionReturns(pass: try need(pass))
            case "trailingCheckReturns": return .trailingCheckReturns(pass: try need(pass))
            case "addReturns": return .addReturns(pass: try need(pass), ok: try need(ok))
            case "midnight": return .midnight
            case "relaunch": return .relaunch
            case "refresh": return .refresh
            case "enterForeground": return .enterForeground
            default: throw ReplayFailure(description: "unknown action \(kind)")
            }
        }

        private func need<T>(_ value: T?) throws -> T {
            guard let value else { throw ReplayFailure(description: "action \(kind) lacks a field") }
            return value
        }
    }
}
