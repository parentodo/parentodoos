import SwiftUI
import Testing
@testable import Parentodo

@Suite("Home dialogs")
@MainActor
struct HomeDialogTests {
    @Test("Archive sits side by side; a notice stacks its one button")
    func layouts() {
        #expect(HomeDialog.archive.modal(dismiss: {}, confirm: {}).layout == .horizontal)
        #expect(HomeDialog.lifecycleError("x").modal(dismiss: {}, confirm: {}).layout == .vertical)
    }

    @Test("The root host shows one dialog at a time, first published first")
    func hostQueue() {
        let host = RootDialogHost()
        let archive = HomeDialog.archive.modal(dismiss: {}, confirm: {})
        let notice = HomeDialog.lifecycleError("x").modal(dismiss: {}, confirm: {})

        host.publish(archive, owner: "home.lifecycle")
        host.publish(notice, owner: "home.second")
        #expect(host.modal?.layout == .horizontal)

        host.publish(nil, owner: "home.lifecycle")
        #expect(host.modal?.layout == .vertical)

        host.publish(nil, owner: "home.second")
        #expect(host.modal == nil)
    }
}
