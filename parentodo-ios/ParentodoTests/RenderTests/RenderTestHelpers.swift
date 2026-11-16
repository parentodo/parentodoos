import SwiftUI
@testable import Parentodo

@MainActor
enum RenderTestHelpers {
    static func makeAppState(flow: AppState.AppFlow = .main) -> AppState {
        let state = AppState()
        state.currentFlow = flow
        return state
    }

    static func render<V: View>(_ view: V) -> CGImage? {
        let store = FamilyDataStore()
        let coordinator = RescheduleCoordinator(notificationCenter: MockNotificationCenter())
        let hosted = view.environment(store).environment(coordinator)
            .environment(NotificationResponseInbox()).frame(width: 393, height: 852)
        return ImageRenderer(content: hosted.feltRasterization(.inline)).cgImage
    }

    static func renderWithAppState<V: View>(
        _ view: V,
        flow: AppState.AppFlow = .main
    ) -> CGImage? {
        let appState = makeAppState(flow: flow)
        let store = FamilyDataStore()
        let coordinator = RescheduleCoordinator(notificationCenter: MockNotificationCenter())
        let hosted = view.environment(appState).environment(store).environment(coordinator)
            .environment(NotificationResponseInbox()).frame(width: 393, height: 852)
        return ImageRenderer(content: hosted.feltRasterization(.inline)).cgImage
    }

    /// Renders through a real UIHostingController. ImageRenderer cannot flatten a
    /// NavigationStack on iOS 27 - it logs "Unable to render flattened version" and then
    /// traps in SwiftUICore - so a view that embeds navigation goes through the window
    /// hierarchy instead.
    static func renderHierarchy<V: View>(_ view: V) -> CGImage? {
        let store = FamilyDataStore()
        let coordinator = RescheduleCoordinator(notificationCenter: MockNotificationCenter())
        let hosted = view.environment(store).environment(coordinator)
            .environment(NotificationResponseInbox())
        return snapshot(hosted).cgImage
    }

    static func renderHierarchyWithAppState<V: View>(
        _ view: V,
        flow: AppState.AppFlow = .main
    ) -> CGImage? {
        let appState = makeAppState(flow: flow)
        let store = FamilyDataStore()
        let coordinator = RescheduleCoordinator(notificationCenter: MockNotificationCenter())
        let hosted = view.environment(appState).environment(store).environment(coordinator)
            .environment(NotificationResponseInbox())
        return snapshot(hosted).cgImage
    }

    static func snapshot<V: View>(
        _ view: V,
        size: CGSize = CGSize(width: 393, height: 852)
    ) -> UIImage {
        let controller = UIHostingController(rootView: view.feltRasterization(.inline))
        controller.view.bounds = CGRect(origin: .zero, size: size)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = controller.view.bounds
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        return image
    }
}
