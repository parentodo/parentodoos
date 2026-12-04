import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Captures the Home surfaces (baseline section 6, Lane E) at 390x844 @3x with one fixed family
// and writes PNGs named by surface id to $DS_CAPTURE_OUT (pass it as TEST_RUNNER_DS_CAPTURE_OUT).
// Run with `-testLanguage ja -testRegion JP` for ja copy. Without the variable the screens still render.
// HomeView keeps selection, expansion and toast state private, so those surfaces stack the
// public subviews HomeView composes; sheets render their content view directly.

@Suite("Home design capture", .serialized)
@MainActor
struct HomeDesignCaptureRenderTests {
    private static let screen = CGSize(width: 390, height: 844)

    private static let parent = FamilyMemberInfo(
        id: "capture-parent", name: "ママ", role: MemberRole.parent.rawValue, gender: "Girl",
        isBorn: true, birthDate: nil
    )
    private static let hana = FamilyMemberInfo(
        id: "capture-hana", name: "ハナ", role: MemberRole.child.rawValue, gender: "Girl",
        isBorn: true, birthDate: Calendar.current.date(byAdding: .year, value: -3, to: Date())
    )
    private static let haru = FamilyMemberInfo(
        id: "capture-haru", name: "ハル", role: MemberRole.child.rawValue, gender: "Boy",
        isBorn: true, birthDate: Calendar.current.date(byAdding: .month, value: -6, to: Date())
    )

    private static func todo(
        _ id: String, _ title: String, member: FamilyMemberInfo?, dayOffset: Int, hour: Int?,
        memo: String? = nil, guideId: String? = nil, status: TodoStatus = .pending
    ) -> Todo {
        let day = Calendar.current.date(byAdding: .day, value: dayOffset, to: Date()) ?? Date()
        let date = day.isoDateString
        return Todo(
            id: id, guideId: guideId, sourceGuideId: guideId, title: title,
            subjectKindOverride: member == nil ? .family : .member,
            subjectMemberIdOverride: member?.id,
            sortOrder: 1, windowStart: date, windowEnd: date, precision: .day,
            dueAt: hour.flatMap { Calendar.current.date(bySettingHour: $0, minute: 0, second: 0, of: day) },
            memo: memo, status: status, completedAt: nil, taskType: nil, createdAt: nil,
            archivedAt: status == .archived ? Date() : nil
        )
    }

    private static let overdue = todo("capture-overdue", "母子手帳の確認", member: parent, dayOffset: -2, hour: 10)
    private static let vaccine = todo(
        "capture-vaccine", "予防接種", member: haru, dayOffset: 0, hour: 9, memo: "母子手帳と診察券を持っていく"
    )
    private static let notebook = todo("capture-notebook", "保育園の連絡帳を書く", member: hana, dayOffset: 0, hour: 18)
    private static let checkup = todo("capture-checkup", "健診の予約", member: hana, dayOffset: 1, hour: 14)
    private static let books = todo("capture-books", "絵本を買う", member: nil, dayOffset: 1, hour: nil)
    private static let solids = todo("capture-solids", "離乳食を始める", member: haru, dayOffset: 10, hour: nil)
    private static let photos = todo("capture-photos", "家族写真を撮る", member: parent, dayOffset: 45, hour: 15)
    private static let guideTodo = todo(
        "capture-guide", "入学準備の確認", member: hana, dayOffset: 20, hour: nil, guideId: "jp_middle_school_1"
    )
    private static let archived = todo(
        "capture-archived", "ベビーカーを売る", member: parent, dayOffset: -10, hour: nil, status: .archived
    )

    private static let activeTodos = [overdue, vaccine, notebook, checkup, books, solids, photos, guideTodo]

    private func store(archived: Bool = true, filteredTo member: FamilyMemberInfo? = nil) -> FamilyDataStore {
        let store = FamilyDataStore()
        // Without a family the rows are not mutation-ready and HomeTodoRow dims their date chips.
        store.familyId = "capture-family"
        store.members = [Self.parent, Self.hana, Self.haru]
        store.todos = Self.activeTodos + (archived ? [Self.archived] : [])
        store.isLoaded = true
        if let member {
            store.setHomeFilters(memberIds: [member.id], guideIds: [], includesUnguided: false)
        }
        return store
    }

