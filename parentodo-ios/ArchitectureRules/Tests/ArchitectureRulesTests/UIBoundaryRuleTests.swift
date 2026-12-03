import XCTest
@testable import architecture_check

// UI_NO_GUIDE_STATE, UI_NO_DOMAIN_CALC, UI_NO_REPOSITORY, UI_NO_STORE_EXTENSION,
// GUIDE_ENTRY_ONLY and the View guard for the files the first two rules allow by name.
// Each bad fixture is code that the Guide park design moves out of the UI (section 3.5).
final class UIBoundaryRuleTests: XCTestCase {
    // GuideDetailView.swift:85-98 before S2: the UI resolved Guide windows itself.
    func testDomainCalculationInAViewIsRejectedAndAcceptedInStore() throws {
        let block = """
        struct GuideWindowPreview: View {
            let item: GuideItem
            var body: some View { EmptyView() }
            func windows(anchor: Date) -> [Date] {
                let window = ScheduleResolver.resolve(anchor: anchor, rule: item.scheduleRule)
                return [window.start]
            }
        }
        """
        let view = try violations(at: "Views/Contents/GuideWindowPreview.swift", block)
        let store = try violations(at: "Store/GuideWindowPreview.swift", block)
        XCTAssertEqual(count("UI_NO_DOMAIN_CALC", in: view), 1)
        XCTAssertEqual(count("UI_NO_DOMAIN_CALC", in: store), 0)
    }

    // The onboarding Guide-selection view lines 11 and 20-21: GuideLoader in a View, selectedGuides count in state.
    func testGuideStateInAViewIsRejectedAndAcceptedInModels() throws {
        let block = """
        struct GuidePicker: View {
            private let guides = GuideLoader.loadAll()
            let state: OnboardingState
            var body: some View { Text("\\(state.selectedGuides.count)") }
        }
        """
        let view = try violations(at: "Views/Onboarding/GuidePicker.swift", block)
        let models = try violations(at: "Models/GuidePicker.swift", block)
        XCTAssertEqual(count("UI_NO_GUIDE_STATE", in: view), 2)
        XCTAssertEqual(count("UI_NO_GUIDE_STATE", in: models), 0)
    }

    // GuideAnchor* is a name prefix: GuideAnchor, GuideAnchorResolution and GuideAnchorBackfill all count.
    func testGuideAnchorPrefixIsRejected() throws {
        let found = try violations(at: "Views/Contents/AnchorFixture.swift", """
        struct AnchorFixture: View {
            let resolution: GuideAnchorResolution?
            var body: some View { EmptyView() }
        }
        """)
        XCTAssertEqual(count("UI_NO_GUIDE_STATE", in: found), 1)
    }

    // ATTPromptView.swift:67 before S3c: a View held and called a repository protocol.
    func testRepositoryInAViewIsRejectedAndAcceptedInStore() throws {
        let block = """
        struct ATTPromptView: View {
            let userRepository: UserRepositoryProtocol
            var body: some View { EmptyView() }
            func record() async { try? await userRepository.updateATTStatus() }
        }
        """
        let view = try violations(at: "Views/Auth/ATTPromptView.swift", block)
        let store = try violations(at: "Store/Auth/ATTPromptView.swift", block)
        XCTAssertEqual(count("UI_NO_REPOSITORY", in: view), 2)
        XCTAssertEqual(count("UI_NO_REPOSITORY", in: store), 0)
    }

    // SettingViewModel.swift:136: `familyRepository.departParent(...)`, a base name, and
    // `store.todoRepo.drainOperations(...)`, a member name.
    func testRepositoryBaseAndMemberNamesAreRejected() throws {
        let found = try violations(at: "ViewModels/SettingViewModel.swift", """
        @Observable
        final class SettingViewModel {
            func leave(_ familyRepository: FamilyRepositoryProtocol) async throws {
                try await familyRepository.departParent(familyId: "f")
            }
            func drain() { store.todoRepo.drainOperations() }
        }
        """)
        XCTAssertEqual(count("UI_NO_REPOSITORY", in: found), 3)
    }

    // A key path component is a DeclReferenceExpr too, so \.todoRepo is one site, not two.
    func testRepositoryKeyPathCountsOnce() throws {
        let found = try violations(at: "ViewModels/KeyPathFixtureViewModel.swift", """
        @Observable
        final class KeyPathFixtureViewModel {
            let keyPath = \\.todoRepo
        }
        """)
        XCTAssertEqual(count("UI_NO_REPOSITORY", in: found), 1)
    }

