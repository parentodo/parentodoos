import Testing
import AppTrackingTransparency
@testable import Parentodo

@Suite("ATTrackingManager+StatusString")
struct ATTrackingManagerStatusStringTests {

    @Test("authorized status returns correct string")
    func authorized() {
        let status = ATTrackingManager.AuthorizationStatus.authorized
        #expect(status.statusString == "authorized")
    }

    @Test("denied status returns correct string")
    func denied() {
        let status = ATTrackingManager.AuthorizationStatus.denied
        #expect(status.statusString == "denied")
    }

    @Test("restricted status returns correct string")
    func restricted() {
        let status = ATTrackingManager.AuthorizationStatus.restricted
        #expect(status.statusString == "restricted")
    }

    @Test("notDetermined status returns correct string")
    func notDetermined() {
        let status = ATTrackingManager.AuthorizationStatus.notDetermined
        #expect(status.statusString == "notDetermined")
    }

    @Test("all known statuses produce non-empty strings")
    func allNonEmpty() {
        let statuses: [ATTrackingManager.AuthorizationStatus] = [
            .authorized, .denied, .restricted, .notDetermined
        ]
        for status in statuses {
            #expect(!status.statusString.isEmpty)
        }
    }
}
