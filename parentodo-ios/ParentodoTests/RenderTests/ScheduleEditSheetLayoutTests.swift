import Testing
import SwiftUI
import UIKit
@testable import Parentodo

@Suite("ScheduleEditSheet layout")
@MainActor
struct ScheduleEditSheetLayoutTests {
    private let sheetWidth: CGFloat = 393
    private let contentWidth: CGFloat = 393 - 2 * DSSpacing.space24
    private let mediumHeight: CGFloat = 420
    private let typeSizes: [DynamicTypeSize] = [.large, .xxLarge, .accessibility3, .accessibility5]

    @Test("the header gives the title the full sheet width at every type size")
    func headerGivesTitleFullWidth() {
        let title = "Move later Todos in this guide"
        for size in typeSizes {
            let header = ScheduleEditHeader(title: title)
                .environment(\.dynamicTypeSize, size)
                .frame(width: sheetWidth)
            let headerHeight = measuredSize(header, in: CGSize(width: sheetWidth, height: 10_000)).height

            let titleHeight = measuredSize(
                Text(title)
                    .dsText(.titleSection, ink: .heading)
                    .frame(width: contentWidth, alignment: .leading)
                    .environment(\.dynamicTypeSize, size),
                in: CGSize(width: contentWidth, height: 10_000)
            ).height
            let chrome = DSSpacing.space24 + DSSpacing.space8
            #expect(
                abs(headerHeight - (titleHeight + chrome)) < 1,
                "title lost width to a header action at \(size): header \(headerHeight), title \(titleHeight)"
            )
        }
    }

    @Test("a tall step keeps its pinned action bar inside the medium detent")
    func tallStepKeepsActionBarInsideMediumDetent() {
        let scaffold = ScheduleEditStepScaffold(
            title: "Edit Schedule",
            actions: actions(),
            content: { Color.clear.frame(height: 2_000) }
        )
        .frame(width: sheetWidth)
        let measured = measuredSize(scaffold, in: CGSize(width: sheetWidth, height: mediumHeight))
        #expect(measured.height <= mediumHeight + 0.5, "step overflowed the medium detent: \(measured)")
    }

    @Test("the header and action bar leave room for scrollable content at medium height")
    func chromeLeavesRoomForContent() {
        for size in typeSizes {
            let header = ScheduleEditHeader(title: "Edit Schedule")
                .environment(\.dynamicTypeSize, size)
                .frame(width: sheetWidth)
            let headerHeight = measuredSize(header, in: CGSize(width: sheetWidth, height: 10_000)).height
            let bar = DSActionBar(actions())
            .environment(\.dynamicTypeSize, size)
            .frame(width: sheetWidth)
            let barHeight = measuredSize(bar, in: CGSize(width: sheetWidth, height: 10_000)).height
            #expect(
                headerHeight + barHeight < mediumHeight,
                "chrome left no content room at \(size): header \(headerHeight), bar \(barHeight)"
            )
        }
    }

    @Test("a visible error keeps its action reachable at medium height")
    func errorKeepsActionReachable() {
        let scaffold = ScheduleEditStepScaffold(
            title: "Edit Schedule",
            actions: actions(),
            errorMessage: "The selected Todo is no longer available.",
            content: { Color.clear.frame(height: 600) }
        )
        .environment(\.dynamicTypeSize, DynamicTypeSize.accessibility3)
        .frame(width: sheetWidth)
        let measured = measuredSize(scaffold, in: CGSize(width: sheetWidth, height: mediumHeight))
        #expect(measured.height <= mediumHeight + 0.5, "the error pushed the action bar out: \(measured)")
    }

    @Test("shift options keep full width and a 44pt target at every type size")
    func shiftOptionsKeepTargetSize() {
        let modes: [ScheduleEditViewModel.ShiftMode] = [.soloRelative, .soloPinned, .withChain]
        for size in typeSizes {
            for mode in modes {
                let option = ScheduleShiftModeOption(
                    mode: mode,
                    periodText: "2 weeks 3 days",
                    directionText: "later",
                    isSelected: mode == .withChain,
                    action: {}
                )
                .environment(\.dynamicTypeSize, size)
                .frame(width: contentWidth)
                let measured = measuredSize(option, in: CGSize(width: contentWidth, height: 10_000))
                #expect(measured.width <= contentWidth + 0.5, "\(mode) overflowed at \(size)")
                #expect(measured.height >= OnboardingLayout.touchTarget, "\(mode) target shrank at \(size)")
            }
        }
    }

    @Test("stepper and choose-date rows keep a 44pt target at every type size")
    func rowsKeepTargetSize() {
        for size in typeSizes {
            let stepper = ScheduleStepperRow(id: "measure", label: "1 month", onEarlier: {}, onLater: {})
                .environment(\.dynamicTypeSize, size)
                .frame(width: contentWidth)
            let chooseDate = ScheduleChooseDateRow(action: {})
                .environment(\.dynamicTypeSize, size)
                .frame(width: contentWidth)
            let bounds = CGSize(width: contentWidth, height: 10_000)
            #expect(measuredSize(stepper, in: bounds).height >= OnboardingLayout.touchTarget, "stepper at \(size)")
            #expect(measuredSize(chooseDate, in: bounds).height >= OnboardingLayout.touchTarget, "date row at \(size)")
        }
    }

    @Test("the sheet asks for the same fitted height from any current height")
    func fittedHeightIsStable() {
        let fitted = [420.0, 600, 787].map { fittedHeight(content: 300, sheetHeight: $0) }
        #expect(fitted[0] > 300 && fitted[0] < 787, "fitted \(fitted)")
        #expect(fitted.allSatisfy { abs($0 - fitted[0]) < 3 }, "the fitted height drifted: \(fitted)")
        #expect(abs(fittedHeight(content: 300, sheetHeight: fitted[0]) - fitted[0]) < 1, "resizing to it moved it")
    }

    @Test("every step lays out at medium and large heights")
    func everyStepLaysOutAtBothDetentHeights() {
        let start = Date.now.addingTimeInterval(30 * 86_400).isoDateString
        let end = Date.now.addingTimeInterval(36 * 86_400).isoDateString

        for height in [mediumHeight, 852] {
            renderStep(makeVM(windowStart: start, windowEnd: end), height: height)

            let dateViewModel = makeVM(windowStart: start, windowEnd: end)
            dateViewModel.openDatePicker()
            renderStep(dateViewModel, height: height)

            let shiftViewModel = makeVM(windowStart: start, windowEnd: end)
            shiftViewModel.adjustWeeks(2)
            shiftViewModel.confirmDateSelection()
            guard case .shiftModeSelect = shiftViewModel.sheetStep else {
                Issue.record("expected the shift step, got \(shiftViewModel.sheetStep)")
                continue
            }
            renderStep(shiftViewModel, height: height)
        }
    }

    private func renderStep(_ viewModel: ScheduleEditViewModel, height: CGFloat) {
        let size = CGSize(width: sheetWidth, height: height)
        let image = RenderTestHelpers.snapshot(ScheduleEditSheet(viewModel: viewModel), size: size)
        #expect(image.size == size)
    }

    private final class FittedHeight {
        var value: CGFloat = 0
    }

    private func fittedHeight(content: CGFloat, sheetHeight: CGFloat) -> CGFloat {
        let fitted = FittedHeight()
        let sheet = VStack(spacing: 0) {
            Spacer(minLength: 0)
            ScheduleEditStepScaffold(title: "Edit Schedule", actions: actions()) {
                Color.clear.frame(height: content)
            }
            .onPreferenceChange(ScheduleEditFittedHeightKey.self) { fitted.value = $0 }
            .frame(height: sheetHeight)
        }
        _ = RenderTestHelpers.snapshot(sheet, size: CGSize(width: sheetWidth, height: 852))
        return fitted.value
    }

    private func actions() -> [DSRoleAction] {
        [
            DSRoleAction(.secondary, DSAction("Cancel", accessibilityIdentifier: "measure-cancel") {}),
            DSRoleAction(.primary, DSAction("Confirm", accessibilityIdentifier: "measure-confirm") {})
        ]
    }

    private func measuredSize<V: View>(_ view: V, in size: CGSize) -> CGSize {
        UIHostingController(rootView: view).sizeThatFits(in: size)
    }
}
