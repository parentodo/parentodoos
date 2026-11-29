import XCTest
@testable import architecture_check

// The probes the S3b-2a review listed as follow-ups F1 to F5, each written as a fixture that must be red, with green controls.
// F1 and F2 name rules that already exist; F3 to F5 and the Service ban need new ids.
final class UIBoundaryReviewFollowUpTests: XCTestCase {
    // MARK: F1 and F2: a repository, or a Service built in the UI, is the UI reaching data

    func testF1_ViewCallsFamilyRepositoryLookup() throws {
        try expectRedHere("UI_NO_REPOSITORY", at: "Views/InviteView.swift", #"""
        struct InviteView: View {
            let familyRepository: FamilyRepositoryProtocol
            func look() async { _ = try? await familyRepository.lookupInviteByShortCode("ABC123") }
            var body: some View { Text("x") }
        }
        """#)
    }

    func testF1_ViewModelCallsDepartParent() throws {
        try expectRedHere("UI_NO_REPOSITORY", at: "ViewModels/SettingViewModel.swift", #"""
        final class SettingViewModel {
            let familyRepository: FamilyRepositoryProtocol
            func leave() async throws { try await familyRepository.departParent(familyId: "f", memberId: "m", userId: "u") }
        }
        """#)
    }

    func testF2_RepositoryBuiltWithArgumentsInAView() throws {
        try expectRedHere("UI_NO_REPOSITORY", at: "Views/InviteView.swift", #"""
        struct InviteView: View {
            func make() { _ = FamilyRepository(db: database) }
            var body: some View { Text("x") }
        }
        """#)
    }

    func testF2_ServiceBuiltInAViewIsRed() throws {
        try expectRedHere("UI_NO_SERVICE_CONSTRUCTION", at: "Views/InviteView.swift", #"""
        struct InviteView: View {
            func make() { _ = FamilyOnboardingService(repository: repository) }
            var body: some View { Text("x") }
        }
        """#)
    }

    func testF2_ServiceBuiltInAViewModelAppRootViewAndItsInitFormAreRed() throws {
        try expectRedHere("UI_NO_SERVICE_CONSTRUCTION", at: "ViewModels/InviteViewModel.swift", "final class V { func f() { _ = FamilyOnboardingService(repository: r) } }")
        try expectRedHere("UI_NO_SERVICE_CONSTRUCTION", at: "App/RootView.swift", "struct S { func f() { _ = FamilyOnboardingService(repository: r) } }")
        try expectRedHere("UI_NO_SERVICE_CONSTRUCTION", at: "Views/X.swift", "struct S { func f() { _ = FamilyOnboardingService.init(repository: r) } }")
        try expectRedHere("UI_NO_SERVICE_CONSTRUCTION", at: "Views/X.swift", "struct S { let service = TodoStatusTransitionService() }")
        try expectRedHere("UI_NO_SERVICE_CONSTRUCTION", at: "ViewModels/X.swift", "struct S { init(service: FooService = FooService()) {} }")
    }

    func testF2_ServiceBuiltInAppAssemblyAndStoreIsGreen() throws {
        let source = "struct S { func f() { _ = FamilyOnboardingService(repository: r) } }"
        try expectGreen("UI_NO_SERVICE_CONSTRUCTION", at: "App/ParentodoApp.swift", source)
        try expectGreen("UI_NO_SERVICE_CONSTRUCTION", at: "App/Session.swift", source)
        try expectGreen("UI_NO_SERVICE_CONSTRUCTION", at: "Store/FamilyOnboardingService.swift", source)
        try expectGreen("UI_NO_SERVICE_CONSTRUCTION", at: "Repositories/X.swift", source)
    }

    func testF2_HoldingOrNamingAServiceIsGreen() throws {
        try expectGreen("UI_NO_SERVICE_CONSTRUCTION", at: "Views/X.swift", "struct S { let service: FamilyOnboardingService; func f() { service.lookup() } }")
        try expectGreen("UI_NO_SERVICE_CONSTRUCTION", at: "Views/X.swift", "struct S { func f() { _ = ServiceLocator(); _ = FooServiceMock(); _ = makeService() } }")
    }

    // MARK: F3: raw error text in other forms

    private func expectFormRed(_ source: String, line: UInt = #line) throws {
        try expectRedHere("UI_NO_RAW_ERROR_FORMS", at: "Views/X.swift", source, line: line)
        try expectRedHere("UI_NO_RAW_ERROR_FORMS", at: "ViewModels/X.swift", source, line: line)
    }

    func testF3_InterpolatedErrorNamesAreRed() throws {
        for name in ["error", "err", "saveError", "self.lastError", "viewModel.loadError", "error as NSError", "error!", "(error)"] {
            try expectFormRed(#"struct S { func f() { message = "failed: \(\#(name))" } }"#)
        }
    }

    func testF3_StringDescribingAndReflectingAnErrorAreRed() throws {
        try expectFormRed("struct S { func f() { message = String(describing: error) } }")
        try expectFormRed("struct S { func f() { message = String(reflecting: saveError) } }")
        try expectFormRed("struct S { func f() { message = String(describing: self.lastError) } }")
    }

    func testF3_ErrorTextMembersAreRed() throws {
        for member in ["localizedFailureReason", "localizedRecoverySuggestion", "failureReason", "recoverySuggestion", "debugDescription"] {
            try expectFormRed("struct S { func f() { message = error.\(member) ?? \"\" } }")
        }
        try expectFormRed("struct S { func f() { message = (error as NSError).localizedFailureReason ?? \"\" } }")
        try expectFormRed("struct S { func f() { message = saveError?.debugDescription ?? \"\" } }")
    }

    func testF3_NonErrorFormsAreGreen() throws {
        let greens = [
            #"struct S { func f() { message = "n: \(count) \(errorMessage) \(name) \(error.code) \(errors.count) \(terrorist)" } }"#,
            "struct S { func f() { message = String(describing: value) + String(reflecting: item) } }",
            "struct S { func f() { message = value.debugDescription + item.failureReason } }",
            #"struct S { func f() { message = "Error: \(String(localized: "x"))" } }"#,
        ]
        for source in greens { try expectGreen("UI_NO_RAW_ERROR_FORMS", at: "Views/X.swift", source) }
    }

    func testF3_TheOldRuleKeepsItsOwnMatcherAndTheNewIdDoesNotDoubleCount() throws {
        let source = "struct S { func f() { message = error.localizedDescription } }"
        try expectCount(1, "NO_RAW_ERROR_TEXT", at: "Views/X.swift", source)
        try expectCount(0, "UI_NO_RAW_ERROR_FORMS", at: "Views/X.swift", source)
        try expectCount(0, "NO_RAW_ERROR_TEXT", at: "Views/X.swift", #"struct S { func f() { message = "\(error)" } }"#)
    }

    func testF3_ErrorExtensionThatReadsLocalizedDescriptionIsRedEverywhereButTwoPaths() throws {
        let sources = [
            "extension Error { var shownText: String { localizedDescription } }",
            "extension Error { func shown() -> String { self.localizedDescription } }",
            "extension LocalizedError { var shownText: String { (self as Error).localizedDescription } }",
            "extension Swift.Error { var shownText: String { localizedDescription } }",
            "protocol P {}\nextension P where Self: Error { var shownText: String { localizedDescription } }",
            "extension Foo where Self: LocalizedError { init() { text = localizedDescription } }",
        ]
        for source in sources {
            for path in ["Models/ErrorText.swift", "Store/ErrorText.swift", "App/ErrorText.swift", "Views/ErrorText.swift", "ViewModels/ErrorText.swift"] {
                try expectCount(1, "UI_NO_RAW_ERROR_FORMS", at: path, source)
            }
            for path in ["Repositories/ErrorText.swift", "App/CrashLogger.swift"] {
                try expectCount(0, "UI_NO_RAW_ERROR_FORMS", at: path, source)
            }
        }
    }

    func testF3_ErrorExtensionControlsAreGreen() throws {
        let sources = [
            "extension Error { var shownText: String { String(localized: \"x\") } }",
            "extension URLError { var shownText: String { localizedDescription } }",
            "extension MyError: LocalizedError { var errorDescription: String? { localizedDescription } }",
            "struct S { func f() -> String { error.localizedDescription } }",
        ]
        for source in sources { try expectCount(0, "UI_NO_RAW_ERROR_FORMS", at: "Models/ErrorText.swift", source) }
    }

    // MARK: F4: a View lives in Views/

    func testF4_ViewOutsideViewsIsRedInEveryOtherFolder() throws {
        let sources = [
            "struct Banner: View { var body: some View { Text(\"x\") } }",
            "struct Banner: Equatable, SwiftUI.View { var body: some View { Text(\"x\") } }",
            "struct Banner: `View` { var body: some View { Text(\"x\") } }",
            "final class Banner: View { var body: some View { Text(\"x\") } }",
            "enum Banner: View { case a; var body: some View { Text(\"x\") } }",
            "extension Banner: View { var body: some View { Text(\"x\") } }",
            "struct Holder { struct Inner: View { var body: some View { Text(\"x\") } } }",
        ]
        for source in sources {
            for path in ["App/Banner.swift", "Features/Invite/Banner.swift", "ViewModels/Banner.swift", "Store/Banner.swift", "Models/Banner.swift", "Banner.swift"] {
                try expectCount(1, "UI_VIEW_OUTSIDE_VIEWS", at: path, source)
            }
        }
    }

    func testF4_ViewsDesignSystemAndTheNamedFileAreGreen() throws {
        let source = "struct Banner: View { var body: some View { Text(\"x\") } }"
        for path in ["Views/Banner.swift", "Views/Setting/Banner.swift", "DesignSystem/Banner.swift", "App/RootView.swift"] {
            try expectCount(0, "UI_VIEW_OUTSIDE_VIEWS", at: path, source)
        }
    }

    func testF4_TheExceptionIsOneExactFileNotAPrefix() throws {
        let source = "struct Banner: View { var body: some View { Text(\"x\") } }"
        for path in ["App/RootView+Extra.swift", "App/RootViewTwo.swift", "App/Nested/RootView.swift"] {
            try expectCount(1, "UI_VIEW_OUTSIDE_VIEWS", at: path, source)
        }
    }

    func testF4_NonViewTypesOutsideViewsAreGreen() throws {
        let source = "struct M: ViewModifier { func body(content: Content) -> some View { content } }\nfinal class V: ViewModel {}\nstruct W: ViewBuilderHost {}"
        try expectCount(0, "UI_VIEW_OUTSIDE_VIEWS", at: "App/M.swift", source)
    }

    // MARK: F5: an error that nobody sees

    func testF5_EmptyCatchIsRed() throws {
        try expectRedHere("UI_NO_SWALLOWED_ERROR", at: "Views/X.swift", "struct S { func f() { do { try g() } catch { } } }")
        try expectRedHere("UI_NO_SWALLOWED_ERROR", at: "ViewModels/X.swift", "final class V { func f() { do { try g() } catch let e as MyError { } catch { message = \"x\" } } }")
        try expectRedHere("UI_NO_SWALLOWED_ERROR", at: "App/X.swift", "struct S { func f() { do { try g() } catch {\n // ignore\n } } }")
    }

    func testF5_CatchWithAStatementIsGreen() throws {
        try expectGreen("UI_NO_SWALLOWED_ERROR", at: "Views/X.swift", "struct S { func f() { do { try g() } catch { message = \"x\" } } }")
        try expectGreen("UI_NO_SWALLOWED_ERROR", at: "Views/X.swift", "struct S { func f() { do { try g() } catch { return } } }")
    }

    func testF5_TaskWithAnUncaughtTryIsRed() throws {
        let sources = [
            "struct S { func f() { Task { _ = try await load() } } }",
            "struct S { func f() { Task { try await load() } } }",
            "struct S { func f() { Task(priority: .background) { try await load() } } }",
            "struct S { func f() { Task { @MainActor in try await load() } } }",
            "struct S { func f() { Task(operation: { try await load() }) } }",
            "struct S { func f() { Task<Void, Error> { try await load() } } }",
            "struct S { func f() { Task { do { try await a() } catch { message = \"x\" }; try await b() } } }",
            "struct S { func f() { Task { do { try await a() } catch { try await b() } } } }",
            "struct S { func f() { Task { do { try await a() } } } }",
            "struct S { func f() { Task { for try await item in stream { use(item) } } } }",
            "struct S { func f() { Task { if ok { _ = try await load() } } } }",
        ]
        for source in sources {
            try expectRedHere("UI_NO_SWALLOWED_ERROR", at: "Views/X.swift", source)
            try expectRedHere("UI_NO_SWALLOWED_ERROR", at: "ViewModels/X.swift", source)
        }
    }

    func testF5_TaskWithTheErrorHandledIsGreen() throws {
        let sources = [
            "struct S { func f() { Task { do { try await load() } catch { message = \"x\" } } } }",
            "struct S { func f() { Task { await load() } } }",
            "struct S { func f() { Task { do { _ = try await a(); try await b() } catch { message = \"x\" } } } }",
            "struct S { func f() { Task { try? await load() } } }",
            "struct S { func f() { Task { await load() } ; run { try g() } } }",
            "struct S { func f() { Task { do { for try await item in stream { use(item) } } catch { message = \"x\" } } } }",
        ]
        for source in sources { try expectGreen("UI_NO_SWALLOWED_ERROR", at: "Views/X.swift", source) }
    }

    func testF5_OneSitePerTaskClosure() throws {
        try expectCount(2, "UI_NO_SWALLOWED_ERROR", at: "Views/X.swift", "struct S { func f() { Task { try a(); try b() }; Task { try c() } } }")
    }

    // MARK: the ids

    func testNewIdsRatchetOrBanAsDesigned() {
        for id in ["UI_NO_SERVICE_CONSTRUCTION", "UI_NO_RAW_ERROR_FORMS", "UI_NO_SWALLOWED_ERROR"] {
            XCTAssertTrue(LayerConfig.ratchetedRuleIDs.contains(id), id)
        }
        XCTAssertFalse(LayerConfig.ratchetedRuleIDs.contains("UI_VIEW_OUTSIDE_VIEWS"))
        XCTAssertTrue(LayerConfig.ratchetedRuleIDs.contains("NO_RAW_ERROR_TEXT"))
    }

    func testEveryNewIdSaysWhereTheCodeGoesAndForbidsABaselineEntry() throws {
        let sources: [(String, String, String)] = [
            ("UI_NO_SERVICE_CONSTRUCTION", "Views/X.swift", "struct S { func f() { _ = FooService() } }"),
            ("UI_NO_RAW_ERROR_FORMS", "Views/X.swift", #"struct S { func f() { m = "\(error)" } }"#),
            ("UI_NO_RAW_ERROR_FORMS", "Models/X.swift", "extension Error { var t: String { localizedDescription } }"),
            ("UI_VIEW_OUTSIDE_VIEWS", "App/X.swift", "struct S: View { var body: some View { Text(\"x\") } }"),
            ("UI_NO_SWALLOWED_ERROR", "Views/X.swift", "struct S { func f() { do { try g() } catch { } } }"),
            ("UI_NO_SWALLOWED_ERROR", "Views/X.swift", "struct S { func f() { Task { try g() } } }"),
        ]
        for (id, path, source) in sources {
            let hit = try XCTUnwrap(try violations(at: path, source).first { $0.ruleID == id }, "\(id) at \(path)")
            XCTAssertTrue(hit.fix.contains("baseline"), "\(id) fix names the baseline: \(hit.fix)")
            XCTAssertTrue(hit.fix.contains("Move") || hit.fix.contains("Build") || hit.fix.contains("Put") || hit.fix.contains("Catch"), "\(id) fix says where the code goes")
        }
    }
}