    // App/CaptureFuzzyTodoIntent.swift:24: the extension hid a Store behavior in the UI layer.
    func testStoreExtensionOutsideStoreIsRejected() throws {
        let block = """
        extension FamilyDataStore {
            func captureFuzzy(_ text: String) { createFromGuide(text) }
        }
        """
        let app = try violations(at: "App/CaptureFuzzyTodoIntent.swift", block)
        let store = try violations(at: "Store/CaptureFuzzyTodoIntent.swift", block)
        let readiness = try violations(at: "Models/TodoMutationReadiness.swift", block)
        XCTAssertEqual(count("UI_NO_STORE_EXTENSION", in: app), 1)
        XCTAssertEqual(count("UI_NO_STORE_EXTENSION", in: store), 0)
        XCTAssertEqual(count("UI_NO_STORE_EXTENSION", in: readiness), 0)
    }

    // A bare call inside a UI extension: forbidMemberReference cannot see it, so the
    // extension rule is what catches the shape.
    func testBareCallInsideAUIStoreExtensionIsRejected() throws {
        let found = try violations(at: "Views/Shared/BareCall.swift", """
        extension FamilyDataStore {
            func add(_ guideId: String) { createFromGuide(guideId: guideId) }
        }
        """)
        XCTAssertEqual(count("UI_NO_STORE_EXTENSION", in: found), 1)
    }

    // component(_:from:) and dateComponents(_:from:) have no label on the first argument,
    // so the rule falls back to the second label; date(byAdding:) uses the first.
    func testLabeledCallsFallBackToTheSecondLabel() throws {
        let found = try violations(at: "ViewModels/DateFixtureViewModel.swift", """
        @Observable
        final class DateFixtureViewModel {
            func move(_ date: Date, calendar: Calendar) -> Date {
                _ = calendar.component(.year, from: date)
                _ = calendar.dateComponents([.year], from: date)
                return calendar.date(byAdding: .day, value: 1, to: date) ?? date
            }
        }
        """)
        XCTAssertEqual(count("UI_NO_DOMAIN_CALC", in: found), 3)
    }

    // ChildProfileView+Sections.swift:137 and CaptureExactTodoToolIntent.swift:81: `.date`
    // enum cases are not date calculations.
    func testDateEnumCasesAreNotLabeledCalls() throws {
        let found = try violations(at: "Views/Onboarding/DatePickerFixture.swift", """
        struct DatePickerFixture: View {
            let selection = Date(timeIntervalSince1970: 1_767_225_600)
            var body: some View {
                VStack {
                    DatePicker("d", selection: .constant(selection), displayedComponents: .date)
                    MonthChip(kind: .month, year: 2026, month: 1, portion: .date, day: 2)
                }
            }
        }
        """)
        XCTAssertEqual(count("UI_NO_DOMAIN_CALC", in: found), 0)
    }

    // NewEditViewModel+Presentation.swift:91: `.map(\.windowEnd)` is a key path component,
    // not a member access, so the member check reads key paths too.
    func testWindowEndInAKeyPathIsRejected() throws {
        let found = try violations(at: "ViewModels/WindowFixtureViewModel.swift", """
        @Observable
        final class WindowFixtureViewModel {
            let todos: [Todo] = []
            var ends: [String] { todos.map(\\.windowEnd) }
        }
        """)
        XCTAssertEqual(count("UI_NO_DOMAIN_CALC", in: found), 1)
    }

    // A new UI folder outside Views/ and ViewModels/ is still the UI layer.
    func testNewUIFolderIsRejected() throws {
        let found = try violations(at: "UI/GuideEditor.swift", """
        struct GuideEditor {
            func load() -> [GuideItem] { GuideLoader.loadAll().flatMap(\\.items) }
        }
        """)
        XCTAssertEqual(count("UI_NO_GUIDE_STATE", in: found), 2)
    }

    // App/ is not allowed wholesale: RootView holds repository protocols.
    func testAppFilesAreRejectedUnlessNamed() throws {
        let root = try violations(at: "App/RootView.swift", """
        struct RootView {
            let familyRepository: FamilyRepositoryProtocol
            func join(_ token: String) async throws { _ = try await familyRepository.lookupInvite(token: token) }
        }
        """)
        let other = try violations(at: "App/SomeEditor.swift", """
        struct SomeEditor {
            let state = OnboardingState()
            var count: Int { state.selectedGuides.count }
        }
        """)
        XCTAssertEqual(count("UI_NO_REPOSITORY", in: root), 2)
        XCTAssertEqual(count("UI_NO_GUIDE_STATE", in: other), 1)
    }

