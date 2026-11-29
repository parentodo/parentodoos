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
        let uiTypes = collectUITypes()

        for layer in LayerConfig.all {
            let layerDir = layer.subdirectory.isEmpty ? sourcesDir : "\(sourcesDir)/\(layer.subdirectory)"

            guard FileManager.default.fileExists(atPath: layerDir) else {
                // Layer directory doesn't exist yet — skip silently.
                // Rules will be enforced as soon as the directory is created.
                continue
            }

            for filePath in findSwiftFiles(in: layerDir) {
                let result = checkFile(filePath, layer: layer, uiTypes: uiTypes)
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

    /// The UI types of the whole tree, computed before any file is checked. A file is on a UI path unless the
    /// `forbidUITypeOutsideUI` rule lists it as an engine path.
    private func collectUITypes() -> UIBoundaryRules.UITypeSets {
        let rule = LayerConfig.all.flatMap(\.rules).lazy.compactMap { rule -> UITypeRule? in
            guard case let .forbidUITypeOutsideUI(enginePaths, suffixes, appFolder, appUIFiles, conformances, _, _) = rule else { return nil }
            return UITypeRule(
                enginePaths: enginePaths, suffixes: suffixes, appFolder: appFolder, appUIFiles: appUIFiles, conformances: conformances
            )
        }.first
        guard let rule else { return UIBoundaryRules.UITypeSets() }

        var declarations: [UIBoundaryRules.TypeDeclaration] = []
        for filePath in findSwiftFiles(in: sourcesDir) {
            guard let source = try? String(contentsOfFile: filePath, encoding: .utf8) else { continue }
            let inUIPath = UIBoundaryRules.isUIPath(
                relativePath(of: filePath), enginePaths: rule.enginePaths, appFolder: rule.appFolder, appUIFiles: rule.appUIFiles
            )
            declarations += UIBoundaryRules.typeDeclarations(in: Parser.parse(source: source), inUIPath: inUIPath)
        }
        return UIBoundaryRules.uiTypes(of: declarations, suffixes: rule.suffixes, conformances: rule.conformances)
    }

    private struct UITypeRule {
        let enginePaths: [String]
        let suffixes: [String]
        let appFolder: String
        let appUIFiles: [String]
        let conformances: [String]
    }

    private func checkFile(_ filePath: String, layer: LayerConfig, uiTypes: UIBoundaryRules.UITypeSets) -> FileCheckResult {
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
            converter: converter,
            uiTypes: uiTypes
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
