import AppKit
import ApplicationServices

// DeviceHub's Start pane has a window but no attached simulator controls.
let deviceName = CommandLine.arguments.dropFirst().first ?? "iPhone 18 Pro"
let viewerIDs: Set<String> = [
    "com.apple.devicekit.actionbar.control.home",
    "com.apple.devicekit.actionbar.control.screenshot"
]

func attribute(_ element: AXUIElement, _ name: CFString) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name, &value) == .success else { return nil }
    return value
}

func hasViewer(_ window: AXUIElement) -> Bool {
    var pending = [window]
    var identifiers = Set<String>()
    var visited = 0
    while let element = pending.popLast(), visited < 1000 {
        visited += 1
        if let identifier = attribute(element, kAXIdentifierAttribute as CFString) as? String,
           viewerIDs.contains(identifier),
           attribute(element, kAXEnabledAttribute as CFString) as? Bool == true {
            identifiers.insert(identifier)
        }
        if identifiers == viewerIDs { return true }
        if let children = attribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement] {
            pending.append(contentsOf: children)
        }
    }
    return false
}

guard AXIsProcessTrusted() else {
    fputs("[ui-tests] Accessibility permission is required to verify the visible simulator\n", stderr)
    exit(2)
}
let onscreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]] ?? []
for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier == "com.apple.dt.Devices" {
    guard !app.isHidden, !app.isTerminated,
          onscreen.contains(where: {
              ($0[kCGWindowOwnerPID as String] as? Int) == Int(app.processIdentifier) &&
              ($0[kCGWindowName as String] as? String)?.contains(deviceName) == true
          }) else { continue }
    let process = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(process, 2)
    guard let windows = attribute(process, kAXWindowsAttribute as CFString) as? [AXUIElement] else { continue }
    for window in windows {
        guard let title = attribute(window, kAXTitleAttribute as CFString) as? String,
              title == deviceName || title.hasPrefix(deviceName + " – "),
              attribute(window, kAXMinimizedAttribute as CFString) as? Bool == false else { continue }
        if hasViewer(window) {
            print("[ui-tests] visible attached viewer: \(title)")
            exit(0)
        }
    }
}
fputs("[ui-tests] Open the attached \(deviceName) screen in DeviceHub; headless UI tests are forbidden\n", stderr)
exit(2)