    private func capture<V: View>(
        _ view: V, name: String, store: FamilyDataStore
    ) throws {
        let hosted = view
            .environment(\.locale, Locale(identifier: "ja_JP"))
            .environment(store)
            .environment(AppState())
            .environment(RescheduleCoordinator(notificationCenter: MockNotificationCenter()))
            .environment(NotificationResponseInbox())
            .frame(width: Self.screen.width, height: Self.screen.height)
        let controller = UIHostingController(rootView: hosted.feltRasterization(.inline))
        controller.view.bounds = CGRect(origin: .zero, size: Self.screen)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = controller.view.bounds
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        // TabView and the lazy Home list fill in and fade in over a few run-loop turns.
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: Self.screen, format: format).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        let data = try #require(image.pngData(), "\(name) rendered")
        guard let path = ProcessInfo.processInfo.environment["DS_CAPTURE_OUT"], !path.isEmpty else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("\(name).png"))
    }

    private func mainTab() -> MainTabView {
        MainTabView(
            accountDeletionServiceFactory: AccountDeletionServiceFactory(
                authRepository: MockAuthRepository(),
                userRepository: MockUserRepository(),
                session: MockSession()
            ),
            session: MockSession()
        )
    }

    private func homeView() -> HomeView {
        HomeView(showNewTodo: .constant(false), showFilter: .constant(false))
    }

    private func row(
        _ todo: Todo, store: FamilyDataStore, expanded: Bool = false, selection: Bool? = nil
    ) -> HomeTodoRow {
        HomeTodoRow(
            todo: todo, displayTitle: store.displayTitle(for: todo),
            memberName: store.subjectDisplayName(for: todo), rowID: "capture-\(todo.id)",
            isExpanded: expanded, lifecycleViewModel: TodoLifecycleViewModel(), store: store,
            onExpand: {}, onScheduleEdit: {}, onComplete: { _ in }, onCollapse: {},
            isSelectionMode: selection != nil, isSelected: selection ?? false, onToggleSelect: {}
        )
    }

    /// HomeView's list in selection mode: selection header, sections, rows, bottom action bar.
    private func selectionList(store: FamilyDataStore, allSelected: Bool) -> some View {
        VStack(spacing: .zero) {
            HomeSelectionHeader(
                selectedCount: allSelected ? Self.activeTodos.count : 0, onSelectAll: {}, onCancel: {}
            )
            .padding(.horizontal, DSSpacing.space24)
            .padding(.top, DSSpacing.space8)
            .padding(.bottom, DSSpacing.space12)
            ScrollView {
                VStack(spacing: .zero) {
                    ForEach(HomeView.populatedCategories(in: store)) { category in
                        TimeSectionHeader(category: category, onAdd: {}, isAddDisabled: true)
                        ForEach(store.todosFor(category)) { todo in
                            row(todo, store: store, selection: allSelected)
                        }
                    }
                }
            }
            HomeSelectionActionBar(isDisabled: !allSelected, onComplete: {}, onArchive: {})
        }
        .background(DSColor.surfacePage)
    }

    @Test("home-main")
    func main() throws {
        try capture(mainTab(), name: "home-main", store: store())
    }

    @Test("home-filtered-member")
    func filteredMember() throws {
        let store = store(filteredTo: Self.hana)
        try capture(mainTab(), name: "home-filtered-member", store: store)
    }

    @Test("home-selection-empty and home-selection-all")
    func selection() throws {
        let store = store()
        try capture(selectionList(store: store, allSelected: false), name: "home-selection-empty", store: store)
        try capture(selectionList(store: store, allSelected: true), name: "home-selection-all", store: store)
    }

    @Test("home-row-expanded")
    func rowExpanded() throws {
        let store = store()
        let category = try #require(HomeView.populatedCategories(in: store).first)
        let list = VStack(spacing: .zero) {
            TimeSectionHeader(category: category, onAdd: {})
            ForEach(store.todosFor(category)) { todo in
                row(todo, store: store, expanded: todo.id == Self.vaccine.id)
            }
            Spacer(minLength: 0)
        }
        .background(DSColor.surfacePage)
        try capture(list, name: "home-row-expanded", store: store)
    }

    @Test("home-reschedule-header")
    func rescheduleHeader() throws {
        let store = store()
        let list = VStack(spacing: .zero) {
            RescheduleHeaderView(count: store.rescheduleItems.count, isExpanded: .constant(true))
            ForEach(store.rescheduleItems) { todo in
                row(todo, store: store)
            }
            Spacer(minLength: 0)
        }
        .background(DSColor.surfacePage)
        try capture(list, name: "home-reschedule-header", store: store)
    }

    @Test("home-filter and home-filter-selected")
    func filter() throws {
        try capture(FilterView(), name: "home-filter", store: store())
        try capture(FilterView(), name: "home-filter-selected", store: store(filteredTo: Self.hana))
    }

    @Test("home-new-todo and home-todo-edit")
    func newEdit() throws {
        let newStore = store()
        try capture(NewEditView(store: newStore), name: "home-new-todo", store: newStore)
        let editStore = store()
        try capture(NewEditView(store: editStore, todo: Self.vaccine), name: "home-todo-edit", store: editStore)
    }

    @Test("home-schedule-edit-step1 and home-schedule-edit-shift")
    func scheduleEdit() throws {
        let store = store()
        try capture(
            ScheduleEditSheet(viewModel: ScheduleEditViewModel(todo: Self.checkup, store: store)),
            name: "home-schedule-edit-step1", store: store
        )
        let shift = ScheduleEditViewModel(todo: Self.checkup, store: store)
        shift.shiftWeeks = 1
        shift.sheetStep = .shiftModeSelect
        try capture(ScheduleEditSheet(viewModel: shift), name: "home-schedule-edit-shift", store: store)
    }

    @Test("home-archived-empty and home-archived-item")
    func archivedSheet() throws {
        try capture(ArchivedTodosView(), name: "home-archived-empty", store: store(archived: false))
        try capture(ArchivedTodosView(), name: "home-archived-item", store: store())
    }

    @Test("home-completion-date")
    func completionDate() throws {
        let sheet = TodoCompletionDateSheet(
            todoTitle: Self.vaccine.title, store: store(), onCancel: {}, onSave: { _ in }
        )
        try capture(sheet, name: "home-completion-date", store: store())
    }

    @Test("home-completion-undo-toast")
    func completionUndoToast() throws {
        let screen = homeView().overlay(alignment: .bottom) {
            CompletionUndoToast(todoTitle: Self.vaccine.title, onUndo: {}, onDismiss: {})
                .padding(.horizontal, DSSpacing.space16)
                .padding(.bottom, DSSpacing.space16)
        }
        try capture(screen, name: "home-completion-undo-toast", store: store())
    }
}
