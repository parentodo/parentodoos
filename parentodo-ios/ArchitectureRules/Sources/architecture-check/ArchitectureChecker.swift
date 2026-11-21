import Foundation
import SwiftSyntax
import SwiftParser

// =============================================================================
// ArchitectureChecker
// =============================================================================
//
// Orchestrates the architecture analysis:
//   1. Iterates over all defined layers (from LayerConfig.all)
//   2. Finds Swift files in each layer's directory
//   3. Checks filename conventions (no AST needed)
//   4. Parses each file with SwiftParser into a SourceFileSyntax (AST)
//   5. Creates a SourceLocationConverter for accurate line/column numbers
//   6. Runs ArchitectureVisitor to collect violations
//   7. Returns all violations
// =============================================================================

struct ArchitectureChecker {
    let sourcesDir: String

    private struct FileCheckResult {
        let violations: [Violation]
        let sourceReadFailure: Violation?
    }

    func run() -> [Violation] {
        var all: [Violation] = []
        var sourceReadFailures: [String: Violation] = [:]

        for layer in LayerConfig.all {
            let layerDir = layer.subdirectory.isEmpty ? sourcesDir : "\(sourcesDir)/\(layer.subdirectory)"

            guard FileManager.default.fileExists(atPath: layerDir) else {
                // Layer directory doesn't exist yet — skip silently.
                // Rules will be enforced as soon as the directory is created.
                continue
            }

            for filePath in findSwiftFiles(in: layerDir) {
                let result = checkFile(filePath, layer: layer)
                all += result.violations

                if let sourceReadFailure = result.sourceReadFailure {
                    let standardizedFilePath = URL(fileURLWithPath: filePath).standardizedFileURL.path
                    sourceReadFailures[standardizedFilePath] = sourceReadFailure
                }
            }
        }

        all += sourceReadFailures.keys.sorted().compactMap { sourceReadFailures[$0] }

        return all
    }

    // =========================================================================
    // MARK: - Per-file analysis
    // =========================================================================

    private func checkFile(_ filePath: String, layer: LayerConfig) -> FileCheckResult {
        var violations: [Violation] = []

        // --- Filename convention check (no AST needed) ---
        let filename = URL(fileURLWithPath: filePath).lastPathComponent
        for rule in layer.rules {
            guard case let .requireFileSuffix(suffix, ruleID, message, fix) = rule else { continue }
            // Allow both "FooViewModel.swift" and "FooViewModel+Extension.swift" patterns.
            // For extension files (containing '+'), check if the base name before '+' ends with the suffix.
            let stem = filename.replacingOccurrences(of: ".swift", with: "")
            let baseName = stem.split(separator: "+").first.map(String.init) ?? stem
            if !baseName.hasSuffix(suffix) {
                violations.append(Violation(
                    file: filePath,
                    line: 1,
                    column: 1,
                    ruleID: ruleID,
                    message: "'\(filename)' in \(layer.subdirectory)/: \(message)",
                    fix: "Rename to '\(stem)\(suffix).swift'. \(fix)"
                ))
            }
        }

        // --- AST-based checks ---
        let source: String
        do {
            source = try String(contentsOfFile: filePath, encoding: .utf8)
        } catch {
            return FileCheckResult(
                violations: violations,
                sourceReadFailure: sourceReadFailure(filePath: filePath, error: error)
            )
        }

        // SwiftParser.Parser.parse() is the entry point for SwiftSyntax 600.
        // It produces a SourceFileSyntax (the root of the AST).
        let tree = Parser.parse(source: source)
        let converter = SourceLocationConverter(fileName: filePath, tree: tree)
        let visitor = ArchitectureVisitor(
            filePath: filePath,
            relativePath: relativePath(of: filePath),
            rules: layer.rules,
            converter: converter
        )
        visitor.walk(tree)
        violations += visitor.violations

        return FileCheckResult(
            violations: violations,
            sourceReadFailure: nil
        )
    }

    func relativePath(of filePath: String) -> String {
        let prefix = sourcesDir.hasSuffix("/") ? sourcesDir : sourcesDir + "/"
        return filePath.hasPrefix(prefix) ? String(filePath.dropFirst(prefix.count)) : filePath
    }

    private func sourceReadFailure(filePath: String, error: Error) -> Violation {
        let nsError = error as NSError
        return Violation(
            file: URL(fileURLWithPath: filePath).standardizedFileURL.path,
            line: 1,
            column: 1,
            ruleID: "SOURCE_READ_FAILURE",
            message: "Unable to read Swift source file: \(nsError.localizedDescription) [\(nsError.domain) \(nsError.code)].",
            fix: "Restore the source file so the architecture checker can read and analyze it."
        )
    }

    // =========================================================================
    // MARK: - File discovery
    // =========================================================================

    private func findSwiftFiles(in directory: String) -> [String] {
        var files: [String] = []
        guard let enumerator = FileManager.default.enumerator(atPath: directory) else {
            return []
        }
        while let item = enumerator.nextObject() as? String {
            if item.hasSuffix(".swift") {
                files.append("\(directory)/\(item)")
            }
        }
        return files.sorted()
    }
}
