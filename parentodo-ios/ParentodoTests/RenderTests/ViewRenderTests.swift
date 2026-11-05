import Foundation
import Testing
import SwiftUI
@testable import Parentodo

// MARK: - Splash & Start Views

@Suite("SplashView Render")
struct SplashViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let image = RenderTestHelpers.renderWithAppState(SplashView(), flow: .splash)
        #expect(image != nil)
    }
}

@Suite("StartView Render")
struct StartViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let image = RenderTestHelpers.renderWithAppState(StartView(), flow: .start)
        #expect(image != nil)
    }
}

// MARK: - Auth Views

@Suite("LoginView Render")
struct LoginViewRenderTests {
    @MainActor
    private static func makeSUT(
        flowState: LoginViewModel.EmailFlowState = .idle
    ) -> LoginView {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let vm = LoginViewModel(authRepository: auth, userRepository: user, geoRepository: MockGeoRepository())
        vm.emailFlowState = flowState
        return LoginView(viewModel: vm, authRepository: auth)
    }

    @Test("renders idle state")
    @MainActor func idleRender() {
        let view = Self.makeSUT(flowState: .idle)
        let image = RenderTestHelpers.renderWithAppState(view, flow: .login)
        #expect(image != nil)
    }

    @Test("renders waiting state")
    @MainActor func waitingRender() {
        let view = Self.makeSUT(flowState: .waiting)
        let image = RenderTestHelpers.renderWithAppState(view, flow: .login)
        #expect(image != nil)
    }

    @Test("renders passwordFallback state")
    @MainActor func passwordFallbackRender() {
        let view = Self.makeSUT(flowState: .passwordFallback)
        let image = RenderTestHelpers.renderWithAppState(view, flow: .login)
        #expect(image != nil)
    }

    @Test("renders loading state")
    @MainActor func loadingRender() {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let vm = LoginViewModel(authRepository: auth, userRepository: user, geoRepository: MockGeoRepository())
        vm.isLoading = true
        let view = LoginView(viewModel: vm, authRepository: auth)
        let image = RenderTestHelpers.renderWithAppState(view, flow: .login)
        #expect(image != nil)
    }

    @Test("renders error state")
    @MainActor func errorRender() {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let vm = LoginViewModel(authRepository: auth, userRepository: user, geoRepository: MockGeoRepository())
        vm.errorMessage = "テストエラー"
        let view = LoginView(viewModel: vm, authRepository: auth)
        let image = RenderTestHelpers.renderWithAppState(view, flow: .login)
        #expect(image != nil)
    }
}

@Suite("ATTPromptView Render")
struct ATTPromptViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let user = MockUserRepository()
        let view = ATTPromptView(userRepository: user, uid: "test-uid")
        let image = RenderTestHelpers.renderWithAppState(view, flow: .att)
        #expect(image != nil)
    }
}

// MARK: - Onboarding Views

@Suite("OnboardingFlowView Render")
struct OnboardingFlowViewRenderTests {
    @Test("renders childCount step")
    @MainActor func childCountRender() {
        let user = MockUserRepository()
        let family = MockFamilyRepository()
        let view = OnboardingFlowView(userRepository: user, familyRepository: family, familyDataStore: FamilyDataStore(todoRepo: MockTodoRepository()))
        let image = RenderTestHelpers.renderWithAppState(view, flow: .onboarding)
        #expect(image != nil)
    }
}

