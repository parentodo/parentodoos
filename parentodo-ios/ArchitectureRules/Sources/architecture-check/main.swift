import Foundation

// =============================================================================
// architecture-check CLI entry point
//
// Usage (called automatically by Xcode build phase):
//   architecture-check <sources-directory>
//
// Exit codes:
//   0 — All rules passed
//   1 — One or more violations found (build fails)
// =============================================================================

let args = CommandLine.arguments

guard args.count >= 2 else {
    print("error: [Architecture] Usage: architecture-check <sources-directory>")
    print("error: [Architecture] Example: architecture-check /path/to/Parentodo/Sources")
    exit(1)
}

let sourcesDir = args[1]

guard FileManager.default.fileExists(atPath: sourcesDir) else {
    print("error: [Architecture] Sources directory not found: \(sourcesDir)")
    print("error: [Architecture] Fix: Run 'xcodegen generate' from parentodo-ios/")
    exit(1)
}

// Run all checks
let checker = ArchitectureChecker(sourcesDir: sourcesDir)
let violations = checker.run()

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
    print("error: [Architecture] Dependency flow: Views → ViewModels → Repositories → Firebase")
    print("error: [Architecture] Rules: parentodo-ios/ArchitectureRules/Sources/architecture-check/LayerRule.swift; per-layer tables: LayerConfig*.swift")
    exit(1)
}
