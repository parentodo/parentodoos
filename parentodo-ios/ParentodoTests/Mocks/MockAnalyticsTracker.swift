import Foundation
@testable import Parentodo

@MainActor
final class MockAnalyticsTracker: AnalyticsTracking {

    var trackedScreens: [AnalyticsScreen] = []

    var rawValues: [String] {
        trackedScreens.map(\.rawValue)
    }

    func track(screen: AnalyticsScreen) {
        trackedScreens.append(screen)
    }
}
