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
        let concreteFunctionDeclarations: [ConcreteFunctionDeclaration]
        let sourceReadFailure: Violation?
    }

    private struct FirestoreTransactionFactoryContract {
        let factoryName: String
        let ownerTypeName: String
        let callsiteFunctionName: String
        let ruleID: String
        let message: String
        let fix: String
    }

    func run() -> [Violation] {
        var all: [Violation] = []
        var sourceReadFailures: [String: Violation] = [:]
        var transactionSourceFiles = Set<String>()
        var transactionDeclarationsByFile: [String: [ConcreteFunctionDeclaration]] = [:]
        var hasUnreadableTransactionSource = false

        for layer in LayerConfig.all {
            let layerDir = "\(sourcesDir)/\(layer.subdirectory)"

            guard FileManager.default.fileExists(atPath: layerDir) else {
                // Layer directory doesn't exist yet — skip silently.
                // Rules will be enforced as soon as the directory is created.
                continue
            }

            let hasTransactionFactoryContract = layer.rules.contains {
                if case .requireFirestoreTransactionFactoryContract(_, _, _, _, _, _, _) = $0 {
                    return true
                }
                return false
            }

            for filePath in findSwiftFiles(in: layerDir) {
                let result = checkFile(filePath, layer: layer)
                all += result.violations

                if let sourceReadFailure = result.sourceReadFailure {
                    let standardizedFilePath = URL(fileURLWithPath: filePath).standardizedFileURL.path
                    sourceReadFailures[standardizedFilePath] = sourceReadFailure
                }

                if hasTransactionFactoryContract {
                    transactionSourceFiles.insert(filePath)
                    transactionDeclarationsByFile[filePath] = result.concreteFunctionDeclarations
                    hasUnreadableTransactionSource = hasUnreadableTransactionSource || result.sourceReadFailure != nil
                }
            }
        }

        all += sourceReadFailures.keys.sorted().compactMap { sourceReadFailures[$0] }

        guard !hasUnreadableTransactionSource else {
            return all
        }

        let configuredContracts = configuredFirestoreTransactionFactoryContracts()
        let repositorySourceFiles = transactionSourceFiles.sorted()
        let transactionDeclarations = repositorySourceFiles.flatMap {
            transactionDeclarationsByFile[$0] ?? []
        }
        let fallbackFile = repositorySourceFiles.first
            ?? findSwiftFiles(in: sourcesDir).first
            ?? sourcesDir

        all += requiredFirestoreTransactionContractViolations(
            contracts: configuredContracts,
            declarations: transactionDeclarations,
            fallbackFile: fallbackFile
        )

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
                concreteFunctionDeclarations: [],
                sourceReadFailure: sourceReadFailure(filePath: filePath, error: error)
            )
        }

        // SwiftParser.Parser.parse() is the entry point for SwiftSyntax 600.
        // It produces a SourceFileSyntax (the root of the AST).
        let tree = Parser.parse(source: source)
        let converter = SourceLocationConverter(fileName: filePath, tree: tree)
        let visitor = ArchitectureVisitor(
            filePath: filePath,
            rules: layer.rules,
            converter: converter
        )
        visitor.walk(tree)
        violations += visitor.violations

        return FileCheckResult(
            violations: violations,
            concreteFunctionDeclarations: visitor.concreteFunctionDeclarations,
            sourceReadFailure: nil
        )
    }

    // =========================================================================
    // MARK: - Firestore transaction factory presence
    // =========================================================================

    private func configuredFirestoreTransactionFactoryContracts() -> [FirestoreTransactionFactoryContract] {
        LayerConfig.all.flatMap { layer in
            layer.rules.compactMap { rule in
                guard case let .requireFirestoreTransactionFactoryContract(
                    factoryName,
                    ownerTypeName,
                    callsiteFunctionName,
                    _,
                    ruleID,
                    message,
                    fix
                ) = rule else {
                    return nil
                }

                return FirestoreTransactionFactoryContract(
                    factoryName: factoryName,
                    ownerTypeName: ownerTypeName,
                    callsiteFunctionName: callsiteFunctionName,
                    ruleID: ruleID,
                    message: message,
                    fix: fix
                )
            }
        }
    }

    private func requiredFirestoreTransactionContractViolations(
        contracts: [FirestoreTransactionFactoryContract],
        declarations: [ConcreteFunctionDeclaration],
        fallbackFile: String
    ) -> [Violation] {
        let sortedDeclarations = declarations.sorted {
            if $0.file != $1.file {
                return $0.file < $1.file
            }
            if $0.line != $1.line {
                return $0.line < $1.line
            }
            return $0.column < $1.column
        }

        return contracts.flatMap { contract in
            let factories = sortedDeclarations.filter {
                $0.name == contract.factoryName && $0.belongs(to: contract.ownerTypeName)
            }
            let callsites = sortedDeclarations.filter {
                $0.name == contract.callsiteFunctionName && $0.belongs(to: contract.ownerTypeName)
            }
            var violations: [Violation] = []

            switch factories.count {
            case 0:
                violations.append(transactionContractViolation(
                    contract,
                    file: fallbackFile,
                    line: 1,
                    column: 1,
                    detail: "Required concrete transaction factory '\(contract.factoryName)' is missing for owner '\(contract.ownerTypeName)'."
                ))
            case 1:
                break
            default:
                let duplicate = factories[1]
                violations.append(transactionContractViolation(
                    contract,
                    file: duplicate.file,
                    line: duplicate.line,
                    column: duplicate.column,
                    detail: "Required transaction factory '\(contract.factoryName)' must be declared exactly once for owner '\(contract.ownerTypeName)'; found \(factories.count) concrete declarations."
                ))
            }

            switch callsites.count {
            case 0:
                violations.append(transactionContractViolation(
                    contract,
                    file: fallbackFile,
                    line: 1,
                    column: 1,
                    detail: "Required concrete transaction callsite '\(contract.callsiteFunctionName)' is missing for owner '\(contract.ownerTypeName)'; bodyless protocol requirements do not satisfy this contract."
                ))
            case 1:
                break
            default:
                let duplicate = callsites[1]
                violations.append(transactionContractViolation(
                    contract,
                    file: duplicate.file,
                    line: duplicate.line,
                    column: duplicate.column,
                    detail: "Required transaction callsite '\(contract.callsiteFunctionName)' must be declared exactly once for owner '\(contract.ownerTypeName)'; found \(callsites.count) concrete declarations."
                ))
            }

            return violations
        }
    }

    private func transactionContractViolation(
        _ contract: FirestoreTransactionFactoryContract,
        file: String,
        line: Int,
        column: Int,
        detail: String
    ) -> Violation {
        Violation(
            file: file,
            line: line,
            column: column,
            ruleID: contract.ruleID,
            message: "\(detail) \(contract.message)",
            fix: contract.fix
        )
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
