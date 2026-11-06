import Testing
import Foundation
import UserNotifications
@testable import Parentodo

@Suite("BackgroundTaskRegistrar")
struct BackgroundTaskRegistrarTests {
    @Test("taskIdentifier has correct value")
    func taskIdentifier() {
        #expect(BackgroundTaskRegistrar.taskIdentifier == "com.parentodo.reminderRefill")
    }

    @Test("makeRefreshRequest configures identifier and earliest begin date")
    func makeRefreshRequest() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let request = BackgroundTaskRegistrar.makeRefreshRequest(now: now)

        #expect(request.identifier == BackgroundTaskRegistrar.taskIdentifier)
        #expect(request.earliestBeginDate == now.addingTimeInterval(15 * 60))
    }

}
