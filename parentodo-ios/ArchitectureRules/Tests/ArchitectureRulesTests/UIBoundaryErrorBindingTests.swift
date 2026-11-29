import XCTest
@testable import architecture_check

// An error is recognized by what binds it, not only by its name: a catch clause, a failure pattern, a parameter or a
// variable annotated with an error type. The same holds for a helper that reads localizedDescription from one.
final class UIBoundaryErrorBindingTests: XCTestCase {
    private let rule = "UI_NO_RAW_ERROR_FORMS"
    private let launderRule = "NO_ERROR_TEXT_LAUNDERING"

    private func red(_ source: String, expected: Int = 1, line: UInt = #line) throws {
        try expectCount(expected, rule, at: "ViewModels/ZZModel.swift", source, line: line)
        try expectCount(0, rule, at: "Store/ZZModel.swift", source, line: line)
    }

    private func green(_ source: String, line: UInt = #line) throws {
        try expectCount(0, rule, at: "ViewModels/ZZModel.swift", source, line: line)
    }

    // MARK: Catch clauses

    func testCatchLetBindingIsAnError() throws {
        try red(#"final class M { func run() { do { try go() } catch let e { message = "\(e)"; message = String(describing: e) } } }"#, expected: 2)
    }

    func testCatchAsPatternBindsAnError() throws {
        try red(#"final class M { func run() { do { try go() } catch let failure as CancellationError { message = "\(failure)" } } }"#)
        try red(#"final class M { func run() { do { try go() } catch let failure as CancellationError { message = String(reflecting: failure) } } }"#)
    }

    func testCatchBindingOfAPayloadIsNotAnError() throws {
        try green(#"final class M { func run() { do { try go() } catch Failure.bad(let payload) { message = "\(payload)" } } }"#)
    }

    func testImplicitErrorOfACatchClauseIsStillAnError() throws {
        try red(#"final class M { func run() { do { try go() } catch is CancellationError { message = "\(error)" } } }"#)
    }

    // MARK: Failure patterns

    func testFailurePatternsBindAnError() throws {
        try red(#"final class M { func run(r: Result<Int, any Error>) { if case .failure(let failure) = r { message = "\(failure)" } } }"#)
        try red(#"final class M { func run(r: Result<Int, any Error>) { if case let .failure(failure) = r { message = "\(failure)" } } }"#)
        try red(#"final class M { func run(r: Result<Int, any Error>) { switch r { case .success: break; case .failure(let failure): message = String(describing: failure) } } }"#)
        try red(#"final class M { func run(r: Result<Int, any Error>) { guard case .failure(let failure) = r else { return }; message = "\(failure)" } }"#)
    }

    func testSuccessPatternDoesNotBindAnError() throws {
        try green(#"final class M { func run(r: Result<Int, any Error>) { if case .success(let value) = r { message = "\(value)" } } }"#)
    }

    // MARK: Annotated parameters and variables

    func testParametersAnnotatedWithAnErrorTypeAreErrors() throws {
        for type in ["Error", "any Error", "some Error", "NSError", "LocalizedError", "Error?", "(any Error)?", "NSError?", "Swift.Error"] {
            try red(#"final class M { func show(_ problem: \#(type)) { message = "\(problem)" } }"#)
        }
    }

    func testVariablesAnnotatedWithAnErrorTypeAreErrors() throws {
        try red(#"final class M { func run() { let caught: Error = make(); message = "\(caught)" } }"#)
        try red(#"final class M { func run() { var caught: (any Error)? = nil; caught = make(); message = String(describing: caught) } }"#)
    }

    func testClosureParametersAnnotatedWithAnErrorTypeAreErrors() throws {
        try red(#"final class M { func run() { handle { (reason: Error) in message = "\(reason)" } } }"#)
    }

    func testParameterOfAnotherTypeIsNotAnError() throws {
        try green(#"final class M { func show(_ problem: Int) { message = "\(problem)" } }"#)
    }

    func testBindingDoesNotLeakIntoAnotherFunction() throws {
        try red(#"final class M { func a(_ problem: Error) { message = "\(problem)" }; func b(_ problem: Int) { message = "\(problem)" } }"#)
    }

    // MARK: Laundering through a helper

    func testExtensionOfNSErrorOrCustomNSErrorReadingLocalizedDescriptionIsRed() throws {
        for type in ["NSError", "CustomNSError", "Foundation.NSError"] {
            for path in ["Models/ZZLaunder.swift", "Store/ZZLaunder.swift", "Views/ZZLaunder.swift", "App/ZZLaunder.swift"] {
                try expectCount(1, rule, at: path, "extension \(type) { var shown: String { localizedDescription } }")
            }
            try expectCount(0, rule, at: "Repositories/ZZLaunder.swift", "extension \(type) { var shown: String { localizedDescription } }")
            try expectCount(0, rule, at: "App/CrashLogger.swift", "extension \(type) { var shown: String { localizedDescription } }")
        }
    }

    func testFunctionReadingLocalizedDescriptionOfAnErrorParameterIsRedOnEnginePaths() throws {
        let source = "func shownText(for failure: any Error) -> String { failure.localizedDescription }"
        for path in ["Models/ZZLaunder.swift", "Store/ZZLaunder.swift", "App/AppState.swift"] {
            try expectCount(1, launderRule, at: path, source)
        }
        for path in ["Repositories/ZZLaunder.swift", "App/CrashLogger.swift"] {
            try expectCount(0, launderRule, at: path, source)
        }
    }

    func testLaunderingFormsOfTheParameterRead() throws {
        for read in ["(failure as NSError).localizedDescription", "failure?.localizedDescription ?? \"\"", "failure!.localizedDescription"] {
            try expectCount(1, launderRule, at: "Store/ZZLaunder.swift", "func shownText(for failure: Error?) -> String { \(read) }")
        }
        try expectCount(1, launderRule, at: "Store/ZZLaunder.swift", "struct S { func shown(_ failure: NSError) -> String { failure.localizedDescription } }")
    }

    func testLocalizedDescriptionOfAnotherValueInAStoreFunctionIsGreen() throws {
        try expectCount(0, launderRule, at: "Store/ZZLaunder.swift", "func f(_ failure: Int, other: String) -> String { other.localizedDescription }")
        try expectCount(0, launderRule, at: "Store/ZZLaunder.swift", "func f(_ failure: Error) -> Int { 1 }")
    }
}
