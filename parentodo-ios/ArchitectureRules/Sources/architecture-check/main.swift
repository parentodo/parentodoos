import Foundation

// =============================================================================
// architecture-check CLI entry point
//
// Usage (called automatically by Xcode build phase):
//   architecture-check <sources-directory> [--baseline <ratchet-baseline.json>]
//
// Without --baseline the checker reads scripts/verify/arch-ratchet-baseline.json
// of the repository that holds <sources-directory> (Parentodo/Sources).
//
// Exit codes:
//   0 — All rules passed
//   1 — One or more violations found (build fails)
// =============================================================================

let args = CommandLine.arguments

guard args.count >= 2 else {
    print("error: [Architecture] Usage: architecture-check <sources-directory> [--baseline <file>]")
    print("error: [Architecture] Example: architecture-check /path/to/Parentodo/Sources")
    exit(1)
}

let sourcesDir = URL(fileURLWithPath: args[1]).standardizedFileURL.path

guard FileManager.default.fileExists(atPath: sourcesDir) else {
    print("error: [Architecture] Sources directory not found: \(sourcesDir)")
    print("error: [Architecture] Fix: Run 'xcodegen generate' from parentodo-ios/")
    exit(1)
}

let baselinePath: String = {
    if let flag = args.firstIndex(of: "--baseline"), flag + 1 < args.count {
        return URL(fileURLWithPath: args[flag + 1]).standardizedFileURL.path
    }
    return URL(fileURLWithPath: sourcesDir)
        .appendingPathComponent("../../../scripts/verify/arch-ratchet-baseline.json")
        .standardizedFileURL.path
}()

let baseline: RatchetBaseline
do {
    baseline = try RatchetBaseline.load(path: baselinePath)
} catch let duplicate as RatchetBaseline.DuplicateKey {
    print("\(baselinePath):\(duplicate.line):1: error: [ARCH:ARCH_RATCHET_DUPLICATE_KEY] \(duplicate)")
    print("\(baselinePath):\(duplicate.line):1: note: [ARCH:ARCH_RATCHET_DUPLICATE_KEY] Fix → \(duplicate.fix)")
    exit(1)
} catch {
    print("\(baselinePath):1:1: error: [ARCH:ARCH_RATCHET_BASELINE_UNREADABLE] Cannot read the ratchet baseline: \(error)")
    print("\(baselinePath):1:1: note: [ARCH:ARCH_RATCHET_BASELINE_UNREADABLE] Fix → Restore scripts/verify/arch-ratchet-baseline.json from git (git checkout -- scripts/verify/arch-ratchet-baseline.json) and fix its JSON.")
    exit(1)
}

// Run all checks
let checker = ArchitectureChecker(sourcesDir: sourcesDir)
let violations = baseline.apply(
    to: checker.run(),
    relativePath: checker.relativePath(of:),
    ratchetable: LayerConfig.ratchetedRuleIDs,
    baselinePath: baselinePath,
    fileExists: { FileManager.default.fileExists(atPath: "\(sourcesDir)/\($0)") }
)

// Output results in Xcode-compatible format.
// Each error line is clickable in the Xcode Issue Navigator and jumps to the exact source location.
for violation in violations {
    print(violation.xcodeError)
    print(violation.xcodeNote)
}

print("")
if violations.isEmpty {
    print("note: [Architecture] ✅ All architecture rules passed (0 violations).")
    exit(0)
} else {
    print("error: [Architecture] ❌ \(violations.count) violation(s). Fix all [ARCH:*] errors above before building.")
    print("error: [Architecture] Dependency flow: Views → ViewModels → Store → Repositories → Firebase")
    print("error: [Architecture] Rules: parentodo-ios/ArchitectureRules/Sources/architecture-check/LayerRule.swift; per-layer tables: LayerConfig*.swift; ratchet: scripts/verify/arch-ratchet-baseline.json")
    exit(1)
}
