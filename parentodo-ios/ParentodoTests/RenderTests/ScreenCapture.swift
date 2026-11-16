import ObjectiveC
import SwiftUI
import UIKit
@testable import Parentodo

// Renders a whole screen on the iPhone 12 simulator (390x844 @3x; its window supplies the 47/34
// safe area), light, with the app's environment and Japanese strings, and writes it to
// $DS_CAPTURE_OUT/<name>.png (pass TEST_RUNNER_DS_CAPTURE_OUT). Without the variable the screen
// still renders.

@MainActor
enum ScreenCapture {
    static let size = CGSize(width: 390, height: 844)

    static func capture<V: View>(_ view: V, as name: String) throws {
        JapaneseStrings.install()
        let hosted = view
            .environment(\.locale, Locale(identifier: "ja_JP"))
            .environment(FamilyDataStore())
            .environment(AppState())
            .environment(RescheduleCoordinator(notificationCenter: MockNotificationCenter()))
            .environment(NotificationResponseInbox())
        let controller = UIHostingController(rootView: hosted.feltRasterization(.inline))
        controller.view.bounds = CGRect(origin: .zero, size: size)
        let window = UIWindow(frame: controller.view.bounds)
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
/// only), so the first capture makes `Bundle.main` read the ja.lproj tables for the rest of the
/// process and is never undone. Swapping it around each capture coincided with main-actor hangs
/// when other suites ran in parallel, so run capture suites in their own test run.
@MainActor
private enum JapaneseStrings {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        _ = JapaneseBundle.japanese
        object_setClass(Bundle.main, JapaneseBundle.self)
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
