import SwiftUI

struct ScheduleShiftModeOption: View {
    let mode: ScheduleEditViewModel.ShiftMode
    let periodText: String
    let directionText: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: DSSpacing.gapXs) {
                Text(title)
                    .font(DSFont.labelMd.swiftUIFont)
                Text(detail)
                    .font(DSFont.bodySm.swiftUIFont)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chipStyle(isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("schedule-edit-mode-\(mode.accessibilityID)")
    }

    private var title: String {
        ScheduleEditStrings.text(titleKey, defaultValue: titleFallback)
    }

    private var detail: String {
        ScheduleEditStrings.format(detailKey, defaultValue: detailFallback, periodText, directionText)
    }

    private var titleKey: String {
        switch mode {
        case .soloRelative: return "schedule.edit.mode.solo_relative.title"
        case .soloPinned: return "schedule.edit.mode.solo_pinned.title"
        case .withChain: return "schedule.edit.mode.with_chain.title"
        }
    }

    private var titleFallback: String {
        switch mode {
        case .soloRelative: return "Move only this Todo"
        case .soloPinned: return "Pin only this Todo"
        case .withChain: return "Move later Todos too"
        }
    }

    private var detailKey: String {
        switch mode {
        case .soloRelative: return "schedule.edit.mode.solo_relative.detail"
        case .soloPinned: return "schedule.edit.mode.solo_pinned.detail"
        case .withChain: return "schedule.edit.mode.with_chain.detail"
        }
    }

    private var detailFallback: String {
        switch mode {
        case .soloRelative:
            return "This Todo moves %1$@ %2$@. It keeps following future date changes in this guide."
        case .soloPinned:
            return "This Todo moves %1$@ %2$@ and stays on these exact dates when the guide's dates change."
        case .withChain:
            return "This Todo and every later Todo in this guide move %1$@ %2$@ together."
        }
    }
}

private extension ScheduleEditViewModel.ShiftMode {
    var accessibilityID: String {
        switch self {
        case .soloRelative: return "solo-relative"
        case .soloPinned: return "solo-pinned"
        case .withChain: return "with-chain"
        }
    }
}
