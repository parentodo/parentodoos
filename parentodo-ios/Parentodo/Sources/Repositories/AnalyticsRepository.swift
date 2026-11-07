import Foundation
import FirebaseAnalytics

@MainActor
protocol AnalyticsTracking: Sendable {
    func track(screen: AnalyticsScreen)
}

struct NoopAnalyticsTracker: AnalyticsTracking {

    func track(screen: AnalyticsScreen) {}
}

@MainActor
final class FirebaseAnalyticsRepository: AnalyticsTracking {

    func track(screen: AnalyticsScreen) {
        Analytics.logEvent(AnalyticsEventScreenView, parameters: [
            AnalyticsParameterScreenName: screen.rawValue,
            AnalyticsParameterScreenClass: "SwiftUI"
        ])
    }
}