@Suite("ChildCountView Render")
struct ChildCountViewRenderTests {
    @Test("renders with count=1")
    @MainActor func singleChildRender() {
        let state = OnboardingState()
        state.selectedChildCount = 1
        let view = ChildCountView(state: state, parentName: .constant(""), onBack: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders with twins selected")
    @MainActor func twinsRender() {
        let state = OnboardingState()
        state.selectedChildCount = 2
        state.isTwins = true
        let view = ChildCountView(state: state, parentName: .constant(""), onBack: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

@Suite("ChildProfileView Render")
struct ChildProfileViewRenderTests {
    @Test("renders first child")
    @MainActor func firstChildRender() {
        let state = OnboardingState()
        state.selectedChildCount = 1
        state.currentChildIndex = 0
        let view = ChildProfileView(state: state, onBack: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders second child of two")
    @MainActor func secondChildRender() {
        let state = OnboardingState()
        state.selectedChildCount = 2
        state.currentChildIndex = 1
        let view = ChildProfileView(state: state, onBack: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

@Suite("GuideSelectionView Render")
struct GuideSelectionViewRenderTests {
    @Test("renders empty selection")
    @MainActor func emptySelectionRender() {
        let state = OnboardingState()
        state.step = .guideSelection
        let view = GuideSelectionView(state: state, onBack: {}, onComplete: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders with selection")
    @MainActor func withSelectionRender() {
        let state = OnboardingState()
        state.step = .guideSelection
        state.selectedGuides = ["us_ca_kindergarten_launch"]
        let view = GuideSelectionView(state: state, onBack: {}, onComplete: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

@Suite("GuideTodoTitlePreview Render")
struct GuideTodoTitlePreviewRenderTests {
    @Test("renders todo title preview")
    @MainActor func defaultRender() {
        let guide = Guide(
            id: "preview_test",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Preview Guide",
            subtitle: "Shows Todo titles first",
            icon: "checkmark",
            items: [
                GuideItem(
                    id: "first",
                    title: "First Todo",
                    scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
                    sortOrder: 1,
                    taskType: nil
                ),
                GuideItem(
                    id: "second",
                    title: "Second Todo",
                    scheduleRule: ScheduleRule(distance: DateComponents(day: 2)),
                    sortOrder: 2,
                    taskType: nil
                )
            ]
        )
        let view = GuideTodoTitlePreview(guide: guide, onClose: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

// MARK: - Tutorial View

@Suite("TutorialView Render")
struct TutorialViewRenderTests {
    @Test("renders default page 0")
    @MainActor func defaultRender() {
        let view = TutorialView()
        let image = RenderTestHelpers.renderWithAppState(view, flow: .tutorial)
        #expect(image != nil)
    }
}

// MARK: - Main Views

@Suite("MainTabView Render")
struct MainTabViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let auth = MockAuthRepository()
        let family = MockFamilyRepository()
        let user = MockUserRepository()
        let view = MainTabView(authRepository: auth, familyRepository: family, userRepository: user)
        let image = RenderTestHelpers.renderWithAppState(view, flow: .main)
        #expect(image != nil)
    }
}

@Suite("HomeView Render")
struct HomeViewRenderTests {
    @Test("renders collapsed reschedule")
    @MainActor func collapsedRender() {
        let showNew = Binding.constant(false)
        let showFilter = Binding.constant(false)
        let appState = AppState()
        let store = FamilyDataStore()
        let view = HomeView(showNewTodo: showNew, showFilter: showFilter)
            .environment(appState)
            .environment(store)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

@Suite("ContentsView Render")
struct ContentsViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let store = FamilyDataStore()
        let view = ContentsView().environment(store)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}
@Suite("Guide Contents Render")
struct GuideContentsRenderTests {
    @Test("renders guide detail preview")
    @MainActor func guideDetailPreviewRender() {
        let guide = Self.makeGuide()
        let view = GuideDetailView(guide: guide).environment(FamilyDataStore())
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders selected child selection")
    @MainActor func selectedChildSelectionRender() {
        let child = FamilyMemberInfo(
            id: "guide-render-child",
            name: "Avery",
            role: MemberRole.child.rawValue,
            gender: "female",
            isBorn: true,
            birthDate: Date(timeIntervalSince1970: 1_704_067_200)
        )
        let view = GuideChildSelectionView(
            availableChildren: [child],
            selectedChild: .constant(child),
            showDatePicker: .constant(false),
            pickedDate: .constant(.now),
            entryYearAdjust: .constant(0)
        )
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("save state transitions from failure through retry to success")
    func guideDetailSaveStateTransitions() {
        var state = GuideSaveState()

        state.recordFailure(message: "Unable to save guide.")
        #expect(state.failureMessage == "Unable to save guide.")

        state.clearFailure()
        #expect(state.failureMessage == nil)

        state.recordFailure(message: "Unable to save guide.")
        state.recordSuccess(savedCount: 2)

        #expect(state.failureMessage == nil)
        #expect(state.savedCount == 2)
    }

    @Test("child selection state handles known and missing birth dates")
    func guideChildSelectionStateTransitions() {
        let bornChild = Self.makeChild(
            id: "guide-born-child",
            birthDate: Date(timeIntervalSince1970: 1_704_067_200)
        )
        var bornSelection = GuideChildSelectionState(
            selectedChild: nil,
            showDatePicker: true,
            entryYearAdjust: 4
        )

        bornSelection.select(bornChild)

        #expect(bornSelection.selectedChild?.id == bornChild.id)
        #expect(bornSelection.entryYearAdjust == 0)
        #expect(!bornSelection.showDatePicker)

        let childWithoutBirthDate = Self.makeChild(
            id: "guide-missing-birth-date-child",
            birthDate: nil
        )
        var missingBirthDateSelection = GuideChildSelectionState(
            selectedChild: bornChild,
            showDatePicker: false,
            entryYearAdjust: -2
        )

        missingBirthDateSelection.select(childWithoutBirthDate)

        #expect(missingBirthDateSelection.selectedChild?.id == childWithoutBirthDate.id)
        #expect(missingBirthDateSelection.entryYearAdjust == 0)
        #expect(missingBirthDateSelection.showDatePicker)
    }

    private static func makeChild(id: String, birthDate: Date?) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id,
            name: "Avery",
            role: MemberRole.child.rawValue,
            gender: "female",
            isBorn: true,
            birthDate: birthDate
        )
    }

    private static func makeGuide() -> Guide {
        Guide(
            id: "guide-render",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Guide Preview",
            subtitle: "A guide for rendering",
            icon: "checkmark",
            items: [
                GuideItem(
                    id: "guide-render-item",
                    title: "Guide Todo",
                    scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
                    sortOrder: 1,
                    taskType: nil
                )
            ]
        )
    }
}

@Suite("StatusView Render")
struct StatusViewRenderTests {
    @Test("renders default thisMonth period")
    @MainActor func defaultRender() {
        let store = FamilyDataStore()
        let view = StatusView().environment(store)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

@Suite("SettingView Render")
struct SettingViewRenderTests {
    @Test("renders without viewModel")
    @MainActor func nilViewModelRender() {
        let auth = MockAuthRepository()
        let family = MockFamilyRepository()
        let user = MockUserRepository()
        let store = FamilyDataStore()
        let view = SettingView(authRepository: auth, familyRepository: family, userRepository: user)
        let appState = RenderTestHelpers.makeAppState(flow: .main)
        let hosted = view.environment(appState).environment(store).frame(width: 393, height: 852)
        let image = ImageRenderer(content: hosted).cgImage
        #expect(image != nil)
    }

    @Test("renders with pre-injected viewModel")
    @MainActor func injectedViewModelRender() {
        let auth = MockAuthRepository()
        let appState = RenderTestHelpers.makeAppState(flow: .main)
        let vm = SettingViewModel(authRepository: auth, appState: appState)
        let family = MockFamilyRepository()
        let user = MockUserRepository()
        let store = FamilyDataStore()
        let view = SettingView(authRepository: auth, familyRepository: family, userRepository: user, previewViewModel: vm)
        let hosted = view.environment(appState).environment(store).frame(width: 393, height: 852)
        let image = ImageRenderer(content: hosted).cgImage
        #expect(image != nil)
    }
}

@Suite("NewEditView Render")
struct NewEditViewRenderTests {
    @Test("renders empty form")
    @MainActor func emptyFormRender() {
        let store = FamilyDataStore()
        let view = NewEditView(store: store).environment(store)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

@Suite("FilterView Render")
struct FilterViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let store = FamilyDataStore()
        let view = FilterView().environment(store)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

// MARK: - SharedComponents Render Tests

@Suite("SharedComponents Render")
struct SharedComponentsRenderTests {
    @Test("BottomActionButton renders")
    @MainActor func bottomActionButton() {
        let view = BottomActionButton(title: "テスト", action: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("DualBottomButtons renders")
    @MainActor func dualBottomButtons() {
        let view = DualBottomButtons(onBack: {}, onNext: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("SectionHeader renders")
    @MainActor func sectionHeader() {
        let view = SectionHeader(title: "テスト")
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("AvatarImageView renders mama style")
    @MainActor func avatarMama() {
        let view = AvatarImageView(style: .mama, size: 40)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("AvatarImageView renders papa style")
    @MainActor func avatarPapa() {
        let view = AvatarImageView(style: .papa, size: 40)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("AvatarImageView renders baby style")
    @MainActor func avatarBaby() {
        let view = AvatarImageView(style: .baby, size: 40)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("FeltDollAvatar renders all styles")
    @MainActor func feltDollAllStyles() {
        let styles: [FamilyMember.FamilyAvatarStyle] = [.mama, .papa, .baby, .toddlerBoy, .toddlerGirl]
        for style in styles {
            let view = FeltDollAvatar(style: style, size: 60)
            let image = RenderTestHelpers.render(view)
            #expect(image != nil)
        }
    }

    @Test("FeltDollIllustration renders all variants")
    @MainActor func feltDollIllustrationAllVariants() {
        let variants: [FeltDollIllustration.Variant] = [
            .singleBaby, .twins, .twoKids, .familyOnBook, .babyProfile
        ]
        for variant in variants {
            let view = FeltDollIllustration(variant: variant, height: 140)
            let image = RenderTestHelpers.render(view)
            #expect(image != nil)
        }
    }

    @Test("GuideImageView renders with SF Symbol fallback")
    @MainActor func guideImageView() {
        let guide = HardcodedData.guides.first!
        let view = GuideImageView(guide: guide, size: 56)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("IllustrationImageView renders with fallback")
    @MainActor func illustrationImageView() {
        let view = IllustrationImageView(
            assetName: "nonexistent",
            fallbackVariant: .singleBaby,
            height: 140
        )
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("SmilePath produces a non-empty path")
    @MainActor func smilePath() {
        let smile = SmilePath()
        let path = smile.path(in: CGRect(x: 0, y: 0, width: 20, height: 10))
        #expect(!path.isEmpty)
    }

    @Test("BookBaseShape produces a non-empty path")
    @MainActor func bookBaseShape() {
        let shape = BookBaseShape()
        let path = shape.path(in: CGRect(x: 0, y: 0, width: 160, height: 24))
        #expect(!path.isEmpty)
    }

    @Test("BookPageShape produces non-empty path for both sides")
    @MainActor func bookPageShape() {
        let rect = CGRect(x: 0, y: 0, width: 50, height: 62)
        let left = BookPageShape(isLeft: true).path(in: rect)
        let right = BookPageShape(isLeft: false).path(in: rect)
        #expect(!left.isEmpty)
        #expect(!right.isEmpty)
    }
}

// MARK: - Sub-view Render Tests

@Suite("HomeView SubComponents Render")
struct HomeSubComponentsRenderTests {
    @Test("AdBannerView renders")
    @MainActor func adBanner() {
        let view = AdBannerView()
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("RescheduleHeaderView renders collapsed")
    @MainActor func rescheduleCollapsed() {
        let view = RescheduleHeaderView(count: 9, isExpanded: .constant(false))
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("RescheduleHeaderView renders expanded")
    @MainActor func rescheduleExpanded() {
        let view = RescheduleHeaderView(count: 9, isExpanded: .constant(true))
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("TimeSectionHeader renders")
    @MainActor func timeSectionHeader() {
        let view = TimeSectionHeader(category: .today, onAdd: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("TodoItemRowFigma renders")
    @MainActor func todoItemRow() {
        let todo = Todo(
            id: "render-1", guideId: nil,
            title: "Test Todo",
            scheduleRule: nil, sortOrder: 1,
            windowStart: Date().isoDateString, windowEnd: Date().isoDateString,
            precision: .day, dueAt: nil, memo: nil,
            status: .pending, completedAt: nil,
            taskType: nil, createdAt: nil
        )
        let view = TodoItemRowFigma(todo: todo, rowID: "render-row-1", memberName: nil)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("TodoItemRowFigma renders completed item")
    @MainActor func todoItemRowCompleted() {
        let todo = Todo(
            id: "render-2", guideId: nil,
            title: "Done Todo",
            scheduleRule: nil, sortOrder: 1,
            windowStart: Date().isoDateString, windowEnd: Date().isoDateString,
            precision: .day, dueAt: nil, memo: nil,
            status: .done, completedAt: Date(), taskType: nil, createdAt: nil
        )
        let view = TodoItemRowFigma(todo: todo, rowID: "render-row-2", memberName: nil)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("Completion undo toast renders")
    @MainActor func completionUndoToast() {
        let view = CompletionUndoToast(todoTitle: "Done Todo", onUndo: {}, onDismiss: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

// ContentsView sub-components are now private — tested via ContentsView render test

@Suite("StatusView SubComponents Render")
struct StatusSubComponentsRenderTests {
    @Test("StatRow renders")
    @MainActor func statRow() {
        let view = StatRow(label: "テスト", value: "10/20")
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("MemberStatRow renders")
    @MainActor func memberStatRow() {
        let view = MemberStatRow(name: "ママ", avatarStyle: .mama, completed: 20, total: 85)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("MemberStatRow renders zero total")
    @MainActor func memberStatRowZero() {
        let view = MemberStatRow(name: "テスト", avatarStyle: .baby, completed: 0, total: 0)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

@Suite("ChildCountCard Render")
struct ChildCountCardRenderTests {
    @Test("renders selected")
    @MainActor func selectedCard() {
        let view = ChildCountCard(
            illustration: .singleBaby,
            imageAssetName: "child_single",
            label: "1人",
            isSelected: true
        )
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders unselected")
    @MainActor func unselectedCard() {
        let view = ChildCountCard(
            illustration: .twins,
            imageAssetName: "child_twins",
            label: "双子",
            isSelected: false
        )
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

@Suite("SortSettingsView Render")
struct SortSettingsViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let view = SortSettingsView()
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

// MARK: - OnboardingFlowView Additional Render Tests

@Suite("OnboardingFlowView Steps Render")
struct OnboardingFlowViewStepsRenderTests {
    @Test("renders childProfile step")
    @MainActor func childProfileRender() {
        let user = MockUserRepository()
        let family = MockFamilyRepository()
        let view = OnboardingFlowView(userRepository: user, familyRepository: family, familyDataStore: FamilyDataStore(todoRepo: MockTodoRepository()))
        let image = RenderTestHelpers.renderWithAppState(view, flow: .onboarding)
        #expect(image != nil)
    }

    @Test("renders with invite token")
    @MainActor func inviteFlowRender() {
        let user = MockUserRepository()
        let family = MockFamilyRepository()
        let view = OnboardingFlowView(
            userRepository: user,
            familyRepository: family,
            familyDataStore: FamilyDataStore(todoRepo: MockTodoRepository()),
            inviteToken: "test-token",
            inviteFamilyId: "test-family"
        )
        let image = RenderTestHelpers.renderWithAppState(view, flow: .onboarding)
        #expect(image != nil)
    }
}

// MARK: - AuthError Tests

@Suite("AuthError")
struct AuthErrorTests {
    @Test("all error descriptions are non-nil")
    func errorDescriptions() {
        let cases: [AuthError] = [
            .noRootViewController,
            .missingGoogleToken,
            .missingAppleToken
        ]
        for error in cases {
            #expect(error.errorDescription != nil)
        }
    }
}

@Suite("ActivityFeedView Render")
struct ActivityFeedViewRenderTests {
    @Test("renders persisted, legacy, and system activity actors")
    @MainActor func activityRowRender() {
        let store = FamilyDataStore()
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Renamed Parent",
                role: MemberRole.parent.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil
            ),
            FamilyMemberInfo(
                id: "legacy-parent",
                name: "Legacy Parent",
                role: MemberRole.parent.rawValue,
                gender: "male",
                isBorn: true,
                birthDate: nil
            )
        ]
        store.activityFeed = [
            TodoActivity(
                id: "snapshot-activity",
                actorMemberId: "parent-1",
                actorName: "Snapshot Parent",
                action: .todoDone,
                targetTodoIds: ["todo-1"],
                beforeSnapshot: [],
                afterSnapshot: [
                    TodoSnapshot(
                        todoId: "todo-1",
                        title: "BCG vaccination",
                        status: .done,
                        windowStart: "2026-04-28",
                        windowEnd: "2026-04-28",
                        precision: .day,
                        shiftIntent: .unchanged,
                        subjectKind: .member,
                        subjectMemberId: "child-1"
                    )
                ],
                createdAt: Date(timeIntervalSince1970: 1_777_334_400)
            ),
            TodoActivity(
                id: "legacy-activity",
                actorMemberId: "legacy-parent",
                action: .todoDone,
                targetTodoIds: ["todo-1"],
                beforeSnapshot: [],
                afterSnapshot: [],
                createdAt: Date(timeIntervalSince1970: 1_777_334_400)
            ),
            TodoActivity(
                id: "system-activity",
                actorMemberId: "system",
                action: .todoDone,
                targetTodoIds: ["todo-1"],
                beforeSnapshot: [],
                afterSnapshot: [],
                createdAt: Date(timeIntervalSince1970: 1_777_334_400)
            )
        ]
        let view = ActivityFeedView().environment(store)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}
