import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Design capture harness for the token migration. Renders five screens at 390x844 and
// writes PNGs to $DS_CAPTURE_OUT (pass it as TEST_RUNNER_DS_CAPTURE_OUT). Without the
// variable the screens still render and are checked, nothing is written.

@Suite("Design capture")
@MainActor
struct DesignCaptureRenderTests {
    private static let size = CGSize(width: 390, height: 844)

    private var outputDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["DS_CAPTURE_OUT"], !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func capture<V: View>(_ view: V, name: String, store: FamilyDataStore = FamilyDataStore()) throws {
        let hosted = view
            .environment(\.locale, Locale(identifier: "ja_JP"))
            .environment(store)
            .environment(AppState())
            .environment(RescheduleCoordinator(notificationCenter: MockNotificationCenter()))
            .environment(NotificationResponseInbox())
            .frame(width: Self.size.width, height: Self.size.height)
        let controller = UIHostingController(rootView: hosted.feltRasterization(.inline))
        controller.view.bounds = CGRect(origin: .zero, size: Self.size)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = controller.view.bounds
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: Self.size, format: format).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        let data = try #require(image.pngData(), "\(name) rendered")
        guard let directory = outputDirectory else { return }
        try data.write(to: directory.appendingPathComponent("\(name).png"))
    }

    private func todo(_ id: String, _ title: String, dueHour: Int?, dayOffset: Int = 0) -> Todo {
        let day = Calendar.current.date(byAdding: .day, value: dayOffset, to: Date()) ?? Date()
        let date = day.isoDateString
        let due = dueHour.flatMap { Calendar.current.date(bySettingHour: $0, minute: 0, second: 0, of: day) }
        return Todo(
            id: id, guideId: nil, title: title,
            scheduleRule: nil, sortOrder: 1,
            windowStart: date, windowEnd: date,
            precision: .day, dueAt: due, memo: nil,
            status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
    }

    @Test("Home with todos")
    func home() throws {
        let store = FamilyDataStore()
        store.members = [
            FamilyMemberInfo(
                id: "m1", name: "ハル", role: MemberRole.child.rawValue, gender: "Boy",
                isBorn: true, birthDate: Calendar.current.date(byAdding: .month, value: -6, to: Date()), archivedAt: nil
            )
        ]
        store.isLoaded = true
        store.todos = [
            todo("c0", "母子手帳の確認", dueHour: 10, dayOffset: -2),
            todo("c1", "予防接種", dueHour: 9),
            todo("c2", "健診の予約", dueHour: 14, dayOffset: 1),
            todo("c3", "離乳食を始める", dueHour: nil, dayOffset: 10),
            todo("c4", "写真を撮る", dueHour: 18, dayOffset: 45)
        ]
        try capture(
            HomeView(showNewTodo: .constant(false), showFilter: .constant(false)),
            name: "home", store: store
        )
    }

    @Test("Status")
    func status() throws {
        try capture(StatusView(), name: "status")
    }

    @Test("Setting")
    func setting() throws {
        let view = SettingView(
            session: MockSession(),
            accountDeletionServiceFactory: AccountDeletionServiceFactory(
                authRepository: MockAuthRepository(),
                userRepository: MockUserRepository(),
                session: MockSession()
            )
        )
        try capture(view, name: "setting")
    }

    @Test("NewEdit sheet")
    func newEdit() throws {
        let store = FamilyDataStore()
        try capture(NewEditView(store: store), name: "new_edit", store: store)
    }

    @Test("Onboarding child count")
    func childCount() throws {
        let view = ChildCountView(state: OnboardingState(), parentName: .constant(""), onBack: {})
        try capture(view, name: "onboarding_child_count")
    }
}
