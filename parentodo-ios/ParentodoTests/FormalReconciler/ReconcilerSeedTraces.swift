import Foundation
@testable import Parentodo

// Seed traces for FormalReconcilerSeedReplayTests, generated from TLC counterexamples of
// .agents/skills/formal-scheduler/RescheduleCoordinator.tla at 1a0a4f53 (TLC 2.19, -workers 1).
// Each step is one external model step plus the internal steps that follow it in the trace; its
// expectation is the model state after them. Step 6's trace export replaces this hand-run conversion.
// - f1, h1: check.sh's CodeTodayRace and CodeTodayActivation counterexamples, as TLC printed them.
// - f2DropLast, f2DropFirst: CodeTodayDrop's own counterexample leaves the denied pass's Drop enabled
//   across two external steps (PRIO = FALSE), an order a settle-before-release driver cannot produce.
//   These two come from the CodeTodayDrop bounds with PRIO = TRUE. f2DropLast is the counterexample of
//   QuiescentExactMatch. f2DropFirst shares its first 12 steps and takes the other internal order of
//   the AddReturn edge; it was found with a scratch constraint that pins the prefix to f2DropLast's states.
// swiftlint:disable line_length
enum ReconcilerSeedTraces {
    /// F1 (CodeTodayRace, the -workers 1 counterexample of check.sh): pass 1 plans from the Todos it captured before Todo t1 closed.
    static let f1 = SeedTrace(name: "f1", world: [.brief, .off], steps: [
            // ActivateSession
            .init(.activate(generation: 2), expect: .init(
                live: [], claims: [],
                gates: [], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [:]),
            // SessionReady
            .init(.ready(world: [.brief, .off]), expect: .init(
                live: [], claims: [],
                gates: [], debounceArmed: true,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [:]),
            // Start
            .init(.start(foreground: false), expect: .init(
                live: [], claims: [],
                gates: ["permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [1: "permission"]),
            // Change
            .init(.change(world: [.off, .off]), expect: .init(
                live: [], claims: [],
                gates: ["permission"], debounceArmed: true,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [1: "permission"]),
            // Start
            .init(.start(foreground: false), expect: .init(
                live: [], claims: [],
                gates: ["permission", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [1: "permission", 2: "permission"]),
            // PermReturn + ReconcileStart
            .init(.permissionReturns(pass: 2), expect: .init(
                live: [], claims: [],
                gates: ["permission", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 1),
                passGates: [1: "permission", 2: "permission"]),
            // PermReturn + ReconcileStart
            .init(.permissionReturns(pass: 1), expect: .init(
                live: [], claims: [],
                gates: ["add B", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 2),
                passGates: [1: "add B", 2: "permission"]),
            // AddReturn
            .init(.addReturns(pass: 1, ok: true), expect: .init(
                live: [.init(id: "B", body: ["t1"], day: 0, session: 2)], claims: ["B"],
                gates: ["permission", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 2),
                passGates: [1: "permission", 2: "permission"]),
            // PostPerm
            .init(.trailingCheckReturns(pass: 1), expect: .init(
                live: [.init(id: "B", body: ["t1"], day: 0, session: 2)], claims: ["B"],
                gates: ["permission"], debounceArmed: false,
                completedPasses: 1, deniedSeen: false, links: 2),
                passGates: [2: "permission"]),
            // PostPerm
            .init(.trailingCheckReturns(pass: 2), expect: .init(
                live: [.init(id: "B", body: ["t1"], day: 0, session: 2)], claims: ["B"],
                gates: [], debounceArmed: false,
                completedPasses: 2, deniedSeen: false, links: 2),
                passGates: [:])
    ])

    /// H1 (CodeTodayActivation): a foreground pass started while the session loads reconciles its empty snapshot last.
    static let h1 = SeedTrace(name: "h1", world: [.brief, .brief], steps: [
            // ActivateSession
            .init(.activate(generation: 2), expect: .init(
                live: [], claims: [],
                gates: [], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [:]),
            // Start
            .init(.start(foreground: true), expect: .init(
                live: [], claims: [],
                gates: ["permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [1: "permission"]),
            // SessionReady
            .init(.ready(world: [.brief, .brief]), expect: .init(
                live: [], claims: [],
                gates: ["permission"], debounceArmed: true,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [1: "permission"]),
            // Start
            .init(.start(foreground: false), expect: .init(
                live: [], claims: [],
                gates: ["permission", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [1: "permission", 2: "permission"]),
            // PermReturn + ReconcileStart
            .init(.permissionReturns(pass: 2), expect: .init(
                live: [], claims: [],
                gates: ["add B", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 1),
                passGates: [1: "permission", 2: "add B"]),
            // PermReturn
            .init(.permissionReturns(pass: 1), expect: .init(
                live: [], claims: [],
                gates: ["add B"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 2),
                passGates: [2: "add B"]),
            // AddReturn + ReconcileStart
            .init(.addReturns(pass: 2, ok: true), expect: .init(
                live: [], claims: [],
                gates: ["permission", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 2),
                passGates: [1: "permission", 2: "permission"]),
            // PostPerm
            .init(.trailingCheckReturns(pass: 1), expect: .init(
                live: [], claims: [],
                gates: ["permission"], debounceArmed: false,
                completedPasses: 1, deniedSeen: false, links: 2),
                passGates: [2: "permission"]),
            // PostPerm
            .init(.trailingCheckReturns(pass: 2), expect: .init(
                live: [], claims: [],
                gates: [], debounceArmed: false,
                completedPasses: 2, deniedSeen: false, links: 2),
                passGates: [:])
    ])

    /// F2, the drop runs after pass 3 planned (CodeTodayDrop bounds, PRIO = TRUE, -workers 1; the counterexample).
    static let f2DropLast = SeedTrace(name: "f2DropLast", world: [.brief, .brief], steps: [
            // ActivateSession
            .init(.activate(generation: 2), expect: .init(
                live: [], claims: [],
                gates: [], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [:]),
            // SessionReady
            .init(.ready(world: [.brief, .brief]), expect: .init(
                live: [], claims: [],
                gates: [], debounceArmed: true,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [:]),
            // Start
            .init(.start(foreground: false), expect: .init(
                live: [], claims: [],
                gates: ["permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [1: "permission"]),
            // Start
            .init(.start(foreground: true), expect: .init(
                live: [], claims: [],
                gates: ["permission", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [1: "permission", 2: "permission"]),
            // PermReturn + ReconcileStart
            .init(.permissionReturns(pass: 1), expect: .init(
                live: [], claims: [],
                gates: ["add B", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 1),
                passGates: [1: "add B", 2: "permission"]),
            // FlipPerm
            .init(.flipPermission(denied: true), expect: .init(
                live: [], claims: [],
                gates: ["add B", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 1),
                passGates: [1: "add B", 2: "permission"]),
            // PermReturn
            .init(.permissionReturns(pass: 2), expect: .init(
                live: [], claims: [],
                gates: ["add B"], debounceArmed: false,
                completedPasses: 0, deniedSeen: true, links: 1),
                passGates: [1: "add B"]),
            // FlipPerm
            .init(.flipPermission(denied: false), expect: .init(
                live: [], claims: [],
                gates: ["add B"], debounceArmed: false,
                completedPasses: 0, deniedSeen: true, links: 1),
                passGates: [1: "add B"]),
            // Start
            .init(.start(foreground: true), expect: .init(
                live: [], claims: [],
                gates: ["add B", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: true, links: 1),
                passGates: [1: "add B", 3: "permission"]),
            // PermReturn
            .init(.permissionReturns(pass: 3), expect: .init(
                live: [], claims: [],
                gates: ["add B"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 2),
                passGates: [1: "add B"]),
            // AddReturn + ReconcileStart + Drop
            .init(.addReturns(pass: 1, ok: true), expect: .init(
                live: [], claims: [],
                gates: ["permission", "permission"], debounceArmed: false,
                completedPasses: 1, deniedSeen: false, links: 2),
                passGates: [1: "permission", 3: "permission"]),
            // PostPerm
            .init(.trailingCheckReturns(pass: 1), expect: .init(
                live: [], claims: [],
                gates: ["permission"], debounceArmed: false,
                completedPasses: 2, deniedSeen: false, links: 2),
                passGates: [3: "permission"]),
            // PostPerm
            .init(.trailingCheckReturns(pass: 3), expect: .init(
                live: [], claims: [],
                gates: [], debounceArmed: false,
                completedPasses: 3, deniedSeen: false, links: 2),
                passGates: [:])
    ])

    /// F2, the same steps with the other internal order of the AddReturn edge (the drop runs first; pass 3 re-adds).
    static let f2DropFirst = SeedTrace(name: "f2DropFirst", world: [.brief, .brief], steps: [
            // ActivateSession
            .init(.activate(generation: 2), expect: .init(
                live: [], claims: [],
                gates: [], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [:]),
            // SessionReady
            .init(.ready(world: [.brief, .brief]), expect: .init(
                live: [], claims: [],
                gates: [], debounceArmed: true,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [:]),
            // Start
            .init(.start(foreground: false), expect: .init(
                live: [], claims: [],
                gates: ["permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [1: "permission"]),
            // Start
            .init(.start(foreground: true), expect: .init(
                live: [], claims: [],
                gates: ["permission", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 0),
                passGates: [1: "permission", 2: "permission"]),
            // PermReturn + ReconcileStart
            .init(.permissionReturns(pass: 1), expect: .init(
                live: [], claims: [],
                gates: ["add B", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 1),
                passGates: [1: "add B", 2: "permission"]),
            // FlipPerm
            .init(.flipPermission(denied: true), expect: .init(
                live: [], claims: [],
                gates: ["add B", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 1),
                passGates: [1: "add B", 2: "permission"]),
            // PermReturn
            .init(.permissionReturns(pass: 2), expect: .init(
                live: [], claims: [],
                gates: ["add B"], debounceArmed: false,
                completedPasses: 0, deniedSeen: true, links: 1),
                passGates: [1: "add B"]),
            // FlipPerm
            .init(.flipPermission(denied: false), expect: .init(
                live: [], claims: [],
                gates: ["add B"], debounceArmed: false,
                completedPasses: 0, deniedSeen: true, links: 1),
                passGates: [1: "add B"]),
            // Start
            .init(.start(foreground: true), expect: .init(
                live: [], claims: [],
                gates: ["add B", "permission"], debounceArmed: false,
                completedPasses: 0, deniedSeen: true, links: 1),
                passGates: [1: "add B", 3: "permission"]),
            // PermReturn
            .init(.permissionReturns(pass: 3), expect: .init(
                live: [], claims: [],
                gates: ["add B"], debounceArmed: false,
                completedPasses: 0, deniedSeen: false, links: 2),
                passGates: [1: "add B"]),
            // AddReturn + Drop + ReconcileStart
            .init(.addReturns(pass: 1, ok: true), expect: .init(
                live: [], claims: [],
                gates: ["add B", "permission"], debounceArmed: false,
                completedPasses: 1, deniedSeen: false, links: 2),
                passGates: [1: "permission", 3: "add B"]),
            // PostPerm
            .init(.trailingCheckReturns(pass: 1), expect: .init(
                live: [], claims: [],
                gates: ["add B"], debounceArmed: false,
                completedPasses: 2, deniedSeen: false, links: 2),
                passGates: [3: "add B"]),
            // AddReturn
            .init(.addReturns(pass: 3, ok: true), expect: .init(
                live: [.init(id: "B", body: ["t1", "t2"], day: 0, session: 2)], claims: ["B"],
                gates: ["permission"], debounceArmed: false,
                completedPasses: 2, deniedSeen: false, links: 2),
                passGates: [3: "permission"]),
            // PostPerm
            .init(.trailingCheckReturns(pass: 3), expect: .init(
                live: [.init(id: "B", body: ["t1", "t2"], day: 0, session: 2)], claims: ["B"],
                gates: [], debounceArmed: false,
                completedPasses: 3, deniedSeen: false, links: 2),
                passGates: [:])
    ])
}
// swiftlint:enable line_length