    // ParentodoApp.swift is allowed for UI_NO_REPOSITORY only.
    func testParentodoAppIsAllowedForRepositoriesOnly() throws {
        let block = """
        struct ParentodoAppSetup {
            let userRepository: UserRepositoryProtocol
        }
        """
        let found = try violations(at: "App/ParentodoApp.swift", block)
        XCTAssertEqual(count("UI_NO_REPOSITORY", in: found), 0)
        XCTAssertEqual(count("UI_NO_GUIDE_STATE", in: found), 0)
        let guides = try violations(at: "App/ParentodoApp.swift", """
        func notified(_ store: FamilyDataStore) -> [Todo] {
            TodoTitleResolver.displayTitled(store.todos, guides: store.availableGuides)
        }
        """)
        XCTAssertEqual(count("UI_NO_GUIDE_STATE", in: guides), 1)
        let domain = try violations(at: "App/ParentodoApp.swift", """
        enum Fixture {
            static func year(_ calendar: Calendar, _ date: Date) -> Int { calendar.component(.year, from: date) }
        }
        """)
        XCTAssertEqual(count("UI_NO_DOMAIN_CALC", in: domain), 1)
        let storeExtension = try violations(at: "App/ParentodoApp.swift", """
        extension FamilyDataStore {
            func add() { createFromGuide() }
        }
        """)
        XCTAssertEqual(count("UI_NO_STORE_EXTENSION", in: storeExtension), 1)
    }

    // App/CaptureExactTodoToolIntent.swift:62-77 before N11: the intent made dates and read window fields.
    func testAppIntentPathIsRejectedForDomainCalculation() throws {
        let found = try violations(at: "App/CaptureExactTodoToolIntent.swift", """
        struct CaptureExactTodoToolIntent {
            func window(_ calendar: Calendar, _ day: Date, range: DateRange) -> (Int, String, String) {
                (calendar.component(.year, from: day), range.windowStart, range.windowEnd)
            }
        }
        """)
        XCTAssertEqual(count("UI_NO_DOMAIN_CALC", in: found), 3)
    }

    // App/RescheduleCoordinator+Scheduling.swift and App/AppState.swift are allowed for UI_NO_DOMAIN_CALC.
    func testDomainCalculationIsAllowedInTheNotificationEngineAndStateFile() throws {
        let block = """
        enum Fixture {
            static func promote(_ todo: Todo, _ context: Context) -> Bool {
                PromotionEngine.checkAutoPromotion(todo: todo, today: context.now)
                    || TrackClassifier.classify(todo: todo) == .track1Individual
            }
            static func validate(_ calendar: Calendar, _ birthDate: Date, _ text: String) -> Int {
                _ = calendar.startOfDay(for: birthDate)
                return calendar.date(from: DateComponents(year: 2026)) == nil ? 0 : 1
            }
        }
        """
        let scheduling = try violations(at: "App/RescheduleCoordinator+Scheduling.swift", block)
        let state = try violations(at: "App/AppState.swift", block)
        XCTAssertEqual(count("UI_NO_DOMAIN_CALC", in: scheduling), 0)
        XCTAssertEqual(count("UI_NO_DOMAIN_CALC", in: state), 0)
    }

    // App/AppState.swift is allowed by name, so a View there would hide from every layer check.
    func testViewDeclarationInAnAllowedFileIsRejected() throws {
        let appState = try violations(at: "App/AppState.swift", """
        struct SneakyPanel: View {
            var body: some View { EmptyView() }
        }
        """)
        let app = try violations(at: "App/ParentodoApp.swift", """
        struct SneakyPanel: View {
            var body: some View { EmptyView() }
        }
        """)
        let views = try violations(at: "Views/SneakyPanel.swift", """
        struct SneakyPanel: View {
            var body: some View { EmptyView() }
        }
        """)
        XCTAssertEqual(count("UI_ALLOWED_FILE_NO_VIEW", in: appState), 1)
        XCTAssertEqual(count("UI_ALLOWED_FILE_NO_VIEW", in: app), 1)
        XCTAssertEqual(count("UI_ALLOWED_FILE_NO_VIEW", in: views), 0)
    }

    // A qualified `SwiftUI.View` must not slip past the guard in an allowed file.
    func testQualifiedSwiftUIViewIsRejectedInAnAllowedFile() throws {
        let found = try violations(at: "App/AppState.swift", """
        struct SneakyPanel: SwiftUI.View {
            var body: some SwiftUI.View { EmptyView() }
        }
        """)
        XCTAssertEqual(count("UI_ALLOWED_FILE_NO_VIEW", in: found), 1)
    }

