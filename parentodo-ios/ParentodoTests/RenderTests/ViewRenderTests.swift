import Foundation
import Testing
import SwiftUI
@testable import Parentodo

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

@Suite("SortSettingsView Render")
struct SortSettingsViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let view = SortSettingsView()
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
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
