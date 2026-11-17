import SwiftUI
import Testing
import UIKit
@testable import Parentodo

@Suite("Schedule edit sheet presentation", .serialized)
@MainActor
struct ScheduleEditSheetPresentationTests {
    private final class FittedHeight {
        var value: CGFloat = 0
    }

    private struct Host: View {
        let viewModel: ScheduleEditViewModel
        let fitted: FittedHeight

        var body: some View {
            Color.white.sheet(isPresented: .constant(true)) {
                ScheduleEditSheet(viewModel: viewModel)
                    .onPreferenceChange(ScheduleEditFittedHeightKey.self) { fitted.value = $0 }
            }
        }
    }

    @Test("the presented sheet takes the height its content asks for, also after a step change")
    func presentedHeightMatchesContent() throws {
        let start = Date.now.addingTimeInterval(30 * 86_400).isoDateString
        let end = Date.now.addingTimeInterval(36 * 86_400).isoDateString
        let viewModel = makeVM(windowStart: start, windowEnd: end)
        seedActor(in: viewModel.store)
        let fitted = FittedHeight()

        let controller = UIHostingController(rootView: Host(viewModel: viewModel, fitted: fitted))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            controller.dismiss(animated: false)
            window.isHidden = true
        }

        // No share-of-window bound: on the 678 pt iPhone Duo the stepper step needs 635 pt of a 636 pt large detent.
        let stepper = try presentedHeight(controller, fitted: fitted)

        viewModel.openDatePicker()
        let datePicker = try presentedHeight(controller, fitted: fitted)
        #expect(datePicker != stepper, "the detent did not follow the calendar step")
    }

    private func presentedHeight(_ controller: UIViewController, fitted: FittedHeight) throws -> CGFloat {
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        let sheet = try #require(controller.presentedViewController?.view)
        #expect(fitted.value > 0, "the sheet published no fitted height")
        let visible = sheet.frame.height - sheet.safeAreaInsets.bottom
        #expect(abs(visible - fitted.value) < 2, "presented \(visible) but the content asked for \(fitted.value)")
        return visible
    }
}
