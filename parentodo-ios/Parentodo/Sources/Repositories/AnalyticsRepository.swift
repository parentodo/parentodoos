import Foundation
import FirebaseAnalytics

@MainActor
protocol AnalyticsTracking: Sendable {
    func track(screen: AnalyticsScreen)
    func setFamily(_ familyId: String?)
}

struct NoopAnalyticsTracker: AnalyticsTracking {

    func track(screen: AnalyticsScreen) {}

    func setFamily(_ familyId: String?) {}
}

@MainActor
final class FirebaseAnalyticsRepository: AnalyticsTracking {

    private static let familyProperty = "family_id"

    static func disableCollection() {
        Analytics.setAnalyticsCollectionEnabled(false)
    }

    static func enableCollection() {
        Analytics.setAnalyticsCollectionEnabled(true)
    }

    init() {
        #if DEBUG
        let environment = "debug"
        #else
        let environment = "prod"
        #endif
        Analytics.setDefaultEventParameters(["environment": environment])
    }

    func track(screen: AnalyticsScreen) {
        Analytics.logEvent(AnalyticsEventScreenView, parameters: [
            AnalyticsParameterScreenName: screen.rawValue
        ])
    }

    func setFamily(_ familyId: String?) {
        Analytics.setUserProperty(familyId.map { String($0.prefix(36)) }, forName: Self.familyProperty)
    }

    func eraseIdentity() {
        setFamily(nil)
        Analytics.resetAnalyticsData()
    }
}
