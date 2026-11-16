import ObjectiveC
import SwiftUI
import UIKit
@testable import Parentodo

// Renders a whole screen on the iPhone 12 simulator (390x844 @3x; its window supplies the 47/34
// safe area), light, with the app's environment and Japanese strings, and writes it to
// $DS_CAPTURE_OUT/<name>.png (pass TEST_RUNNER_DS_CAPTURE_OUT). Suites that capture run only when
// the variable is set (`.enabled(if: ScreenCapture.isRequested)`), so they never share a process with
// suites that read English strings.

@MainActor
enum ScreenCapture {
    static let size = CGSize(width: 390, height: 844)

    nonisolated static var isRequested: Bool { ProcessInfo.processInfo.environment["DS_CAPTURE_OUT"] != nil }

    static func capture<V: View>(_ view: V, as name: String) throws {
        JapaneseStrings.install()
        defer { JapaneseStrings.uninstall() }
        let hosted = view
            .environment(\.locale, Locale(identifier: "ja_JP"))
            .environment(FamilyDataStore())
            .environment(AppState())
            .environment(RescheduleCoordinator(notificationCenter: MockNotificationCenter()))
            .environment(NotificationResponseInbox())
        let controller = UIHostingController(rootView: hosted.feltRasterization(.inline))
        controller.view.bounds = CGRect(origin: .zero, size: size)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = controller.view.bounds
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        try DSCapture.export(DSCapture.Rendered(image: image, layoutSize: size), as: name)
    }
}

/// The hosted test app keeps the simulator's language (xcodebuild's -testLanguage reaches UI tests
/// only), so each capture makes `Bundle.main` read the ja.lproj tables and puts it back afterwards.
@MainActor
private enum JapaneseStrings {
    static func install() {
        _ = JapaneseBundle.japanese
        object_setClass(Bundle.main, JapaneseBundle.self)
    }

    static func uninstall() {
        object_setClass(Bundle.main, Bundle.self)
    }
}

private final class JapaneseBundle: Bundle, @unchecked Sendable {
    static let japanese = Bundle.main.path(forResource: "ja", ofType: "lproj").flatMap(Bundle.init(path:))

    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        guard let japanese = Self.japanese else {
            return super.localizedString(forKey: key, value: value, table: tableName)
        }
        return japanese.localizedString(forKey: key, value: value, table: tableName)
    }
}
