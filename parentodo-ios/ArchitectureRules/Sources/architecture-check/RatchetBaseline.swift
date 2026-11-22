import Foundation

// =============================================================================
// RatchetBaseline — existing sites of a ratcheted rule, per file
// =============================================================================
//
// JSON shape (scripts/verify/arch-ratchet-baseline.json):
//   { "comment": "...",
//     "rules": { "<RULE_ID>": { "<path below Sources/>": { "count": 3, "reason": "..." } } } }
//
// A file may keep exactly `count` violations of a rule. More fails with every site
// listed; fewer fails until the count is lowered, so the baseline only shrinks.
// =============================================================================

struct RatchetBaseline: Decodable {
    struct Entry: Decodable {
        let count: Int
        let reason: String
    }

    let rules: [String: [String: Entry]]

    static func load(path: String) throws -> RatchetBaseline {
        try parse(Data(contentsOf: URL(fileURLWithPath: path)))
    }

    /// Decodes the baseline and refuses a key listed twice in one object.
    static func parse(_ data: Data) throws -> RatchetBaseline {
        let baseline = try JSONDecoder().decode(RatchetBaseline.self, from: data)
        if let duplicate = firstDuplicateKey(in: Array(data)) { throw duplicate }
        return baseline
    }

    /// Removes violations the baseline covers and adds one violation per broken entry.
    func apply(
        to violations: [Violation],
        relativePath: (String) -> String,
        ratchetable: Set<String>,
        baselinePath: String,
        fileExists: (String) -> Bool
    ) -> [Violation] {
        var kept: [Violation] = []
        var groups: [String: [String: [Violation]]] = [:]
        for violation in violations {
            if ratchetable.contains(violation.ruleID) {
                groups[violation.ruleID, default: [:]][relativePath(violation.file), default: []].append(violation)
            } else {
                kept.append(violation)
            }
        }

        var problems: [Violation] = []
        for ruleID in rules.keys.sorted() {
            guard ratchetable.contains(ruleID) else {
                problems.append(problem(
                    "ARCH_RATCHET_RULE_NOT_RATCHETED",
                    "'\(ruleID)' has no baseline: it must have zero violations.",
                    "Delete the \"\(ruleID)\" block from this file and fix its sites.",
                    baselinePath
                ))
                continue
            }
            let entries = rules[ruleID] ?? [:]
            for file in entries.keys.sorted() {
                guard let entry = entries[file] else { continue }
                let found = groups[ruleID]?[file] ?? []
                groups[ruleID]?[file] = nil
                problems += check(entry, ruleID: ruleID, file: file, found: found, exists: fileExists(file), baselinePath: baselinePath)
                if found.count > entry.count { kept += found }
            }
        }
        for ruleID in groups.keys.sorted() {
            for file in (groups[ruleID] ?? [:]).keys.sorted() { kept += groups[ruleID]?[file] ?? [] }
        }
        return kept + problems
    }

    private func check(
        _ entry: Entry, ruleID: String, file: String, found: [Violation], exists: Bool, baselinePath: String
    ) -> [Violation] {
        var problems: [Violation] = []
        let key = "rules.\(ruleID)[\"\(file)\"]"
        if entry.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problems.append(problem(
                "ARCH_RATCHET_NO_REASON",
                "\(key) has no reason.",
                "Write in \"reason\" why these sites stay, or fix them and delete the entry.",
                baselinePath
            ))
        }
        if found.count > entry.count {
            problems.append(problem(
                "ARCH_RATCHET_GREW",
                "\(file) has \(found.count) [ARCH:\(ruleID)] sites; the baseline allows \(entry.count).",
                "Fix the new site (each one is listed above with its own fix). Do not raise the count.",
                baselinePath
            ))
        } else if !exists {
            problems.append(problem(
                "ARCH_RATCHET_STALE",
                "\(file) is gone, but the baseline still lists \(entry.count) [ARCH:\(ruleID)] sites for it.",
                "If you renamed or moved the file, move this entry to the new path in \(baselinePath) in the same commit, "
                    + "with the same or a lower count, and stage the rename with git mv so git sees it. "
                    + "If you deleted the file, delete the entry \(key).",
                baselinePath
            ))
        } else if found.count < entry.count {
            let action = found.isEmpty
                ? "delete the entry \(key)"
                : "set \(key).count to \(found.count)"
            problems.append(problem(
                "ARCH_RATCHET_STALE",
                "\(file) now has \(found.count) [ARCH:\(ruleID)] sites but the baseline says \(entry.count).",
                "Make the baseline match the code: \(action) in \(baselinePath).",
                baselinePath
            ))
        }
        return problems
    }

    private func problem(_ ruleID: String, _ message: String, _ fix: String, _ path: String) -> Violation {
        Violation(file: path, line: 1, column: 1, ruleID: ruleID, message: message, fix: fix)
    }
}
