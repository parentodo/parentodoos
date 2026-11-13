import Testing
import SwiftUI
import UIKit
@testable import Parentodo

@Suite("ScheduleEditSheet layout")
@MainActor
struct ScheduleEditSheetLayoutTests {
    private let sheetWidth: CGFloat = 393
    private let contentWidth: CGFloat = 393 - 2 * ScheduleEditLayout.contentSpacing
    private let mediumHeight: CGFloat = 420
    private let typeSizes: [DynamicTypeSize] = [.large, .xxLarge, .accessibility3, .accessibility5]

    @Test("the header keeps the title and the exit action on one row at every type size")
    func headerKeepsTitleAndExitOnOneRow() {
        let title = "Move later Todos in this guide"
        let innerWidth = contentWidth - 2 * ScheduleEditLayout.contentSpacing
        for size in typeSizes {
            let header = ScheduleEditHeader(title: title, exitTitle: "Cancel", onExit: {})
                .environment(\.dynamicTypeSize, size)
                .frame(width: contentWidth)
            let headerHeight = measuredSize(header, in: CGSize(width: contentWidth, height: 10_000)).height

            let exitWidth = measuredSize(
                Text("Cancel")
                    .parentodoFont(17, weight: .medium)
                    .environment(\.dynamicTypeSize, size),
                in: CGSize(width: 10_000, height: 10_000)
            ).width
            let actionColumn = max(ScheduleEditLayout.minimumHitSize, exitWidth)
            let titleWidth = innerWidth - actionColumn - DSSpacing.gapMd
            #expect(titleWidth > 0, "title column collapsed at \(size)")

            let titleHeight = measuredSize(
                Text(title)
                    .parentodoFont(18, weight: .bold)
                    .frame(width: titleWidth, alignment: .leading)
                    .environment(\.dynamicTypeSize, size),
                in: CGSize(width: titleWidth, height: 10_000)
            ).height
            let chrome = DSSpacing.componentPaddingYSm + DSSpacing.gapSm
            #expect(
                headerHeight <= max(titleHeight, ScheduleEditLayout.minimumHitSize) + chrome + 1,
                "title and exit stacked or overlapped at \(size): header \(headerHeight), title \(titleHeight)"
            )
            #expect(headerHeight >= ScheduleEditLayout.minimumHitSize, "exit target shrank at \(size)")
        }
    }

    @Test("a tall step keeps its pinned action bar inside the medium detent")
    func tallStepKeepsActionBarInsideMediumDetent() {
        let scaffold = ScheduleEditStepScaffold(
            title: "Edit Schedule",
            exitTitle: "Cancel",
            onExit: {},
            content: { Color.clear.frame(height: 2_000) },
            actions: { ScheduleEditConfirmButton(title: "Confirm", isDisabled: false, action: {}) }
        )
        .frame(width: sheetWidth)
        let measured = measuredSize(scaffold, in: CGSize(width: sheetWidth, height: mediumHeight))
        #expect(measured.height <= mediumHeight + 0.5, "step overflowed the medium detent: \(measured)")
    }

    @Test("the header and action bar leave room for scrollable content at medium height")
    func chromeLeavesRoomForContent() {
        for size in typeSizes {
            let header = ScheduleEditHeader(title: "Edit Schedule", exitTitle: "Cancel", onExit: {})
                .environment(\.dynamicTypeSize, size)
                .frame(width: sheetWidth)
            let headerHeight = measuredSize(header, in: CGSize(width: sheetWidth, height: 10_000)).height
            let bar = ScheduleEditActionBar(errorMessage: nil) {
                ScheduleEditConfirmButton(title: "Confirm", isDisabled: false, action: {})
            }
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
        let bar = ScheduleEditActionBar(
            errorMessage: "The selected Todo is no longer available."
        ) {
            ScheduleEditConfirmButton(title: "Confirm", isDisabled: true, action: {})
        }
        .environment(\.dynamicTypeSize, DynamicTypeSize.accessibility3)
        .frame(width: sheetWidth)
        let barHeight = measuredSize(bar, in: CGSize(width: sheetWidth, height: 10_000)).height
        #expect(barHeight > 0)
        #expect(barHeight < mediumHeight)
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
                #expect(measured.height >= ScheduleEditLayout.minimumHitSize, "\(mode) target shrank at \(size)")
            }
        }
    }

    @Test("the date and reset actions meet the 44pt target")
    func dateActionsMeetTargetSize() {
        let date = ScheduleSmallActionButton(
            title: "Choose date",
            foregroundColor: .white,
            background: .fill(.black),
            identifier: "schedule-action-choose-date",
            action: {}
        )
        let reset = ScheduleSmallActionButton(
            title: "Reset",
            foregroundColor: .gray,
            background: .stroke(.gray),
            identifier: "schedule-action-reset",
            action: {}
        )
        for size in typeSizes {
            #expect(
                measuredSize(date.environment(\.dynamicTypeSize, size), in: CGSize(width: 10_000, height: 10_000))
                    .height >= ScheduleEditLayout.minimumHitSize
            )
            #expect(
                measuredSize(reset.environment(\.dynamicTypeSize, size), in: CGSize(width: 10_000, height: 10_000))
                    .height >= ScheduleEditLayout.minimumHitSize
            )
        }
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

    private func measuredSize<V: View>(_ view: V, in size: CGSize) -> CGSize {
        UIHostingController(rootView: view).sizeThatFits(in: size)
    }
}
