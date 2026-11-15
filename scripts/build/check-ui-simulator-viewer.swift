import AppKit
import ApplicationServices

// DeviceHub's Start pane has a window but no attached simulator controls.
let deviceName = CommandLine.arguments.dropFirst().first ?? "iPhone 18 Pro"
let viewerIDs: Set<String> = [
    "com.apple.devicekit.actionbar.control.home",
    "com.apple.devicekit.actionbar.control.screenshot"
]
// DeviceHub ships only with Xcode 27, which is arm64-only. Intel Macs fall back to Simulator.app
// (Xcode 26), whose toolbar buttons carry descriptions instead of identifiers.
let simulatorControls: Set<String> = ["Home", "Save Screen"]

func attribute(_ element: AXUIElement, _ name: CFString) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name, &value) == .success else { return nil }
    return value
}

func hasControls(_ window: AXUIElement, _ wanted: Set<String>, _ key: (AXUIElement) -> String?) -> Bool {
    var pending = [window]
    var found = Set<String>()
    var visited = 0
    while let element = pending.popLast(), visited < 1000 {
        visited += 1
        if let control = key(element), wanted.contains(control),
           attribute(element, kAXEnabledAttribute as CFString) as? Bool == true {
            found.insert(control)
        }
        if found == wanted { return true }
        if let children = attribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement] {
            pending.append(contentsOf: children)
        }
    }
    return false
}

func hasViewer(_ window: AXUIElement) -> Bool {
    hasControls(window, viewerIDs) { attribute($0, kAXIdentifierAttribute as CFString) as? String }
}

func hasSimulatorViewer(_ window: AXUIElement) -> Bool {
    hasControls(window, simulatorControls) {
        attribute($0, kAXRoleAttribute as CFString) as? String == kAXButtonRole
            ? attribute($0, kAXDescriptionAttribute as CFString) as? String : nil
    }
}

func deviceWindows(_ app: NSRunningApplication) -> [(window: AXUIElement, title: String)] {
    let process = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(process, 2)
    guard let windows = attribute(process, kAXWindowsAttribute as CFString) as? [AXUIElement] else { return [] }
    return windows.compactMap { window in
        guard let title = attribute(window, kAXTitleAttribute as CFString) as? String,
              title == deviceName || title.hasPrefix(deviceName + " – "),
              attribute(window, kAXMinimizedAttribute as CFString) as? Bool == false else { return nil }
        return (window, title)
    }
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
    for (window, title) in deviceWindows(app) where hasViewer(window) {
        print("[ui-tests] visible attached viewer: \(title)")
        exit(0)
    }
}
// The fallback trusts the Accessibility tree alone: window names in the window list need Screen
// Recording permission, which the Intel build Macs do not grant.
for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier == "com.apple.iphonesimulator" {
    guard !app.isHidden, !app.isTerminated else { continue }
    for (window, title) in deviceWindows(app) where hasSimulatorViewer(window) {
        print("[ui-tests] visible attached viewer: Simulator \(title)")
        exit(0)
    }
}
fputs("[ui-tests] Open the attached \(deviceName) screen in DeviceHub or Simulator; headless UI tests are forbidden\n", stderr)
exit(2)
