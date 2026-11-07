import Foundation
@testable import Parentodo

@MainActor
final class MockAnalyticsTracker: AnalyticsTracking {

    var trackedScreens: [AnalyticsScreen] = []
    var families: [String?] = []

    var rawValues: [String] {
        trackedScreens.map(\.rawValue)
    }

    func track(screen: AnalyticsScreen) {
        trackedScreens.append(screen)
    }

    func setFamily(_ familyId: String?) {
        families.append(familyId)
    }
}
