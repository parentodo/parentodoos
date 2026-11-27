import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Home dialog capture for the design-system restyle: the whole tab interface at 390x844 @3x,
// so the scrim is seen over the tab bar. PNGs go to $DS_CAPTURE_OUT (pass it as
// TEST_RUNNER_DS_CAPTURE_OUT); without it nothing is written.

@Suite("Home dialog capture")
@MainActor
struct HomeDialogCaptureRenderTests {
    private static let size = CGSize(width: 390, height: 844)

    private func render<V: View>(_ view: V, store: FamilyDataStore, name: String) throws {
        let hosted = view
            .environment(store)
            .environment(AppState())
            .environment(RescheduleCoordinator(notificationCenter: MockNotificationCenter()))
            .environment(NotificationResponseInbox())
            .frame(width: Self.size.width, height: Self.size.height)
            // The test window never advances SwiftUI animations, so a dialog the root host
            // inserts after the first frame would stay at its transition's zero opacity.
            .transaction { $0.disablesAnimations = true }
        let controller = UIHostingController(rootView: hosted.feltRasterization(.inline))
        controller.view.bounds = CGRect(origin: .zero, size: Self.size)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = controller.view.bounds
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: Self.size, format: format).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        let data = try #require(image.pngData(), "\(name) rendered")
        guard let path = ProcessInfo.processInfo.environment["DS_CAPTURE_OUT"], !path.isEmpty else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("\(name).png"))
    }

    private var tabs: MainTabView {
        MainTabView(
            authRepository: MockAuthRepository(),
            session: MockSession(),
            familyRepository: MockFamilyRepository(),
            userRepository: MockUserRepository()
        )
    }

    private static func loadedStore() -> FamilyDataStore {
        let store = FamilyDataStore()
        let today = Date().isoDateString
        store.todos = [
            Todo(
                id: "t1", guideId: nil, title: "予防接種", scheduleRule: nil, sortOrder: 1,
                windowStart: today, windowEnd: today, precision: .day, dueAt: nil, memo: nil,
                status: .pending, completedAt: nil, taskType: nil, createdAt: nil
            )
        ]
        store.isLoaded = true
        return store
    }

    @Test("Archive confirm, permanent delete confirm and lifecycle error over the tab bar")
    func lifecycleDialogs() throws {
        let dialogs: [(String, HomeDialog)] = [
            ("home-archive-confirm", .archive),
            ("home-permanent-delete-confirm", .permanentDelete),
            (
                "home-lifecycle-error",
                .lifecycleError(
                    AppStrings.home("home.archive.unavailable", defaultValue: "This todo cannot be archived.")
                )
            )
        ]
        for (name, dialog) in dialogs {
            try render(tabs.dsModal(dialog.modal(dismiss: {}, confirm: {})), store: Self.loadedStore(), name: name)
        }
    }

    @Test("Guide update notice through the root dialog host")
    func guideUpdate() throws {
        let store = Self.loadedStore()
        store.guideUpgradeNotice = AppStrings.home("home.alert.guide_update.title", defaultValue: "Guide Update")
        try render(tabs, store: store, name: "home-guide-update-notice")
    }

    @Test("Empty Home")
    func empty() throws {
        let store = FamilyDataStore()
        store.isLoaded = true
        try render(tabs, store: store, name: "home-empty")
    }

    @Test("Home load error")
    func loadError() throws {
        let store = FamilyDataStore()
        store.lastError = "ネットワークに接続できません。"
        try render(tabs, store: store, name: "home-load-error")
    }
}
