import SwiftUI

extension SettingView {
    var visiblePeriodCategories: [TimeCategory] {
        TimeCategory.allCases.filter { $0 != .reschedule }
    }

    var periodDisplaySection: some View {
        SettingSectionCard(
            header: {
                SettingTitleRow(
                    title: AppStrings.settings("settings.period_display.title", defaultValue: "Period Display"),
                    trailing: {
                        if isEditingPeriodOrder {
                            SettingActionCapsule(
                                title: AppStrings.settings("settings.period_display.save", defaultValue: "Save"),
                                isProminent: true,
                                accessibilityIdentifier: "setting-period-save"
                            ) {
                                savePeriodOrder()
                            }
                        } else {
                            Button(
                                AppStrings.settings("settings.period_display.edit", defaultValue: "Edit")
                            ) {
                                beginEditingPeriodOrder()
                            }
                            .font(.zenMaruMedium(14, relativeTo: .body))
                            .foregroundColor(Color.onboardingMutedInk)
                            .accessibilityIdentifier("setting-period-edit")
                        }
                    }
                )
            },
            rows: {
                if isEditingPeriodOrder {
                    ForEach(Array(periodOrder.enumerated()), id: \.element) { index, category in
                        periodEditRow(category: category, index: index)
                    }
                } else {
                    ForEach(visiblePeriodCategories) { category in
                        periodToggleRow(category: category)
                    }
                }
            }
        )
    }

    func periodToggleRow(category: TimeCategory) -> some View {
        Toggle(isOn: periodBinding(for: category)) {
            Text(category.displayName)
                .font(.zenMaru(16, relativeTo: .body))
                .foregroundColor(Color.onboardingHeadingText)
        }
        .tint(Color.onboardingPrimaryActionBackground)
        .controlSize(.mini)
        .frame(height: DSControlHeight.row)
        .accessibilityIdentifier(periodAccessibilityIdentifier(for: category, action: "toggle"))
    }

    func periodEditRow(category: TimeCategory, index: Int) -> some View {
        HStack(spacing: DSSpacing.gapSm) {
            Text(category.displayName)
                .font(.zenMaru(16, relativeTo: .body))
                .foregroundColor(Color.onboardingHeadingText)
                .lineLimit(1)

            Spacer()

            SettingOrderButton(
                systemImage: "chevron.up",
                accessibilityLabel: AppStrings.settings("settings.period_display.move_up", defaultValue: "Move up"),
                accessibilityIdentifier: periodAccessibilityIdentifier(for: category, action: "move-up")
            ) {
                movePeriodCategory(at: index, offset: -1)
            }
            .disabled(index == 0)

            SettingOrderButton(
                systemImage: "chevron.down",
                accessibilityLabel: AppStrings.settings("settings.period_display.move_down", defaultValue: "Move down"),
                accessibilityIdentifier: periodAccessibilityIdentifier(for: category, action: "move-down")
            ) {
                movePeriodCategory(at: index, offset: 1)
            }
            .disabled(index == periodOrder.count - 1)
        }
        .frame(height: DSControlHeight.row)
    }

    private func periodAccessibilityIdentifier(for category: TimeCategory, action: String) -> String {
        "setting-period-\(action)-" + category.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
    }

    func beginEditingPeriodOrder() {
        let savedOrder = PreferenceStore.homeCategoryOrder()
            .map { raw in raw.compactMap(TimeCategory.init(rawValue:)) }
        periodOrder = visiblePeriodCategories.sorted {
            (savedOrder?.firstIndex(of: $0) ?? Int.max) < (savedOrder?.firstIndex(of: $1) ?? Int.max)
        }
        isEditingPeriodOrder = true
    }

    func movePeriodCategory(at index: Int, offset: Int) {
        let target = index + offset
        guard periodOrder.indices.contains(index), periodOrder.indices.contains(target) else { return }
        periodOrder.swapAt(index, target)
    }

    func savePeriodOrder() {
        PreferenceStore.saveHomeCategoryOrder(periodOrder.map(\.rawValue))
        isEditingPeriodOrder = false
    }

    func periodBinding(for category: TimeCategory) -> Binding<Bool> {
        Binding(
            get: { !store.hiddenHomeCategories.contains(category) },
            set: { isOn in
                if isOn {
                    store.hiddenHomeCategories.remove(category)
                } else {
                    store.hiddenHomeCategories.insert(category)
                }
            }
        )
    }
}
