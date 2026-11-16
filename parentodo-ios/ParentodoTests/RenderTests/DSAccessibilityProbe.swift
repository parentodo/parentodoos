import Darwin
import SwiftUI
import UIKit

/// The accessibility elements a hosted SwiftUI view exposes, as VoiceOver and XCUITest see them.
/// SwiftUI builds that tree only while accessibility automation is on, which XCUITest turns on
/// and a unit test does not, so the probe switches it on first.
@MainActor
enum DSAccessibilityProbe {
    private static let settle: TimeInterval = 0.3

    struct Element {
        let identifier: String?
        let label: String?
        let traits: UIAccessibilityTraits

        var isButton: Bool { traits.contains(.button) }
        var isSelected: Bool { traits.contains(.selected) }
    }

    private static let automation: Void = {
        typealias Setter = @convention(c) (Bool) -> Void
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(handle, "_AXSSetAutomationEnabled") else { return }
        unsafeBitCast(symbol, to: Setter.self)(true)
    }()

    static func elements(of view: some View) -> [Element] {
        _ = automation
        let controller = UIHostingController(rootView: view)
        controller.safeAreaRegions = []
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(settle))
        defer { window.isHidden = true }
        return collect(controller.view)
    }

    private static func collect(_ object: NSObject) -> [Element] {
        if object.isAccessibilityElement {
            return [Element(
                identifier: object.responds(to: Selector(("accessibilityIdentifier")))
                    ? object.value(forKey: "accessibilityIdentifier") as? String : nil,
                label: object.accessibilityLabel,
                traits: object.accessibilityTraits
            )]
        }
        let count = object.accessibilityElementCount()
        if count != NSNotFound, count > 0 {
            return (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject }.flatMap(collect)
        }
        if let elements = object.accessibilityElements as? [NSObject], !elements.isEmpty {
            return elements.flatMap(collect)
        }
        guard let view = object as? UIView else { return [] }
        return view.subviews.flatMap(collect)
    }
}