    // `struct ParentodoApp: App` is not a View; the guard must not fire on it.
    func testAppEntryPointIsNotAView() throws {
        let found = try violations(at: "App/ParentodoApp.swift", """
        struct ParentodoApp: App {
            var body: some Scene { WindowGroup { EmptyView() } }
        }
        """)
        XCTAssertEqual(count("UI_ALLOWED_FILE_NO_VIEW", in: found), 0)
    }

    // OnboardingFlowViewModel.swift:225 before S2 created Guide Todos through the store.
    func testGuideWriteFromAViewModelIsRejectedAndAcceptedInStore() throws {
        let block = """
        @Observable
        final class OnboardingFlowViewModel {
            let familyDataStore: FamilyDataStore
            func complete(_ guides: Set<String>) async throws {
                try await familyDataStore.createFromGuide(guideIds: guides, childId: "c")
            }
        }
        """
        let viewModel = try violations(at: "ViewModels/OnboardingFlowViewModel.swift", block)
        let store = try violations(at: "Store/OnboardingFlowViewModel.swift", block)
        XCTAssertEqual(count("GUIDE_ENTRY_ONLY", in: viewModel), 1)
        XCTAssertEqual(count("GUIDE_ENTRY_ONLY", in: store), 0)
    }

    // GuideDetailView.swift:217 before S2 saved Guide Todos through the store.
    func testGuideWriteFromAViewIsRejectedAndAcceptedInStore() throws {
        let block = """
        struct GuideDetailView: View {
            let store: FamilyDataStore
            var body: some View { EmptyView() }
            func save(_ guides: Set<String>) async throws {
                try await store.createFromGuide(guideIds: guides, childId: "c")
            }
        }
        """
        let view = try violations(at: "Views/Contents/GuideDetailView.swift", block)
        let store = try violations(at: "Store/Contents/GuideDetailView.swift", block)
        XCTAssertEqual(count("GUIDE_ENTRY_ONLY", in: view), 1)
        XCTAssertEqual(count("GUIDE_ENTRY_ONLY", in: store), 0)
    }

    // SettingView+Rows.swift:37,49 before S2 unsubscribed and approved through the store.
    func testGuideLifecycleWritesFromAViewAreRejectedAndAcceptedInStore() throws {
        let block = """
        struct SettingGuideRow: View {
            let store: FamilyDataStore
            let record: GuideRecord
            var body: some View { EmptyView() }
            func unsubscribe() async throws { try await store.unsubscribeGuide(record) }
            func approve() async throws { try await store.approveGuideUpgrade(record) }
        }
        """
        let view = try violations(at: "Views/Setting/SettingView+Rows.swift", block)
        let store = try violations(at: "Store/Setting/SettingView+Rows.swift", block)
        XCTAssertEqual(count("GUIDE_ENTRY_ONLY", in: view), 2)
        XCTAssertEqual(count("GUIDE_ENTRY_ONLY", in: store), 0)
    }

    // HomeView+Alerts.swift:111-112 before S2 dismissed Guide notices through the store.
    func testGuideNoticeDismissalFromAViewIsRejectedAndAcceptedInStore() throws {
        let block = """
        struct AlertFixture: View {
            let store: FamilyDataStore
            var body: some View { EmptyView() }
            func dismiss() {
                store.dismissGuideUpgradeNotice()
                store.dismissGuideEndedNotice()
            }
        }
        """
        let view = try violations(at: "Views/Main/HomeView+Alerts.swift", block)
        let store = try violations(at: "Store/Main/HomeView+Alerts.swift", block)
        XCTAssertEqual(count("GUIDE_ENTRY_ONLY", in: view), 2)
        XCTAssertEqual(count("GUIDE_ENTRY_ONLY", in: store), 0)
    }

    // The one Guide entry a View may call: store.guides is GuideService, whose own methods are not the write methods.
    func testGuideServiceDoorIsAcceptedInAView() throws {
        let found = try violations(at: "Views/Contents/GuideDetailView.swift", """
        struct GuideRemovalFixture: View {
            let store: FamilyDataStore
            let record: GuideSubscriptionSummary
            var body: some View { EmptyView() }
            func remove() async throws {
                try await store.guides?.unsubscribe(recordID: record.id)
            }
        }
        """)
        XCTAssertEqual(count("GUIDE_ENTRY_ONLY", in: found), 0)
    }
}
