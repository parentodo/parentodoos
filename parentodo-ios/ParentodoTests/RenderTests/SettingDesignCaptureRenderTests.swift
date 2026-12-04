import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Settings captures for the design-system restyle, 390x844 @3x (iPhone 12 size). Uses only the
// public inits, the presentation modifiers and SettingView.periodEditRow, so the same file runs on the
// lane base and on the restyle. PNGs go to $DS_CAPTURE_OUT (pass TEST_RUNNER_DS_CAPTURE_OUT);
// without it nothing is written.

@Suite("Setting design capture", .serialized)
@MainActor
struct SettingDesignCaptureRenderTests {
    private static let size = CGSize(width: 390, height: 844)
    private static let parentUID = "uid-mama"

    @MainActor
    private final class Host {
        let window: UIWindow
        let controller: UIViewController

        init<V: View>(_ view: V, height: CGFloat) {
            let size = CGSize(width: SettingDesignCaptureRenderTests.size.width, height: height)
            controller = UIHostingController(rootView: view.frame(width: size.width, height: size.height).feltRasterization(.inline))
            controller.view.bounds = CGRect(origin: .zero, size: size)
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = controller.view.bounds
            window.rootViewController = controller
            window.isHidden = false
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
        }

        func write(_ name: String) throws {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            let image = UIGraphicsImageRenderer(size: controller.view.bounds.size, format: format).image { _ in
                controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
            }
            window.isHidden = true
            let data = try #require(image.pngData(), "\(name) rendered")
            guard let path = ProcessInfo.processInfo.environment["DS_CAPTURE_OUT"], !path.isEmpty else { return }
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent("\(name).png"))
        }
    }

    private static func member(
        _ id: String, _ name: String, role: MemberRole, archived: Bool = false, userId: String? = nil
    ) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id, name: name, role: role.rawValue, gender: role == .child ? "Girl" : "Female",
            isBorn: true,
            birthDate: Calendar.current.date(byAdding: .year, value: role == .child ? -3 : -33, to: Date()),
            archivedAt: archived ? Date() : nil, userId: userId
        )
    }

    private struct Fixture {
        let store: FamilyDataStore
        let appState: AppState
        let viewModel: SettingViewModel
    }

    private func fixture() throws -> Fixture {
        let guides = GuideLoader.loadAll(region: "JP")
        let first = try #require(guides.first, "a bundled JP Guide")
        let second = try #require(guides.dropFirst().first, "a second bundled JP Guide")
        let store = FamilyDataStore()
        store.members = [
            Self.member("p1", "ママ", role: .parent, userId: Self.parentUID),
            Self.member("p2", "パパ", role: .parent, userId: "uid-papa"),
            Self.member("c1", "ゆう", role: .child),
            Self.member("c2", "あき", role: .child, archived: true)
        ]
        store.availableGuides = guides
        store.activeGuides = [
            GuideRecord(id: first.id, sourceGuideId: first.id, anchorType: .birthDate),
            GuideRecord(id: second.id, sourceGuideId: second.id, anchorType: .birthDate, pendingUpgradeTo: 2)
        ]
        store.isLoaded = true
        let appState = AppState()
        appState.currentFlow = .main
        appState.currentUserUID = Self.parentUID
        let viewModel = SettingViewModel(
            session: MockSession(auth: MockAuthRepository()), store: store, appState: appState
        )
        return Fixture(store: store, appState: appState, viewModel: viewModel)
    }

    private func settings(_ fixture: Fixture) -> SettingView {
        SettingView(
            session: MockSession(),
            accountDeletionServiceFactory: AccountDeletionServiceFactory(
                authRepository: MockAuthRepository(),
                userRepository: MockUserRepository(),
                session: MockSession()
            ),
            previewViewModel: fixture.viewModel
        )
    }

    private func host<V: View>(_ view: V, _ fixture: Fixture, height: CGFloat = size.height) -> Host {
        Host(
            view
                .environment(fixture.store)
                .environment(fixture.appState)
                .environment(RescheduleCoordinator(notificationCenter: MockNotificationCenter()))
                .environment(NotificationResponseInbox()),
            height: height
        )
    }

    @Test("Settings list, top and full length")
    func list() throws {
        let data = try fixture()
        try host(settings(data), data).write("setting-a")
        try host(settings(data), data, height: 1_700).write("setting-a-full")
    }

    // Edit mode is view state the harness cannot reach, so this renders the section's edit rows
    // through SettingView.periodEditRow, which both sides have.
    @Test("Period order edit rows")
    func periodEditRows() throws {
        let data = try fixture()
        let view = settings(data)
        let categories = TimeCategory.allCases.filter { $0 != .reschedule }
        let rows = VStack(spacing: 0) {
            ForEach(Array(categories.enumerated()), id: \.element) { index, category in
                view.periodEditRow(category: category, index: index)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DSSpacing.space24)
        .background(DSColor.surfacePage)
        try host(rows, data).write("setting-b-rows")
    }

    @Test("Backup dialog")
    func backup() throws {
        let data = try fixture()
        let view = settings(data)
            .modifier(BackupAndLifecycleAlertModifier(showBackupAlert: .constant(true), lifecycleError: .constant(nil)))
        try host(view, data).write("setting-backup-dialog")
    }

    @Test("Lifecycle error dialog")
    func lifecycleError() throws {
        let data = try fixture()
        let message = AppStrings.settings("settings.member.archive_failed", defaultValue: "Failed to archive member.")
        let view = settings(data)
            .modifier(
                BackupAndLifecycleAlertModifier(showBackupAlert: .constant(false), lifecycleError: .constant(message))
            )
        try host(view, data).write("setting-lifecycle-error")
    }

    @Test("Logout confirmation")
    func logoutConfirm() throws {
        let data = try fixture()
        data.viewModel.confirmationAction = .logout
        data.viewModel.showLogoutConfirmation = true
        try host(settings(data), data).write("setting-logout-confirm")
    }

    @Test("Leave family confirmation")
    func leaveConfirm() throws {
        let data = try fixture()
        data.viewModel.confirmationAction = .leaveFamily
        data.viewModel.showLogoutConfirmation = true
        try host(settings(data), data).write("setting-leave-family-confirm")
    }

    @Test("Invite error dialog")
    func inviteError() throws {
        let data = try fixture()
        data.viewModel.inviteError = AppStrings.common("app.alert.error", defaultValue: "Error")
        try host(settings(data), data).write("setting-invite-error")
    }

    @Test("Logout error dialog")
    func logoutError() throws {
        let data = try fixture()
        data.viewModel.logoutError = AppStrings.common("app.alert.error", defaultValue: "Error")
        try host(settings(data), data).write("setting-logout-error")
    }
}
