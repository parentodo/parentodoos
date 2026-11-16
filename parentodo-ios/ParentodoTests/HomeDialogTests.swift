import SwiftUI
import Testing
@testable import Parentodo

@Suite("Home dialogs")
@MainActor
struct HomeDialogTests {
    @Test("Archive sits side by side; permanent delete stacks; notices stack their one button")
    func layouts() {
        #expect(HomeDialog.archive.modal(dismiss: {}, confirm: {}).layout == .horizontal)
        #expect(HomeDialog.permanentDelete.modal(dismiss: {}, confirm: {}).layout == .vertical)
        #expect(HomeDialog.lifecycleError("x").modal(dismiss: {}, confirm: {}).layout == .vertical)
        #expect(HomeDialog.guideUpdate("x").modal(dismiss: {}, confirm: {}).layout == .vertical)
    }

    @Test("The root host shows one dialog at a time, first published first")
    func hostQueue() {
        let host = RootDialogHost()
        let archive = HomeDialog.archive.modal(dismiss: {}, confirm: {})
        let notice = HomeDialog.guideUpdate("x").modal(dismiss: {}, confirm: {})

        host.publish(archive, owner: "home.lifecycle")
        host.publish(notice, owner: "home.guide-update")
        #expect(host.modal?.layout == .horizontal)

        host.publish(nil, owner: "home.lifecycle")
        #expect(host.modal?.layout == .vertical)

        host.publish(nil, owner: "home.guide-update")
        #expect(host.modal == nil)
    }
}
