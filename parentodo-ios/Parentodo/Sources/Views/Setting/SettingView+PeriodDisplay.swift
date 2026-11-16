import SwiftUI

extension SettingView {
    var visiblePeriodCategories: [TimeCategory] {
        TimeCategory.allCases.filter { $0 != .reschedule }
    }

    var periodDisplaySection: some View {
        VStack(spacing: 0) {
            DSSectionHeader(
                AppStrings.settings("settings.period_display.title", defaultValue: "Period Display"),
                style: .setting,
                accessory: periodHeaderAccessory
            )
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
    }

    private var periodHeaderAccessory: DSSectionHeader.Accessory {
        if isEditingPeriodOrder {
            .save(
                DSAction(
                    AppStrings.settings("settings.period_display.save", defaultValue: "Save"),
                    accessibilityIdentifier: "setting-period-save"
                ) { savePeriodOrder() }
            )
        } else {
            .order(
                Image(systemName: "arrow.up.arrow.down"),
                DSAction(
                    AppStrings.settings("settings.period_display.edit", defaultValue: "Edit"),
                    accessibilityIdentifier: "setting-period-edit"
                ) { beginEditingPeriodOrder() }
            )
        }
    }

    func periodToggleRow(category: TimeCategory) -> some View {
        DSListRow(category.displayName, style: .setting) {
            Toggle(category.displayName, isOn: periodBinding(for: category))
                .toggleStyle(.dsSwitch)
                .accessibilityIdentifier(periodAccessibilityIdentifier(for: category, action: "toggle"))
        }
    }

    func periodEditRow(category: TimeCategory, index: Int) -> some View {
        DSListRow(category.displayName, style: .setting) {
            HStack(spacing: DSSpacing.space20) {
                DSButton(
                    icon: Image(systemName: "arrow.up"),
                    accessibilityLabel: AppStrings.settings("settings.period_display.move_up", defaultValue: "Move up"),
                    variant: .grey,
                    size: .small,
                    accessibilityIdentifier: periodAccessibilityIdentifier(for: category, action: "move-up")
                ) {
                    movePeriodCategory(at: index, offset: -1)
                }
                .disabled(index == 0)

                DSButton(
                    icon: Image(systemName: "arrow.down"),
                    accessibilityLabel: AppStrings.settings(
                        "settings.period_display.move_down", defaultValue: "Move down"
                    ),
                    variant: .grey,
                    size: .small,
                    accessibilityIdentifier: periodAccessibilityIdentifier(for: category, action: "move-down")
                ) {
                    movePeriodCategory(at: index, offset: 1)
                }
                .disabled(index == periodOrder.count - 1)
            }
        }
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
